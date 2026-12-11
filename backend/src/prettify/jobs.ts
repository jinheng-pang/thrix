import { randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";
import { ConditionalCheckFailedException, TransactionCanceledException } from "@aws-sdk/client-dynamodb";
import {
  type DynamoDBDocumentClient,
  GetCommand,
  paginateQuery,
  TransactWriteCommand,
  type TransactWriteCommandInput,
  UpdateCommand,
  type UpdateCommandInput,
} from "@aws-sdk/lib-dynamodb";

export interface Job {
  id: string;
  account: string;
  status: "waiting" | "working" | "done" | "failed";
  /** When it was asked for, in UTC. */
  startedAt: string;
  /** Only unfinished jobs have these, so the "unfinished" index holds just those. */
  unfinished?: "yes";
  deadline?: string;
}

/** How many minutes a job gets to be in each of these. */
const LIMITS = {
  // The upload link lasts 15 minutes, and the queue may need to try again after that.
  waiting: 60,
  // Longer than the function can run for, which is set in stack.ts.
  working: 10,
};

/** "month" is for one account, "day" is for everyone. */
export type Cap = "month" | "day";

type Writes = NonNullable<TransactWriteCommandInput["TransactItems"]>;

/** Every Prettify job, and how much of each cap is used. Kept in DynamoDB. */
export class Jobs {
  constructor(
    private readonly db: DynamoDBDocumentClient,
    private readonly tables: { jobs: string; uses: string },
  ) {}

  /** Takes one use of both caps, or says which one has run out. */
  async start(account: string, caps: Record<Cap, number>): Promise<Job | { reached: Cap }> {
    const job: Job = {
      id: randomUUID(),
      account,
      status: "waiting",
      startedAt: new Date().toISOString(),
      unfinished: "yes",
      deadline: minutesFromNow(LIMITS.waiting),
    };
    const refused = await this.writeTogether([
      this.takeUse(job, "month", caps.month),
      this.takeUse(job, "day", caps.day),
      { Put: { TableName: this.tables.jobs, Item: job } },
    ]);
    if (refused[0]) return { reached: "month" };
    if (refused[1]) return { reached: "day" };
    return job;
  }

  async find(id: string): Promise<Job | undefined> {
    const { Item } = await this.db.send(
      new GetCommand({ TableName: this.tables.jobs, Key: { id }, ConsistentRead: true }),
    );
    return Item as Job | undefined;
  }

  /**
   * Moves a job from waiting to working. Only the first caller gets the job, so a
   * repeated upload or queue message can't pay Google twice.
   */
  async claim(id: string): Promise<Job | undefined> {
    return this.change({
      Key: { id },
      UpdateExpression: "SET #status = :working, deadline = :deadline",
      ConditionExpression: "#status = :waiting",
      ExpressionAttributeValues: {
        ":waiting": "waiting",
        ":working": "working",
        ":deadline": minutesFromNow(LIMITS.working),
      },
    });
  }

  async finish(job: Job): Promise<void> {
    await this.change(this.ending(job, "done"));
  }

  /** Also gives the job's use back. Does nothing if the job has moved on in the meantime. */
  async fail(job: Job): Promise<void> {
    await this.writeTogether([
      { Update: { ...this.ending(job, "failed"), ...this.jobsTable } },
      this.giveBackUse(job, "month"),
      this.giveBackUse(job, "day"),
    ]);
  }

  /** Fails every job that's past its deadline. */
  async expire(): Promise<void> {
    const pages = paginateQuery(
      { client: this.db },
      {
        TableName: this.tables.jobs,
        IndexName: "unfinished",
        KeyConditionExpression: "unfinished = :yes AND deadline < :now",
        ExpressionAttributeValues: { ":yes": "yes", ":now": new Date().toISOString() },
      },
    );
    for await (const { Items } of pages) {
      for (const job of Items ?? []) await this.fail(job as Job);
    }
  }

  private get jobsTable() {
    return { TableName: this.tables.jobs, ExpressionAttributeNames: { "#status": "status" } };
  }

  private ending(job: Job, status: "done" | "failed") {
    return {
      Key: { id: job.id },
      UpdateExpression: "SET #status = :ending REMOVE unfinished, deadline",
      ConditionExpression: "#status = :status AND deadline = :deadline",
      ExpressionAttributeValues: {
        ":ending": status,
        ":status": job.status,
        ":deadline": job.deadline,
      },
    };
  }

  /** Returns the changed job, or nothing if the change's condition stopped it. */
  private async change(
    update: Omit<UpdateCommandInput, "TableName">,
  ): Promise<Job | undefined> {
    try {
      const { Attributes } = await this.db.send(
        new UpdateCommand({ ...update, ...this.jobsTable, ReturnValues: "ALL_NEW" }),
      );
      return Attributes as Job;
    } catch (error) {
      if (error instanceof ConditionalCheckFailedException) return undefined;
      throw error;
    }
  }

  private takeUse(job: Job, cap: Cap, most: number): Writes[number] {
    return {
      Update: {
        TableName: this.tables.uses,
        Key: { id: capPeriod(job, cap) },
        UpdateExpression: "ADD used :one",
        ConditionExpression: "attribute_not_exists(used) OR used < :most",
        ExpressionAttributeValues: { ":one": 1, ":most": most },
      },
    };
  }

  private giveBackUse(job: Job, cap: Cap): Writes[number] {
    return {
      Update: {
        TableName: this.tables.uses,
        Key: { id: capPeriod(job, cap) },
        UpdateExpression: "ADD used :minusOne",
        ExpressionAttributeValues: { ":minusOne": -1 },
      },
    };
  }

  /**
   * Makes all of these writes, or none of them. If any of their conditions stop it,
   * this returns which ones, in order.
   */
  private async writeTogether(writes: Writes): Promise<boolean[]> {
    for (let tries = 1; ; tries++) {
      try {
        await this.db.send(new TransactWriteCommand({ TransactItems: writes }));
        return [];
      } catch (error) {
        if (!(error instanceof TransactionCanceledException)) throw error;
        const reasons = error.CancellationReasons?.map(({ Code }) => Code) ?? [];
        if (reasons.includes("ConditionalCheckFailed")) {
          return reasons.map((reason) => reason === "ConditionalCheckFailed");
        }
        // Two requests touched the same count at once, so one has to go again.
        if (!reasons.includes("TransactionConflict") || tries === 10) throw error;
        await setTimeout(Math.random() * 50 * tries);
      }
    }
  }
}

/** The count a job's use comes out of, e.g. "2026-12#mia" or "2026-12-11". */
function capPeriod({ startedAt, account }: Job, cap: Cap): string {
  return cap === "month" ? `${startedAt.slice(0, 7)}#${account}` : startedAt.slice(0, 10);
}

function minutesFromNow(minutes: number): string {
  return new Date(Date.now() + minutes * 60_000).toISOString();
}
