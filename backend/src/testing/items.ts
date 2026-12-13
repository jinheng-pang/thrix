import { randomUUID } from "node:crypto";
import { CreateTableCommand, DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";
import type { NewItem } from "../items/batch";
import { getHandler } from "../items/get";
import { Items } from "../items/items";
import { listHandler } from "../items/list";
import { ItemPhotos } from "../items/photos";
import { saveHandler } from "../items/save";
import { uploadsHandler } from "../items/uploads";
import { signedIn } from "./accounts";
import { FakeS3 } from "./fake-s3";
import { jpeg } from "./prettify";

export interface TestBatch {
  id: string;
  items: NewItem[];
}

/** A batch as the app would send it, with new IDs for everything. */
export function newBatch(count = 1, { extraPhotos = 0, notes = "" } = {}): TestBatch {
  return {
    id: randomUUID(),
    items: Array.from({ length: count }, () => ({
      id: randomUUID(),
      mainPhoto: randomUUID(),
      extraPhotos: Array.from({ length: extraPhotos }, () => randomUUID()),
      notes,
    })),
  };
}

interface Upload {
  url: string;
  fields: Record<string, string>;
}

/** The item endpoints with a real (local) database, and a stand-in for S3. */
export async function itemsEndpoint({ dailyCap = 100 } = {}) {
  const items = new Items(...(await database()));
  const s3 = new FakeS3();
  const photos = new ItemPhotos(s3, "photos");

  const uploads = uploadsHandler(items, photos, { dailyCap });
  const save = saveHandler(items, photos, { dailyCap });
  const list = listHandler(items, photos);
  const get = getHandler(items, photos);

  const request = (account: string, batch: string, body: string) => ({
    ...signedIn(account),
    pathParameters: { batch },
    body,
  });
  const reply = ({ statusCode, body }: { statusCode?: number; body?: string }) => ({
    httpStatus: statusCode,
    ...JSON.parse(body!),
  });

  const endpoint = {
    /** Every photo kept in S3, and their tags. */
    photos: s3.photos,
    tags: s3.tags,

    /** The app asks for upload links for a batch. */
    async uploads(batch: TestBatch, account = "mia") {
      return endpoint.uploadsWithBody(batch.id, JSON.stringify({ items: batch.items }), account);
    },
    async uploadsWithBody(batch: string, body: string, account = "mia") {
      return reply(await uploads(request(account, batch, body)));
    },

    /** The app sends a photo to an upload link. */
    upload({ fields }: Upload, photo = jpeg) {
      s3.post(fields, photo);
    },

    /** The app asks to save a batch. */
    async save(batch: TestBatch, account = "mia") {
      return reply(await save(request(account, batch.id, JSON.stringify({ items: batch.items }))));
    },

    /** Everything Save does: asks for links, sends the photos, then saves. */
    async log(batch: TestBatch, account = "mia") {
      const { uploads } = await endpoint.uploads(batch, account);
      for (const upload of uploads ?? []) endpoint.upload(upload);
      return endpoint.save(batch, account);
    },

    /** The app asks for one page of its collection. */
    async list(account = "mia", after?: string) {
      return reply(
        await list({ ...signedIn(account), queryStringParameters: after ? { after } : undefined }),
      );
    },

    /** The app asks for one item, to show on its page. */
    async get(id: string, account = "mia") {
      return reply(await get({ ...signedIn(account), pathParameters: { id } }));
    },
  };
  return endpoint;
}

async function database() {
  const client = new DynamoDBClient({
    endpoint: process.env.LOCAL_DYNAMODB,
    region: "ap-southeast-2",
    credentials: { accessKeyId: "test", secretAccessKey: "test" },
  });
  const table = `items-${randomUUID()}`;
  await client.send(
    new CreateTableCommand({
      TableName: table,
      BillingMode: "PAY_PER_REQUEST",
      AttributeDefinitions: [
        { AttributeName: "account", AttributeType: "S" },
        { AttributeName: "sk", AttributeType: "S" },
      ],
      KeySchema: [
        { AttributeName: "account", KeyType: "HASH" },
        { AttributeName: "sk", KeyType: "RANGE" },
      ],
    }),
  );
  return [DynamoDBDocumentClient.from(client), table] as const;
}
