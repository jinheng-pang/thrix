import { randomUUID } from "node:crypto";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { itemsEndpoint, newBatch, type TestBatch } from "../testing/items";

type Endpoint = Awaited<ReturnType<typeof itemsEndpoint>>;

/** Batches the endpoints refuse, and why. */
const tooBig: [string, () => TestBatch][] = [
  ["no items", () => newBatch(0)],
  ["more than 10 items", () => newBatch(11)],
  ["more than 5 extra photos", () => newBatch(1, { extraPhotos: 6 })],
  ["notes over 1,000 characters", () => newBatch(1, { notes: "a".repeat(1001) })],
  ["notes over 1,000 emoji", () => newBatch(1, { notes: "👍🏽".repeat(1001) })],
];
const malformed: [string, () => TestBatch][] = [
  ["a photo used twice", () => {
    const batch = newBatch(2);
    batch.items[1].extraPhotos = [batch.items[0].mainPhoto];
    return batch;
  }],
  ["an item ID used twice", () => {
    const batch = newBatch(2);
    batch.items[1].id = batch.items[0].id;
    return batch;
  }],
  ["an ID that isn't a UUID", () => {
    const batch = newBatch();
    batch.items[0].mainPhoto = "../someone-else";
    return batch;
  }],
  ["notes that aren't text", () => {
    const batch = newBatch();
    (batch.items[0] as any).notes = 12;
    return batch;
  }],
  ["a batch ID that isn't a UUID", () => ({ ...newBatch(), id: "batch-1" })],
];

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-12-13T10:00:00Z") });
});
afterEach(() => {
  vi.useRealTimers();
});

describe("Upload links", () => {
  test("are given for each photo, and a small copy of each main photo", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 1 });

    const { httpStatus, uploads } = await endpoint.uploads(batch);

    expect(httpStatus).toBe(200);
    const [first, second] = batch.items;
    expect(uploads.map(({ photo, copy }: any) => [photo, copy])).toEqual([
      [first.mainPhoto, "full"],
      [first.mainPhoto, "small"],
      [first.extraPhotos[0], "full"],
      [second.mainPhoto, "full"],
      [second.mainPhoto, "small"],
      [second.extraPhotos[0], "full"],
    ]);
    expect(uploads[0].url).toMatch(/^https:/);
  });

  test("only take JPEGs up to 10 MB, kept under the account", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();

    const { uploads } = await endpoint.uploads(batch, "mia");

    const [{ fields }] = uploads;
    expect(fields.key).toBe(`items/mia/${batch.items[0].mainPhoto}`);
    expect(fields["Content-Type"]).toBe("image/jpeg");
    const policy = JSON.parse(Buffer.from(fields.Policy, "base64").toString());
    expect(policy.conditions).toContainEqual({ "Content-Type": "image/jpeg" });
    expect(policy.conditions).toContainEqual(["content-length-range", 1, 10485760]);
  });

  test("mark photos as unsaved, so they're cleared if the batch is never saved", async () => {
    const endpoint = await itemsEndpoint();

    const { uploads } = await endpoint.uploads(newBatch());
    endpoint.upload(uploads[0]);

    expect(endpoint.tags.get(uploads[0].fields.key)).toEqual({ unsaved: "yes" });
  });

  test("are only given for photos that haven't arrived yet", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 1 });
    const first = await endpoint.uploads(batch);
    endpoint.upload(first.uploads[0]);
    endpoint.upload(first.uploads[2]);

    const { uploads } = await endpoint.uploads(batch);

    expect(uploads.map(({ photo, copy }: any) => [photo, copy])).toEqual([
      [batch.items[0].mainPhoto, "small"],
    ]);
  });

  test.each([...tooBig, ...malformed])("are refused for a batch with %s", async (_, make) => {
    const endpoint = await itemsEndpoint();

    const { httpStatus, error } = await endpoint.uploads(make());

    expect(httpStatus).toBe(400);
    expect(error).toEqual(expect.any(String));
  });

  test("are refused for a request that isn't JSON", async () => {
    const endpoint = await itemsEndpoint();

    const { httpStatus } = await endpoint.uploadsWithBody(newBatch().id, "{items:");

    expect(httpStatus).toBe(400);
  });

  test("are given for notes of exactly 1,000 characters, emoji counting as one", async () => {
    const endpoint = await itemsEndpoint();

    const { httpStatus } = await endpoint.uploads(newBatch(1, { notes: "👍🏽".repeat(1000) }));

    expect(httpStatus).toBe(200);
  });
});

