import { setTimeout } from "node:timers/promises";
import { TransactionCanceledException } from "@aws-sdk/client-dynamodb";
import {
  type DynamoDBDocumentClient,
  TransactWriteCommand,
  type TransactWriteCommandInput,
} from "@aws-sdk/lib-dynamodb";

export type Writes = NonNullable<TransactWriteCommandInput["TransactItems"]>;

/**
 * Makes all of these writes, or none of them. If any of their conditions stop it,
 * this returns which ones, in order.
 */
export async function writeTogether(db: DynamoDBDocumentClient, writes: Writes): Promise<boolean[]> {
  for (let tries = 1; ; tries++) {
    try {
      await db.send(new TransactWriteCommand({ TransactItems: writes }));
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
