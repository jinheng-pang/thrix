import { randomUUID } from "node:crypto";
import { CreateTableCommand, DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";
import type { NewItem } from "../items/batch";
import { deleteHandler } from "../items/delete";
import { deleteHaulHandler } from "../items/delete-haul";
import { editHaulHandler } from "../items/edit-haul";
import { editHandler, editUploadsHandler } from "../items/edit";
import { getHandler } from "../items/get";
import { Items } from "../items/items";
import { listHandler } from "../items/list";
import { ItemPhotos } from "../items/photos";
import { saveHandler } from "../items/save";
import { uploadsHandler } from "../items/uploads";
import { signedIn } from "./accounts";
import { FakeS3 } from "./fake-s3";
import { jpeg } from "./prettify";

/** A place as the app sends it: from Apple Maps, or a custom pin. */
export interface TestPlace {
  id: string;
  name: string;
  latitude: number;
  longitude: number;
  area: string;
  source: "apple" | "pin";
  appleId?: string;
}

/**
 * The haul a batch goes into: just an ID for one already saved, or a new one with a name
 * or a place.
 */
export type TestHaul =
  | { id: string }
  | { id: string; name: string; date: string }
  | { id: string; place: TestPlace; date: string };

export interface TestBatch {
  id: string;
  items: NewItem[];
  haul?: TestHaul;
}

/** A haul made on the phone, as the app sends it with its first batch. */
export function newHaul(name = "Vinnies", date = "2026-12-13") {
  return { id: randomUUID(), name, date };
}

/** A shop on Apple Maps, as the phone found it. */
export function newPlace(name = "Vinnies Camberwell", more: Partial<TestPlace> = {}): TestPlace {
  return {
    id: randomUUID(),
    name,
    latitude: -37.8264,
    longitude: 145.0587,
    area: "Camberwell",
    source: "apple",
    appleId: "I6FD7682FE5A8F4D",
    ...more,
  };
}

/** A new haul at a place, as the app sends it with its first batch. */
export function placeHaul(place = newPlace(), date = "2026-12-13") {
  return { id: randomUUID(), place, date };
}

/**
 * A batch as the app would send it, with new IDs for everything. It goes into a new haul
 * unless it's given one.
 */
export function newBatch(
  count = 1,
  { extraPhotos = 0, notes = "", haul = newHaul() as TestHaul | undefined } = {},
): TestBatch {
  return {
    id: randomUUID(),
    haul,
    items: Array.from({ length: count }, () => ({
      id: randomUUID(),
      mainPhoto: randomUUID(),
      extraPhotos: Array.from({ length: extraPhotos }, () => randomUUID()),
      notes,
    })),
  };
}

/**
 * What an edit sends: the item's extra photos and notes as they should be now, and the haul
 * to move it to, if any.
 */
export interface TestChange {
  extraPhotos: string[];
  notes: string;
  haul?: TestHaul;
}

/** What an edit of a haul sends: its date, and a name or a place, as they should be now. */
export type TestHaulEdit = { date: string } & ({ name: string } | { place: TestPlace });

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
  const remove = deleteHandler(items, photos);
  const editUploads = editUploadsHandler(items, photos);
  const edit = editHandler(items, photos);
  const editHaul = editHaulHandler(items);
  const removeHaul = deleteHaulHandler(items, photos);
  const editRequest = (account: string, id: string, change: TestChange) => ({
    ...signedIn(account),
    pathParameters: { id },
    body: JSON.stringify(change),
  });

  const request = (account: string, batch: string, body: string) => ({
    ...signedIn(account),
    pathParameters: { batch },
    body,
  });
  const reply = ({ statusCode, body }: { statusCode?: number; body?: string }) => ({
    httpStatus: statusCode,
    ...(body ? JSON.parse(body) : {}),
  });

  const endpoint = {
    /** Every photo kept in S3, and their tags. */
    photos: s3.photos,
    tags: s3.tags,
    /** S3 goes down after this many more requests to delete photos. */
    failDeletesAfter(requests: number) {
      s3.deletesLeft = requests;
    },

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
      const body = { items: batch.items, ...(batch.haul && { haul: batch.haul }) };
      return reply(await save(request(account, batch.id, JSON.stringify(body))));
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

    /** The app asks for upload links for an edit's new extra photos. */
    async editUploads(id: string, change: TestChange, account = "mia") {
      return reply(await editUploads(editRequest(account, id, change)));
    },

    /** The app saves an edit. */
    async saveEdit(id: string, change: TestChange, account = "mia") {
      return reply(await edit(editRequest(account, id, change)));
    },

    /** Everything Save changes does: asks for links, sends the photos, then saves. */
    async edit(id: string, change: TestChange, account = "mia") {
      const { uploads } = await endpoint.editUploads(id, change, account);
      for (const upload of uploads ?? []) endpoint.upload(upload);
      return endpoint.saveEdit(id, change, account);
    },

    /** The app saves an edit of a haul. */
    async editHaul(id: string, change: TestHaulEdit, account = "mia") {
      const body = JSON.stringify(change);
      return reply(await editHaul({ ...signedIn(account), pathParameters: { id }, body }));
    },

    /** The app deletes a haul and all its items. */
    async deleteHaul(id: string, account = "mia") {
      return reply(await removeHaul({ ...signedIn(account), pathParameters: { id } }));
    },

    /** The app deletes one item. */
    async delete(id: string, account = "mia") {
      return reply(await remove({ ...signedIn(account), pathParameters: { id } }));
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
