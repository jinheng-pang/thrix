import { randomUUID } from "node:crypto";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { itemsEndpoint, newBatch, type TestBatch, type TestChange } from "../testing/items";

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
  test("gives it as the list does, plus links to its full-size photos for an hour", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 2, notes: "Hole on the left cuff" });
    await endpoint.log(batch, "mia");
    const [sent] = batch.items;

    const item = await endpoint.get(sent.id, "mia");

    const { items } = await endpoint.list("mia");
    const { httpStatus, fullSize, ...rest } = item;
    expect(httpStatus).toBe(200);
    expect(rest).toEqual({ ...items[0], mainPhoto: { ...items[0].mainPhoto, small: expect.any(String) } });
    expect(rest.notes).toBe("Hole on the left cuff");
    const photos = [sent.mainPhoto, ...sent.extraPhotos];
    expect(Object.keys(fullSize)).toEqual(photos);
    for (const photo of photos) {
      const link = new URL(fullSize[photo]);
      expect(link.pathname).toBe(`/items/mia/${photo}`);
      expect(link.searchParams.get("X-Amz-Expires")).toBe("3600");
    }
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

describe("Editing an item", () => {
  test("changes its notes and extra photos, keeping new photos and deleting removed ones", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 2, notes: "Vinnies" });
    await endpoint.log(batch);
    const [item] = batch.items;
    const [removed, kept] = item.extraPhotos;
    const added = randomUUID();

    const edited = await endpoint.edit(item.id, { extraPhotos: [kept, added], notes: "Vinnies, $8" });

    // It gives back the item as the item page gets it.
    const { httpStatus, ...shown } = await endpoint.get(item.id);
    expect(edited).toEqual({ httpStatus: 200, ...shown });
    expect(shown).toMatchObject({
      extraPhotos: [kept, added],
      notes: "Vinnies, $8",
      mainPhoto: { id: item.mainPhoto },
      loggedAt: "2026-12-13T10:00:00.000Z",
    });
    const keys = [...endpoint.photos.keys()];
    expect(keys.some((key) => key.includes(removed))).toBe(false);
    expect(endpoint.tags.get(`items/mia/${added}`)).toEqual({});
  });

  test("only gives upload links for new extra photos, marked as unsaved", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 1 });
    await endpoint.log(batch);
    const [item] = batch.items;
    const added = randomUUID();

    const { httpStatus, uploads } = await endpoint.editUploads(item.id, {
      extraPhotos: [item.extraPhotos[0], added],
      notes: "",
    });

    expect(httpStatus).toBe(200);
    expect(uploads).toMatchObject([{ photo: added, copy: "full", fields: { key: `items/mia/${added}` } }]);
    endpoint.upload(uploads[0]);
    expect(endpoint.tags.get(`items/mia/${added}`)).toEqual({ unsaved: "yes" });
  });

  test.each<[string, (item: TestBatch["items"][number]) => unknown]>([
    ["more than 5 extra photos", () => ({ extraPhotos: newBatch(1, { extraPhotos: 6 }).items[0].extraPhotos, notes: "" })],
    ["notes over 1,000 characters", (item) => ({ extraPhotos: item.extraPhotos, notes: "👍🏽".repeat(1001) })],
    ["the main photo as an extra one", (item) => ({ extraPhotos: [item.mainPhoto], notes: "" })],
    ["a photo used twice", () => {
      const photo = randomUUID();
      return { extraPhotos: [photo, photo.toUpperCase()], notes: "" };
    }],
    ["a photo ID that isn't a UUID", () => ({ extraPhotos: ["../someone-else"], notes: "" })],
    ["no notes", (item) => ({ extraPhotos: item.extraPhotos })],
  ])("is refused with %s, and changes nothing", async (_, make) => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 1, notes: "Vinnies" });
    await endpoint.log(batch);
    const [item] = batch.items;
    const change = make(item) as TestChange;

    expect((await endpoint.editUploads(item.id, change)).httpStatus).toBe(400);
    expect((await endpoint.saveEdit(item.id, change)).httpStatus).toBe(400);
    expect(await endpoint.get(item.id)).toMatchObject({ extraPhotos: item.extraPhotos, notes: "Vinnies" });
  });

  test("takes 5 extra photos and notes of 1,000 characters", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch);
    const change = { extraPhotos: newBatch(1, { extraPhotos: 5 }).items[0].extraPhotos, notes: "👍🏽".repeat(1000) };

    expect((await endpoint.edit(batch.items[0].id, change)).httpStatus).toBe(200);
  });

  test("saves nothing until every new photo has arrived", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { notes: "Vinnies" });
    await endpoint.log(batch);
    const [item] = batch.items;
    const added = randomUUID();

    const saved = await endpoint.saveEdit(item.id, { extraPhotos: [added], notes: "Changed" });

    expect(saved).toMatchObject({ httpStatus: 409, missing: [{ photo: added, copy: "full" }] });
    expect(await endpoint.get(item.id)).toMatchObject({ extraPhotos: [], notes: "Vinnies" });
  });

  test.each<[string, (endpoint: Endpoint) => Promise<string>]>([
    ["another account's item", async (endpoint) => {
      const batch = newBatch();
      await endpoint.log(batch, "leo");
      return batch.items[0].id;
    }],
    ["a deleted item", async (endpoint) => {
      const batch = newBatch();
      await endpoint.log(batch, "mia");
      await endpoint.delete(batch.items[0].id, "mia");
      return batch.items[0].id;
    }],
    ["an ID that isn't a UUID", async () => "../batch#1"],
  ])("says not found for %s", async (_, make) => {
    const endpoint = await itemsEndpoint();
    const id = await make(endpoint);
    const change = { extraPhotos: [], notes: "Mine now" };

    expect(await endpoint.editUploads(id, change, "mia")).toEqual({ httpStatus: 404, error: "Not found" });
    expect(await endpoint.saveEdit(id, change, "mia")).toEqual({ httpStatus: 404, error: "Not found" });
    expect((await endpoint.list("leo")).items.map(({ notes }: any) => notes)).not.toContain("Mine now");
  });

  test("saved on two phones at the same moment never leaves the item without a photo it has", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 1 });
    await endpoint.log(batch);
    const [item] = batch.items;
    const [kept] = item.extraPhotos;
    const added = randomUUID();
    const { uploads } = await endpoint.editUploads(item.id, { extraPhotos: [kept, added], notes: "" });
    endpoint.upload(uploads[0]);

    const saves = await Promise.all([
      endpoint.saveEdit(item.id, { extraPhotos: [], notes: "Phone A" }),
      endpoint.saveEdit(item.id, { extraPhotos: [kept, added], notes: "Phone B" }),
    ]);

    expect(saves.map(({ httpStatus }) => httpStatus)).toContain(200);
    const { extraPhotos } = await endpoint.get(item.id);
    for (const photo of extraPhotos) expect(endpoint.photos.has(`items/mia/${photo}`)).toBe(true);
  });

  test("treats a photo ID in other letter case as a new photo, as S3 does", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { extraPhotos: 1 });
    await endpoint.log(batch);
    const [item] = batch.items;
    const shouted = item.extraPhotos[0].toUpperCase();

    const saved = await endpoint.saveEdit(item.id, { extraPhotos: [shouted], notes: "" });

    expect(saved).toMatchObject({ httpStatus: 409, missing: [{ photo: shouted }] });
  });

  test("keeps the batch's record up to date, so saving the batch again deletes the right photos", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2);
    await endpoint.log(batch);
    const [edited, kept] = batch.items;
    const added = randomUUID();
    await endpoint.edit(edited.id, { extraPhotos: [added], notes: "" });

    await endpoint.log({ ...batch, items: [kept] });

    expect([...endpoint.photos.keys()].some((key) => key.includes(added))).toBe(false);
  });
});