describe("Saving a batch", () => {
  test("adds its items to the collection, with one date logged", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 1, notes: "Vinnies, $8" });

    const saved = await endpoint.log(batch);

    expect(saved.httpStatus).toBe(201);
    const { items } = await endpoint.list();
    expect(items).toHaveLength(2);
    for (const [position, sent] of batch.items.entries()) {
      expect(items).toContainEqual({
        id: sent.id,
        batch: batch.id,
        loggedAt: "2026-12-13T10:00:00.000Z",
        position,
        mainPhoto: { id: sent.mainPhoto, small: expect.stringMatching(/^https:/) },
        extraPhotos: sent.extraPhotos,
        notes: "Vinnies, $8",
      });
    }
  });

  test("saves nothing until every photo has arrived", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2);
    const { uploads } = await endpoint.uploads(batch);
    for (const upload of uploads.slice(0, -1)) endpoint.upload(upload);

    const saved = await endpoint.save(batch);

    expect(saved).toMatchObject({
      httpStatus: 409,
      missing: [{ photo: batch.items[1].mainPhoto, copy: "small" }],
    });
    expect((await endpoint.list()).items).toEqual([]);
  });

  test("keeps its photos, so they aren't cleared", async () => {
    const endpoint = await itemsEndpoint();

    await endpoint.log(newBatch(2, { extraPhotos: 2 }));

    expect(endpoint.photos.size).toBe(8);
    for (const tags of endpoint.tags.values()) expect(tags).toEqual({});
  });
});

test.each([...tooBig, ...malformed])("saving a batch with %s is refused", async (_, make) => {
  const endpoint = await itemsEndpoint();

  const { httpStatus } = await endpoint.save(make());

  expect(httpStatus).toBe(400);
});

describe("Saving a batch again", () => {
  test("doesn't make duplicates, and keeps the first try's date logged", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2);
    await endpoint.log(batch);
    vi.setSystemTime(new Date("2026-12-13T10:05:00Z"));

    const again = await endpoint.log(batch);

    expect(again.httpStatus).toBe(200);
    const { items } = await endpoint.list();
    expect(items).toHaveLength(2);
    expect(items.map(({ loggedAt }: any) => loggedAt)).toEqual([
      "2026-12-13T10:00:00.000Z",
      "2026-12-13T10:00:00.000Z",
    ]);
  });

  test("replaces the first try with what's on the page now", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(3);
    await endpoint.log(batch);
    const [first, , third] = batch.items;

    const changed = { ...batch, items: [{ ...third, notes: "Actually $5" }, first] };
    await endpoint.log(changed);

    const { items } = await endpoint.list();
    expect(items.map(({ id, position, notes }: any) => ({ id, position, notes }))).toEqual(
      expect.arrayContaining([
        { id: third.id, position: 0, notes: "Actually $5" },
        { id: first.id, position: 1, notes: "" },
      ]),
    );
    expect(items).toHaveLength(2);
  });

  test("deletes the photos of items it no longer has", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 1 });
    await endpoint.log(batch);

    await endpoint.log({ ...batch, items: [batch.items[0]] });

    const removed = batch.items[1];
    const left = [...endpoint.photos.keys()];
    expect(left).toHaveLength(3);
    expect(left.some((key) => key.includes(removed.mainPhoto))).toBe(false);
    expect(left.some((key) => key.includes(removed.extraPhotos[0]))).toBe(false);
  });

  test("can't take over an item from another batch", async () => {
    const endpoint = await itemsEndpoint();
    const first = newBatch();
    await endpoint.log(first);
    const second = newBatch();
    second.items[0].id = first.items[0].id;

    const saved = await endpoint.log(second);

    expect(saved.httpStatus).toBe(409);
    const { items } = await endpoint.list();
    expect(items).toMatchObject([{ batch: first.id, mainPhoto: { id: first.items[0].mainPhoto } }]);
  });
});

describe("The daily cap", () => {
  test("stops upload links for a batch that would go over it", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    await endpoint.log(newBatch(2));

    const refused = await endpoint.uploads(newBatch(2));

    expect(refused).toEqual({ httpStatus: 429, error: "Daily cap reached", cap: 3 });
  });

  test("stops a save that would go over it, even with links given earlier", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    const late = newBatch(2);
    const { uploads } = await endpoint.uploads(late);
    for (const upload of uploads) endpoint.upload(upload);
    await endpoint.log(newBatch(2));

    const refused = await endpoint.save(late);

    expect(refused).toEqual({ httpStatus: 429, error: "Daily cap reached", cap: 3 });
    expect((await endpoint.list()).items).toHaveLength(2);
  });

  test("leaves a refused batch's photos to be cleared", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    const late = newBatch(2);
    const { uploads } = await endpoint.uploads(late);
    for (const upload of uploads) endpoint.upload(upload);
    await endpoint.log(newBatch(2));

    await endpoint.save(late);

    for (const { fields } of uploads) {
      expect(endpoint.tags.get(fields.key)).toEqual({ unsaved: "yes" });
    }
  });

  test("doesn't count a batch twice when it's tried again", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    const batch = newBatch(3);
    await endpoint.log(batch);

    expect((await endpoint.uploads(batch)).httpStatus).toBe(200);
    expect((await endpoint.save(batch)).httpStatus).toBe(200);
  });

  test("counts only the items a retry adds, and gives back the ones it removes", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    const batch = newBatch(2);
    await endpoint.log(batch);

    const grown = { ...batch, items: [...batch.items, ...newBatch(1).items] };
    expect((await endpoint.log(grown)).httpStatus).toBe(200);
    expect((await endpoint.uploads(newBatch(1))).httpStatus).toBe(429);

    await endpoint.log({ ...batch, items: [batch.items[0]] });
    expect((await endpoint.log(newBatch(2))).httpStatus).toBe(201);
  });

  test("resets at midnight UTC", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 2 });
    vi.setSystemTime(new Date("2026-12-13T23:59:59Z"));
    await endpoint.log(newBatch(2));

    vi.setSystemTime(new Date("2026-12-14T00:00:00Z"));
    const saved = await endpoint.log(newBatch(2));

    expect(saved.httpStatus).toBe(201);
  });

  test("can't be got past by saves made at the same moment", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 10 });
    const batches = [newBatch(6), newBatch(6), newBatch(6)];
    for (const batch of batches) {
      const { uploads } = await endpoint.uploads(batch);
      for (const upload of uploads) endpoint.upload(upload);
    }

    const saves = await Promise.all(batches.map((batch) => endpoint.save(batch)));

    expect(saves.map(({ httpStatus }) => httpStatus).sort()).toEqual([201, 429, 429]);
    expect((await endpoint.list()).items).toHaveLength(6);
  });
});

