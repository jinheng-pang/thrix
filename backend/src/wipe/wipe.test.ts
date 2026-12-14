import { randomUUID } from "node:crypto";
import { CreateTableCommand, DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient, PutCommand, ScanCommand } from "@aws-sdk/lib-dynamodb";
import { expect, test } from "vitest";
import { FakeS3 } from "../testing/fake-s3";
import { jpeg } from "../testing/prettify";
import { Wipe } from "./wipe";

/** Phase 1's test data, in all the places the wipe looks, and what it must leave alone. */
async function phaseOne() {
  const client = new DynamoDBClient({
    endpoint: process.env.LOCAL_DYNAMODB,
    region: "ap-southeast-2",
    credentials: { accessKeyId: "test", secretAccessKey: "test" },
  });
  const db = DynamoDBDocumentClient.from(client);
  const tables = {
    items: await table(client, ["account", "sk"]),
    jobs: await table(client, ["id"]),
    uses: await table(client, ["id"]),
  };
  const put = (TableName: string, Item: Record<string, unknown>) => db.send(new PutCommand({ TableName, Item }));

  for (const account of ["mia", "leo"]) {
    for (let n = 0; n < 30; n++) await put(tables.items, { account, sk: `item#${randomUUID()}` });
    await put(tables.items, { account, sk: `batch#${randomUUID()}` });
    await put(tables.items, { account, sk: "day#2026-12-13", used: 30 });
  }
  await put(tables.jobs, { id: randomUUID(), account: "mia", status: "done" });
  await put(tables.uses, { id: "mia#2026-12", used: 3 });
  await put(tables.uses, { id: "2026-12-13", used: 3 });

  const s3 = new FakeS3();
  // More than one page of S3's lists, which hold 1,000.
  for (let n = 0; n < 1100; n++) s3.photos.set(`items/mia/${randomUUID()}`, jpeg);
  s3.photos.set(`originals/${randomUUID()}`, jpeg);
  s3.photos.set(`prettified/${randomUUID()}`, jpeg);

  const wipe = new Wipe(db, s3, { items: tables.items, jobs: tables.jobs, photos: "photos" });
  const rows = async (TableName: string) => (await db.send(new ScanCommand({ TableName }))).Items ?? [];
  return { wipe, s3, tables, rows };
}

test("counts what it will delete, by kind", async () => {
  const { wipe } = await phaseOne();

  expect(await wipe.count()).toEqual({
    items: 60,
    batches: 2,
    "day counts": 2,
    hauls: 0,
    "other item rows": 0,
    "Prettify jobs": 1,
    photos: 1102,
  });
});

test("deletes every item row, Prettify job and photo, and keeps the Prettify cap counts", async () => {
  const { wipe, s3, tables, rows } = await phaseOne();

  await wipe.run();

  expect(await rows(tables.items)).toEqual([]);
  expect(await rows(tables.jobs)).toEqual([]);
  expect(s3.photos.size).toBe(0);
  expect(await rows(tables.uses)).toHaveLength(2);
});

async function table(client: DynamoDBClient, keys: string[]): Promise<string> {
  const name = `wipe-${randomUUID()}`;
  await client.send(
    new CreateTableCommand({
      TableName: name,
      BillingMode: "PAY_PER_REQUEST",
      AttributeDefinitions: keys.map((AttributeName) => ({ AttributeName, AttributeType: "S" })),
      KeySchema: keys.map((AttributeName, index) => ({
        AttributeName,
        KeyType: index === 0 ? "HASH" : "RANGE",
      })),
    }),
  );
  return name;
}