describe("Deleting an item", () => {
  test("takes it out of the collection, and deletes all its photos", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 2 });
    await endpoint.log(batch);
    const [gone, kept] = batch.items;

    const deleted = await endpoint.delete(gone.id);

    expect(deleted).toEqual({ httpStatus: 204 });
    const { items } = await endpoint.list();
    expect(items.map(({ id }: any) => id)).toEqual([kept.id]);
    expect((await endpoint.get(gone.id)).httpStatus).toBe(404);
    const left = [...endpoint.photos.keys()];
    expect(left).toHaveLength(4);
    for (const photo of [gone.mainPhoto, ...gone.extraPhotos]) {
      expect(left.some((key) => key.includes(photo))).toBe(false);
    }
  });

  test("counts as done when it's already gone", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch);
    await endpoint.delete(batch.items[0].id);

    expect(await endpoint.delete(batch.items[0].id)).toEqual({ httpStatus: 204 });
    expect(await endpoint.delete("not-a-uuid")).toEqual({ httpStatus: 204 });
  });

  test("leaves another account's item alone, and looks the same as one that isn't there", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch, "leo");

    expect(await endpoint.delete(batch.items[0].id, "mia")).toEqual({ httpStatus: 204 });
    expect((await endpoint.list("leo")).items).toHaveLength(1);
    expect(endpoint.photos.size).toBe(2);
  });

  test("stops an old save of its batch, tried again, from bringing it back", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 1 });
    await endpoint.log(batch);
    const [gone, kept] = batch.items;
    await endpoint.delete(gone.id);

    const again = await endpoint.log(batch);

    expect(again.httpStatus).toBe(200);
    expect(again.items.map(({ id }: any) => id)).toEqual([kept.id]);
    expect((await endpoint.list()).items.map(({ id }: any) => id)).toEqual([kept.id]);
    expect([...endpoint.photos.keys()].some((key) => key.includes(gone.mainPhoto))).toBe(false);
  });

  test("doesn't give back its place in the daily cap", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 2 });
    const batch = newBatch(2);
    await endpoint.log(batch);

    await endpoint.delete(batch.items[0].id);

    expect((await endpoint.uploads(newBatch(1))).httpStatus).toBe(429);
    // Nor does trying the old save again use it up twice.
    expect((await endpoint.log(batch)).httpStatus).toBe(200);
  });
});
