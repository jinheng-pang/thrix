import { DeleteObjectsCommand, ListObjectsV2Command, type S3Client } from "@aws-sdk/client-s3";
import { BatchWriteCommand, type DynamoDBDocumentClient, paginateScan } from "@aws-sdk/lib-dynamodb";

/** Where the wipe deletes from. The Prettify cap counts are in another table, which it leaves. */
export interface WipePlaces {
  items: string;
  jobs: string;
  photos: string;
}

/** What each kind of item row's sort key starts with (see src/items/items.ts). */
const KINDS = { "item#": "items", "batch#": "batches", "day#": "day counts", "haul#": "hauls" } as const;

/**
 * Clears out phase 1's test data before hauls arrive, for every account: every item, batch,
 * day count and haul, every Prettify job, and every photo. Accounts live in Cognito and the
 * Prettify cap counts in their own table, so both stay.
 */
export class Wipe {
  constructor(
    private readonly db: DynamoDBDocumentClient,
    private readonly s3: S3Client,
    private readonly places: WipePlaces,
  ) {}

  /** How many of each kind it will delete. */
  async count(): Promise<Record<string, number>> {
    const counts: Record<string, number> = Object.fromEntries(
      [...Object.values(KINDS), "other item rows", "Prettify jobs", "photos"].map((kind) => [kind, 0]),
    );
    for await (const { sk } of this.rows(this.places.items)) {
      const prefix = Object.keys(KINDS).find((start) => String(sk).startsWith(start));
      counts[prefix ? KINDS[prefix as keyof typeof KINDS] : "other item rows"]++;
    }
    for await (const _ of this.rows(this.places.jobs)) counts["Prettify jobs"]++;
    for await (const keys of this.photos()) counts.photos += keys.length;
    return counts;
  }

  /** Deletes it all. */
  async run(): Promise<void> {
    await this.deleteRows(this.places.items);
    await this.deleteRows(this.places.jobs);
    for await (const keys of this.photos()) {
      const { Errors } = await this.s3.send(
        new DeleteObjectsCommand({
          Bucket: this.places.photos,
          Delete: { Objects: keys.map((Key) => ({ Key })), Quiet: true },
        }),
      );
      if (Errors?.length) throw new Error(`Couldn't delete ${Errors.length} photos, such as ${Errors[0].Key}`);
    }
  }

  /** Every row of a table, as its keys only. */
  private async *rows(table: string): AsyncGenerator<Record<string, unknown>> {
    const key = table === this.places.items ? "account, sk" : "id";
    const pages = paginateScan({ client: this.db }, { TableName: table, ProjectionExpression: key });
    for await (const { Items } of pages) yield* Items ?? [];
  }

  private async deleteRows(table: string): Promise<void> {
    let batch: Record<string, unknown>[] = [];
    for await (const key of this.rows(table)) {
      batch.push(key);
      if (batch.length === 25) {
        await this.deleteKeys(table, batch);
        batch = [];
      }
    }
    if (batch.length > 0) await this.deleteKeys(table, batch);
  }

  /** Deletes up to 25 rows, going again for any DynamoDB was too busy for. */
  private async deleteKeys(table: string, keys: Record<string, unknown>[]): Promise<void> {
    let requests = keys.map((Key) => ({ DeleteRequest: { Key } }));
    for (let tries = 1; requests.length > 0; tries++) {
      if (tries > 10) throw new Error(`DynamoDB kept refusing deletes from ${table}`);
      const { UnprocessedItems } = await this.db.send(
        new BatchWriteCommand({ RequestItems: { [table]: requests } }),
      );
      requests = (UnprocessedItems?.[table] ?? []) as typeof requests;
      if (requests.length > 0) await new Promise((done) => setTimeout(done, 100 * tries));
    }
  }

  /** Every photo's key, a page of up to 1,000 at a time, read before any are deleted. */
  private async *photos(): AsyncGenerator<string[]> {
    const pages: string[][] = [];
    let ContinuationToken: string | undefined;
    do {
      const page = await this.s3.send(
        new ListObjectsV2Command({ Bucket: this.places.photos, ContinuationToken }),
      );
      pages.push((page.Contents ?? []).map(({ Key }) => Key!));
      ContinuationToken = page.NextContinuationToken;
    } while (ContinuationToken);
    yield* pages.filter((keys) => keys.length > 0);
  }
}