describe("Listing the collection", () => {
  test("only has the account's own items", async () => {
    const endpoint = await itemsEndpoint();
    await endpoint.log(newBatch(2), "mia");

    expect(await endpoint.list("leo")).toEqual({ httpStatus: 200, items: [] });
  });

  test("links to each small main photo for an hour", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch, "mia");

    const { items } = await endpoint.list("mia");

    const link = new URL(items[0].mainPhoto.small);
    expect(link.pathname).toBe(`/items/mia/${batch.items[0].mainPhoto}-small`);
    expect(link.searchParams.get("X-Amz-Expires")).toBe("3600");
  });

  test("comes in pages of 100", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 1000 });
    for (let batch = 0; batch < 11; batch++) await endpoint.log(newBatch(10));

    const first = await endpoint.list();
    const second = await endpoint.list("mia", first.next);

    expect(first.items).toHaveLength(100);
    expect(second.items).toHaveLength(10);
    expect(second.next).toBeUndefined();
    const ids = [...first.items, ...second.items].map(({ id }: any) => id);
    expect(new Set(ids).size).toBe(110);
  });

  test("refuses a page marker it didn't make", async () => {
    const endpoint = await itemsEndpoint();

    const { httpStatus } = await endpoint.list("mia", "bm90LWFuLWl0ZW0");

    expect(httpStatus).toBe(400);
  });
});

describe("Getting one item", () => {
  test("gives it as the list does, with links to its full-size photos for an hour", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 2, notes: "Hole on the left cuff" });
    await endpoint.log(batch, "mia");
    const [sent] = batch.items;

    const item = await endpoint.get(sent.id, "mia");

    expect(item).toEqual({
      httpStatus: 200,
      id: sent.id,
      batch: batch.id,
      loggedAt: "2026-12-13T10:00:00.000Z",
      position: 0,
      mainPhoto: {
        id: sent.mainPhoto,
        small: expect.stringMatching(/^https:/),
        full: expect.stringMatching(/^https:/),
      },
      extraPhotos: sent.extraPhotos.map((id) => ({ id, full: expect.stringMatching(/^https:/) })),
      notes: "Hole on the left cuff",
    });
    const links: string[] = [item.mainPhoto.full, ...item.extraPhotos.map(({ full }: any) => full)];
    expect(links.map((link) => new URL(link).pathname)).toEqual([
      `/items/mia/${sent.mainPhoto}`,
      ...sent.extraPhotos.map((id) => `/items/mia/${id}`),
    ]);
    for (const link of links) expect(new URL(link).searchParams.get("X-Amz-Expires")).toBe("3600");
  });

  test.each<[string, (endpoint: Endpoint) => Promise<string>]>([
    ["another account's", async (endpoint) => {
      const batch = newBatch();
      await endpoint.log(batch, "leo");
      return batch.items[0].id;
    }],
    ["one that was never saved", async () => randomUUID()],
    ["one taken out of its batch by saving it again", async (endpoint) => {
      const batch = newBatch(2);
      await endpoint.log(batch, "mia");
      const removed = batch.items.pop()!;
      await endpoint.log(batch, "mia");
      return removed.id;
    }],
    ["an ID that isn't a UUID", async () => "../batch#1"],
    ["an ID longer than DynamoDB takes", async () => "a".repeat(2000)],
  ])("says not found for %s", async (_, make) => {
    const endpoint = await itemsEndpoint();
    const id = await make(endpoint);

    expect(await endpoint.get(id, "mia")).toEqual({ httpStatus: 404, error: "Not found" });
  });
});
