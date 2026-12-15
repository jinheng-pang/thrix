import { randomUUID } from "node:crypto";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import {
  itemsEndpoint,
  newBatch,
  newHaul,
  newPlace,
  placeHaul,
  type TestBatch,
  type TestChange,
  type TestHaul,
  type TestHaulEdit,
} from "../testing/items";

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
        haul: batch.haul!.id,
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

  test("leaves items already saved as they are, and only adds new ones", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 1 });
    await endpoint.log(batch);
    const [first, second] = batch.items;
    const added = newBatch(1).items[0];

    // The page changed one item, took one off, and added one.
    const again = await endpoint.log({ ...batch, items: [{ ...first, notes: "Actually $5" }, added] });

    expect(again.httpStatus).toBe(200);
    const { items } = await endpoint.list();
    expect(items.map(({ id, position, notes }: any) => ({ id, position, notes }))).toEqual(
      expect.arrayContaining([
        { id: first.id, position: 0, notes: "" },
        { id: second.id, position: 1, notes: "" },
        { id: added.id, position: 2, notes: "" },
      ]),
    );
    expect(items).toHaveLength(3);
    expect(again.items).toHaveLength(3);
    for (const photo of [second.mainPhoto, second.extraPhotos[0]]) {
      expect([...endpoint.photos.keys()].some((key) => key.includes(photo))).toBe(true);
    }
  });

  test("doesn't undo an edit made since the first try", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1);
    await endpoint.log(batch);
    const [item] = batch.items;
    const extra = randomUUID();
    await endpoint.edit(item.id, { extraPhotos: [extra], notes: "Edited" });

    await endpoint.log(batch);

    expect(await endpoint.get(item.id)).toMatchObject({ notes: "Edited", extraPhotos: [extra] });
    expect([...endpoint.photos.keys()].some((key) => key.includes(extra))).toBe(true);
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

  test("counts only the items a retry adds", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    const batch = newBatch(2);
    await endpoint.log(batch);

    const grown = { ...batch, items: [batch.items[0], ...newBatch(1).items] };
    expect((await endpoint.log(grown)).httpStatus).toBe(200);
    expect((await endpoint.uploads(newBatch(1))).httpStatus).toBe(429);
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

describe("Hauls", () => {
  test("a new one is made with the batch it's sent with, and the reply has it", async () => {
    const endpoint = await itemsEndpoint();
    const haul = newHaul("Vinted", "2026-12-12");
    const batch = newBatch(2, { haul });

    const saved = await endpoint.log(batch);

    expect(saved.httpStatus).toBe(201);
    expect(saved.haul).toEqual({ id: haul.id, name: "Vinted", date: "2026-12-12", itemCount: 2 });
    expect(saved.items.map((item: any) => item.haul)).toEqual([haul.id, haul.id]);
    const listed = await endpoint.list();
    expect(listed.hauls).toEqual([saved.haul]);
    expect(listed.items.map((item: any) => item.haul)).toEqual([haul.id, haul.id]);
  });

  test("an existing one gets another batch, and counts all its items", async () => {
    const endpoint = await itemsEndpoint();
    const haul = newHaul("Vinted", "2026-12-12");
    await endpoint.log(newBatch(2, { haul }));

    const saved = await endpoint.log(newBatch(3, { haul: { id: haul.id } }));

    expect(saved.httpStatus).toBe(201);
    expect(saved.haul).toEqual({ ...haul, itemCount: 5 });
    expect((await endpoint.list()).hauls).toEqual([saved.haul]);
  });

  test("a retry makes no second haul, and keeps the one it was first saved with", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2);
    await endpoint.log(batch);
    const other = await endpoint.log(newBatch(1));

    const again = await endpoint.log({ ...batch, haul: newHaul("Somewhere else") });
    const moved = await endpoint.log({ ...batch, haul: { id: other.haul.id } });

    expect(again).toMatchObject({ httpStatus: 200, haul: { ...batch.haul, itemCount: 2 } });
    expect(moved).toMatchObject({ httpStatus: 200, haul: { ...batch.haul, itemCount: 2 } });
    const { hauls } = await endpoint.list();
    expect(hauls).toHaveLength(2);
    expect(hauls).toContainEqual({ ...other.haul, itemCount: 1 });
  });

  test("a new one isn't made when its batch hits the daily cap", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 3 });
    const late = newBatch(2);
    const { uploads } = await endpoint.uploads(late);
    for (const upload of uploads) endpoint.upload(upload);
    const first = await endpoint.log(newBatch(2));

    expect((await endpoint.save(late)).httpStatus).toBe(429);
    expect((await endpoint.list()).hauls).toEqual([first.haul]);
  });

  test("a new one isn't made when its batch fails, and an existing one keeps its count", async () => {
    const endpoint = await itemsEndpoint();
    const first = newBatch();
    const saved = await endpoint.log(first);
    const taken = newBatch(2);
    taken.items[1].id = first.items[0].id;
    const takenToo = newBatch(2, { haul: { id: saved.haul.id } });
    takenToo.items[1].id = first.items[0].id;

    expect((await endpoint.log(taken)).httpStatus).toBe(409);
    expect((await endpoint.log(takenToo)).httpStatus).toBe(409);
    expect((await endpoint.list()).hauls).toEqual([saved.haul]);
  });

  test("count one less for each item deleted, and the last one's delete removes the haul", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2);
    await endpoint.log(batch);
    const [first, second] = batch.items;

    await endpoint.delete(first.id);
    expect((await endpoint.list()).hauls).toEqual([{ ...batch.haul, itemCount: 1 }]);

    await endpoint.delete(second.id);
    expect((await endpoint.list()).hauls).toEqual([]);
  });

  test("count right when batches are saved to it at the same moment", async () => {
    const endpoint = await itemsEndpoint();
    const first = newBatch();
    const { haul } = await endpoint.log(first);
    const batches = [newBatch(2), newBatch(3), newBatch(4)].map((batch) => ({ ...batch, haul: { id: haul.id } }));
    for (const batch of batches) {
      const { uploads } = await endpoint.uploads(batch);
      for (const upload of uploads) endpoint.upload(upload);
    }

    await Promise.all(batches.map((batch) => endpoint.save(batch)));

    expect((await endpoint.list()).hauls).toEqual([{ ...haul, itemCount: 10 }]);
  });

  test("a save and a delete at the same moment leave no empty haul and no wrong count", async () => {
    for (let round = 0; round < 5; round++) {
      const endpoint = await itemsEndpoint();
      const first = newBatch();
      const { haul } = await endpoint.log(first);
      const late = { ...newBatch(2), haul: { id: haul.id } };
      const { uploads } = await endpoint.uploads(late);
      for (const upload of uploads) endpoint.upload(upload);

      await Promise.all([endpoint.delete(first.items[0].id), endpoint.save(late)]);

      const { items, hauls } = await endpoint.list();
      expect(hauls).toEqual(items.length > 0 ? [{ ...haul, itemCount: items.length }] : []);
    }
  });

  test("a removed one can't get a batch, and the app is told it was removed", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch);
    await endpoint.delete(batch.items[0].id);

    const refused = await endpoint.log(newBatch(1, { haul: { id: batch.haul!.id } }));

    expect(refused).toEqual({ httpStatus: 409, error: "The haul was removed", removedHaul: batch.haul!.id });
    expect(await endpoint.list()).toMatchObject({ items: [], hauls: [] });
  });

  test("another account's looks the same as a removed one, and is left alone", async () => {
    const endpoint = await itemsEndpoint();
    const leos = newBatch();
    await endpoint.log(leos, "leo");
    const mias = newBatch(1, { haul: { id: leos.haul!.id } });

    const refused = await endpoint.log(mias, "mia");
    // Sending it as new doesn't add to Leo's either.
    const asNew = await endpoint.log({ ...newBatch(), haul: { ...newHaul(), id: leos.haul!.id } }, "mia");

    expect(refused).toMatchObject({ httpStatus: 409, removedHaul: leos.haul!.id });
    expect(asNew.httpStatus).toBe(201);
    expect((await endpoint.list("leo")).hauls).toEqual([{ ...leos.haul, itemCount: 1 }]);
  });
});

describe("Saving a batch with a haul", () => {
  const refused: [string, () => TestBatch][] = [
    ["no haul", () => ({ ...newBatch(), haul: undefined })],
    ["a haul ID that isn't a UUID", () => newBatch(1, { haul: { id: "vinnies" } })],
    ["a new haul with no date", () => newBatch(1, { haul: { id: randomUUID(), name: "Vinnies" } as any })],
    ["a new haul with no name", () => newBatch(1, { haul: { id: randomUUID(), date: "2026-12-13" } as any })],
    ["a blank name", () => newBatch(1, { haul: newHaul("   ") })],
    ["a name over 60 characters", () => newBatch(1, { haul: newHaul("a".repeat(61)) })],
    ["a name over 60 emoji", () => newBatch(1, { haul: newHaul("👍🏽".repeat(61)) })],
    ["a name on two lines", () => newBatch(1, { haul: newHaul("Vinnies\nSurry Hills") })],
    ["a date that isn't a day", () => newBatch(1, { haul: newHaul("Vinnies", "2026-02-30") })],
    ["a date with a time", () => newBatch(1, { haul: newHaul("Vinnies", "2026-12-13T10:00:00Z") })],
    ["a date two days ahead", () => newBatch(1, { haul: newHaul("Vinnies", "2026-12-15") })],
    ["a name and a place", () => newBatch(1, { haul: { ...placeHaul(), name: "Vinnies" } as any })],
    ["a place and no date", () => newBatch(1, { haul: { id: randomUUID(), place: newPlace() } as any })],
    ["a place that isn't an object", () => newBatch(1, { haul: { ...placeHaul(), place: "Vinnies" } as any })],
    ["a place ID that isn't a UUID", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { id: "vinnies" })) })],
    ["a place with a blank name", () => newBatch(1, { haul: placeHaul(newPlace("  ")) })],
    ["a place name over 100 characters", () => newBatch(1, { haul: placeHaul(newPlace("a".repeat(101))) })],
    ["a place name on two lines", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies\nCamberwell")) })],
    ["a latitude over 90", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { latitude: 90.1 })) })],
    ["a longitude under -180", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { longitude: -180.1 })) })],
    ["coordinates that aren't numbers", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { latitude: "1" as any })) })],
    ["no area", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { area: undefined as any })) })],
    ["an area over 100 characters", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { area: "a".repeat(101) })) })],
    ["a source that isn't Apple Maps or a pin", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { source: "google" as any })) })],
    ["a pin with an Apple ID", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { source: "pin" })) })],
    ["an Apple ID that isn't text", () => newBatch(1, { haul: placeHaul(newPlace("Vinnies", { appleId: 12 as any })) })],
  ];

  test.each(refused)("is refused with %s", async (_, make) => {
    const endpoint = await itemsEndpoint();

    const saved = await endpoint.log(make());

    expect(saved).toEqual({ httpStatus: 400, error: expect.any(String) });
    expect(await endpoint.list()).toMatchObject({ items: [], hauls: [], places: [] });
  });

  test("trims a place's name and area", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace("  Vinnies ", { area: " Camberwell  " });

    const saved = await endpoint.log(newBatch(1, { haul: placeHaul(place) }));

    expect(saved.place).toMatchObject({ name: "Vinnies", area: "Camberwell" });
  });

  test("takes a place name of 100 characters, and coordinates at the edges", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace("👍🏽".repeat(100), { latitude: -90, longitude: 180 });

    const saved = await endpoint.log(newBatch(1, { haul: placeHaul(place) }));

    expect(saved.httpStatus).toBe(201);
  });

  test("takes tomorrow, so a day ahead of UTC is never refused", async () => {
    const endpoint = await itemsEndpoint();

    const saved = await endpoint.log(newBatch(1, { haul: newHaul("Vinnies", "2026-12-14") }));

    expect(saved.httpStatus).toBe(201);
  });

  test("takes any day in the past", async () => {
    const endpoint = await itemsEndpoint();

    const saved = await endpoint.log(newBatch(1, { haul: newHaul("Vinnies", "1999-01-01") }));

    expect(saved.httpStatus).toBe(201);
  });

  test("trims the name, and takes 60 characters counted as the app counts them", async () => {
    const endpoint = await itemsEndpoint();
    const name = "👍🏽".repeat(60);

    const saved = await endpoint.log(newBatch(1, { haul: newHaul(`  ${name} `) }));

    expect(saved.haul.name).toBe(name);
  });

  test("lets two hauls have the same name", async () => {
    const endpoint = await itemsEndpoint();
    await endpoint.log(newBatch(1, { haul: newHaul("Vinnies") }));

    await endpoint.log(newBatch(1, { haul: newHaul("Vinnies") }));

    expect((await endpoint.list()).hauls).toHaveLength(2);
  });
});

describe("Places", () => {
  test("a new one is made with the haul it's sent with, which takes no name of its own", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace("Vinnies Camberwell");
    const haul = placeHaul(place, "2026-12-12");

    const saved = await endpoint.log(newBatch(2, { haul }));

    expect(saved.httpStatus).toBe(201);
    expect(saved.haul).toEqual({ id: haul.id, place: place.id, date: "2026-12-12", itemCount: 2 });
    expect(saved.place).toEqual({ ...place, haulCount: 1 });
    const listed = await endpoint.list();
    expect(listed.hauls).toEqual([saved.haul]);
    expect(listed.places).toEqual([saved.place]);
  });

  test("an existing one counts another haul, and keeps its details", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace("Vinnies Camberwell");
    await endpoint.log(newBatch(1, { haul: placeHaul(place) }));

    const renamed = { ...place, name: "Vinnies", latitude: 0, area: "" };
    const saved = await endpoint.log(newBatch(1, { haul: placeHaul(renamed, "2026-12-13") }));

    expect(saved.httpStatus).toBe(201);
    expect(saved.place).toEqual({ ...place, haulCount: 2 });
    expect((await endpoint.list()).places).toEqual([saved.place]);
  });

  test("is removed with its last haul, in the delete of that haul's last item", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const first = newBatch(2, { haul: placeHaul(place) });
    const second = newBatch(1, { haul: placeHaul(place) });
    await endpoint.log(first);
    await endpoint.log(second);

    await endpoint.delete(second.items[0].id);
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);

    await endpoint.delete(first.items[0].id);
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);

    await endpoint.delete(first.items[1].id);
    expect(await endpoint.list()).toMatchObject({ hauls: [], places: [] });
  });

  test("count a haul once, so a retried save doesn't count it twice", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const batch = newBatch(2, { haul: placeHaul(place) });
    await endpoint.log(batch);

    const again = await endpoint.log(batch);
    const more = await endpoint.log(newBatch(1, { haul: { id: batch.haul!.id } }));

    expect(again).toMatchObject({ httpStatus: 200, place: { ...place, haulCount: 1 } });
    expect(more).toMatchObject({ httpStatus: 201, place: { ...place, haulCount: 1 } });
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test("a removed one comes back with the same ID when a new haul is sent with it", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const first = newBatch(1, { haul: placeHaul(place) });
    await endpoint.log(first);
    // Its last haul went on another phone.
    await endpoint.delete(first.items[0].id);

    const saved = await endpoint.log(newBatch(1, { haul: placeHaul(place) }));

    expect(saved.httpStatus).toBe(201);
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test("isn't made by a retry of a batch whose items were all deleted", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(1, { haul: placeHaul() });
    await endpoint.log(batch);
    await endpoint.delete(batch.items[0].id);

    expect((await endpoint.log(batch)).httpStatus).toBe(200);
    expect(await endpoint.list()).toMatchObject({ hauls: [], places: [] });
  });

  test("can be a custom pin, with no Apple ID and no area", async () => {
    const endpoint = await itemsEndpoint();
    const { appleId, ...pin } = newPlace("Nan's garage sale", { source: "pin", area: "" });

    const saved = await endpoint.log(newBatch(1, { haul: placeHaul(pin) }));

    expect(saved.httpStatus).toBe(201);
    expect((await endpoint.list()).places).toEqual([{ ...pin, haulCount: 1 }]);
  });

  test("only counts in the account's own, so another account's ID makes a new one", async () => {
    const endpoint = await itemsEndpoint();
    const leos = newPlace("Leo's shop");
    await endpoint.log(newBatch(1, { haul: placeHaul(leos) }), "leo");

    const saved = await endpoint.log(newBatch(1, { haul: placeHaul({ ...leos, name: "Mia's shop" }) }), "mia");

    expect(saved.httpStatus).toBe(201);
    expect((await endpoint.list("mia")).places).toEqual([{ ...leos, name: "Mia's shop", haulCount: 1 }]);
    expect((await endpoint.list("leo")).places).toEqual([{ ...leos, haulCount: 1 }]);
  });

  test("count right when hauls are made with one at the same moment", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const batches = [1, 2, 3].map(() => newBatch(1, { haul: placeHaul(place) }));
    for (const batch of batches) {
      const { uploads } = await endpoint.uploads(batch);
      for (const upload of uploads) endpoint.upload(upload);
    }

    await Promise.all(batches.map((batch) => endpoint.save(batch)));

    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 3 }]);
  });
});

describe("Listing the collection", () => {
  test("only has the account's own items, hauls and places", async () => {
    const endpoint = await itemsEndpoint();
    await endpoint.log(newBatch(2, { haul: placeHaul() }), "mia");

    expect(await endpoint.list("leo")).toEqual({ httpStatus: 200, items: [], hauls: [], places: [] });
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
    // Every haul and place comes with the last page only.
    expect(first.hauls).toBeUndefined();
    expect(first.places).toBeUndefined();
    expect(second.hauls).toHaveLength(11);
    expect(second.places).toEqual([]);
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

    // It gives back the item as the item page gets it, and the haul it's in.
    const { httpStatus, ...shown } = await endpoint.get(item.id);
    expect(edited).toEqual({ httpStatus: 200, ...shown, hauls: [{ ...batch.haul, itemCount: 1 }], places: [] });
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
});

describe("Moving an item to another haul", () => {
  /** An item in one haul, and another haul with an item of its own. */
  async function twoHauls({ from = newHaul("Vinted") as TestHaul, to = newHaul("Savers") as TestHaul, count = 2 } = {}) {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(count, { haul: from });
    await endpoint.log(batch);
    await endpoint.log(newBatch(1, { haul: to }));
    return { endpoint, batch, item: batch.items[0] };
  }

  test("that's already saved changes both counts, and replies with the item and its haul", async () => {
    const from = newHaul("Vinted");
    const to = newHaul("Savers");
    const { endpoint, item } = await twoHauls({ from, to });

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "Moved", haul: { id: to.id } });

    expect(moved).toMatchObject({
      httpStatus: 200,
      id: item.id,
      haul: to.id,
      notes: "Moved",
      loggedAt: "2026-12-13T10:00:00.000Z",
      hauls: [{ ...to, itemCount: 2 }],
      places: [],
    });
    const { hauls } = await endpoint.list();
    expect(hauls).toHaveLength(2);
    expect(hauls).toEqual(expect.arrayContaining([{ ...from, itemCount: 1 }, { ...to, itemCount: 2 }]));
    expect((await endpoint.get(item.id)).haul).toBe(to.id);
  });

  test("that's new makes it, with a name", async () => {
    const { endpoint, batch, item } = await twoHauls();
    const made = newHaul("  Gift from Mum ", "2026-12-01");

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: made });

    const after = { ...made, name: "Gift from Mum", itemCount: 1 };
    expect(moved).toMatchObject({ httpStatus: 200, haul: made.id, hauls: [after], places: [] });
    const { hauls } = await endpoint.list();
    expect(hauls).toHaveLength(3);
    expect(hauls).toContainEqual(after);
    expect(hauls).toContainEqual({ ...batch.haul, itemCount: 1 });
  });

  test("that's new makes its place too, and the reply has it", async () => {
    const { endpoint, item } = await twoHauls();
    const place = newPlace();
    const made = placeHaul(place);

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: made });

    expect(moved).toMatchObject({
      httpStatus: 200,
      hauls: [{ id: made.id, place: place.id, date: made.date, itemCount: 1 }],
      places: [{ ...place, haulCount: 1 }],
    });
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test("that's new at a place already saved counts there, and keeps the place's details", async () => {
    const place = newPlace("Savers Brunswick");
    const { endpoint, item } = await twoHauls({ to: placeHaul(place) });

    const moved = await endpoint.edit(item.id, {
      extraPhotos: [],
      notes: "",
      haul: placeHaul({ ...place, name: "Renamed" }, "2026-12-02"),
    });

    expect(moved.places).toEqual([{ ...place, haulCount: 2 }]);
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 2 }]);
  });

  test("that's new at a place removed meanwhile brings the place back", async () => {
    const place = newPlace();
    const { endpoint, item } = await twoHauls();
    const gone = newBatch(1, { haul: placeHaul(place) });
    await endpoint.log(gone);
    await endpoint.delete(gone.items[0].id);

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: placeHaul(place) });

    expect(moved).toMatchObject({ httpStatus: 200, places: [{ ...place, haulCount: 1 }] });
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test("as the last one out removes its old haul, and a place no other haul uses", async () => {
    const to = newHaul("Savers");
    const { endpoint, item } = await twoHauls({ from: placeHaul(), to, count: 1 });

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: { id: to.id } });

    expect(moved.httpStatus).toBe(200);
    expect(await endpoint.list()).toMatchObject({ hauls: [{ ...to, itemCount: 2 }], places: [] });
  });

  test("as the last one out keeps a place another haul uses", async () => {
    const place = newPlace();
    const to = placeHaul(place, "2026-12-01");
    const { endpoint, item } = await twoHauls({ from: placeHaul(place), to, count: 1 });

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: { id: to.id } });

    expect(moved.places).toEqual([{ ...place, haulCount: 1 }]);
    expect(await endpoint.list()).toMatchObject({
      hauls: [{ id: to.id, itemCount: 2 }],
      places: [{ ...place, haulCount: 1 }],
    });
  });

  test("as the last one out, to a new one at the same place, leaves the place's count alone", async () => {
    const place = newPlace();
    const { endpoint, item } = await twoHauls({ from: placeHaul(place), count: 1 });
    const made = placeHaul(place, "2026-12-01");

    const moved = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: made });

    expect(moved).toMatchObject({ httpStatus: 200, hauls: [{ id: made.id }], places: [{ ...place, haulCount: 1 }] });
    const { hauls, places } = await endpoint.list();
    expect(hauls).toHaveLength(2);
    expect(places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test.each<[string, (from: string) => TestHaul | undefined]>([
    ["no haul", () => undefined],
    ["its own haul", (from) => ({ id: from })],
    ["its own haul sent as a new one", (from) => ({ ...newHaul("Renamed"), id: from })],
  ])("doesn't happen with %s", async (_, choose) => {
    const { endpoint, batch, item } = await twoHauls({ from: placeHaul() });
    const before = await endpoint.list();

    const edited = await endpoint.edit(item.id, {
      extraPhotos: [],
      notes: "Changed",
      haul: choose(batch.haul!.id),
    });

    expect(edited).toMatchObject({
      httpStatus: 200,
      notes: "Changed",
      haul: batch.haul!.id,
      hauls: [{ id: batch.haul!.id, itemCount: 2 }],
      places: [{ haulCount: 1 }],
    });
    const after = await endpoint.list();
    expect(after.hauls).toEqual(before.hauls);
    expect(after.places).toEqual(before.places);
  });

  test("tried again makes no second haul, and counts nothing twice", async () => {
    const { endpoint, item } = await twoHauls({ from: placeHaul(), count: 1 });
    const change = { extraPhotos: [], notes: "", haul: placeHaul(newPlace("Salvos")) };

    const first = await endpoint.edit(item.id, change);
    const listed = await endpoint.list();
    const again = await endpoint.edit(item.id, change);

    expect(again).toEqual(first);
    expect(await endpoint.list()).toEqual(listed);
    expect(listed.hauls).toHaveLength(2);
  });

  test("is refused when that haul was removed, and changes nothing", async () => {
    const { endpoint, batch, item } = await twoHauls();
    const gone = newBatch();
    await endpoint.log(gone);
    await endpoint.delete(gone.items[0].id);
    const added = randomUUID();
    const change = { extraPhotos: [added], notes: "Changed", haul: { id: gone.haul!.id } };

    const refused = await endpoint.edit(item.id, change);

    expect(refused).toEqual({ httpStatus: 409, error: "The haul was removed", removedHaul: gone.haul!.id });
    expect(await endpoint.get(item.id)).toMatchObject({ extraPhotos: [], notes: "", haul: batch.haul!.id });
    // Its new photo is left to be cleared.
    expect(endpoint.tags.get(`items/mia/${added}`)).toEqual({ unsaved: "yes" });
  });

  test("to another account's looks the same as a removed one, and leaves it alone", async () => {
    const { endpoint, item } = await twoHauls();
    const leos = newBatch();
    await endpoint.log(leos, "leo");

    const refused = await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: { id: leos.haul!.id } });

    expect(refused).toEqual({ httpStatus: 409, error: "The haul was removed", removedHaul: leos.haul!.id });
    expect((await endpoint.list("leo")).hauls).toEqual([{ ...leos.haul, itemCount: 1 }]);
  });

  test.each<[string, unknown]>([
    ["no ID", { name: "Vinnies", date: "2026-12-13" }],
    ["an ID that isn't a UUID", { id: "vinnies" }],
    ["a blank name", newHaul("  ")],
    ["no date", { id: randomUUID(), name: "Vinnies" }],
    ["a date two days ahead", newHaul("Vinnies", "2026-12-15")],
    ["a name and a place", { ...placeHaul(), name: "Vinnies" }],
    ["a place with no name", placeHaul(newPlace(""))],
    ["nothing in it", null],
  ])("is refused for a haul with %s, and changes nothing", async (_, haul) => {
    const { endpoint, item } = await twoHauls();
    const before = await endpoint.list();

    const refused = await endpoint.saveEdit(item.id, { extraPhotos: [], notes: "Changed", haul: haul as TestHaul });

    expect(refused).toEqual({ httpStatus: 400, error: expect.any(String) });
    expect(await endpoint.list()).toEqual(before);
  });

  test("isn't undone by saving its batch again, which counts nothing twice", async () => {
    const to = newHaul("Savers");
    const { endpoint, batch, item } = await twoHauls({ to });
    await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: { id: to.id } });
    const before = await endpoint.list();

    const again = await endpoint.log(batch);

    expect(again.httpStatus).toBe(200);
    expect(again.items.map(({ haul }: any) => haul)).toEqual([to.id, batch.haul!.id]);
    expect(await endpoint.list()).toEqual(before);
  });

  test.each(["as new", "by its ID"])(
    "as the last one out isn't undone by saving its batch again with the old haul %s",
    async (sent) => {
      const to = newHaul("Savers");
      const { endpoint, batch, item } = await twoHauls({ from: placeHaul(), to, count: 1 });
      await endpoint.edit(item.id, { extraPhotos: [], notes: "", haul: { id: to.id } });
      const before = await endpoint.list();

      const again = await endpoint.log(sent === "as new" ? batch : { ...batch, haul: { id: batch.haul!.id } });

      expect(again).toMatchObject({ httpStatus: 200, items: [{ id: item.id, haul: to.id }] });
      expect(await endpoint.list()).toEqual(before);
    },
  );

  test("on two phones at the same moment keeps one of them, and counts stay right", async () => {
    for (let round = 0; round < 5; round++) {
      const endpoint = await itemsEndpoint();
      const batch = newBatch(1, { haul: placeHaul(newPlace("First")) });
      await endpoint.log(batch);
      const to = [placeHaul(newPlace("Second")), placeHaul(newPlace("Third"))];

      const moves = await Promise.all(
        to.map((haul) => endpoint.saveEdit(batch.items[0].id, { extraPhotos: [], notes: "", haul })),
      );

      expect(moves.map(({ httpStatus }) => httpStatus)).toEqual([200, 200]);
      const { items, hauls, places } = await endpoint.list();
      expect(hauls).toEqual([{ id: items[0].haul, place: places[0].id, date: "2026-12-13", itemCount: 1 }]);
      expect(places).toHaveLength(1);
      expect(places[0].haulCount).toBe(1);
    }
  });

  test("of two items out of one haul at the same moment removes it, and counts both", async () => {
    for (let round = 0; round < 5; round++) {
      const to = newHaul("Savers");
      const { endpoint, batch } = await twoHauls({ from: placeHaul(), to });

      await Promise.all(
        batch.items.map(({ id }) => endpoint.saveEdit(id, { extraPhotos: [], notes: "", haul: { id: to.id } })),
      );

      expect(await endpoint.list()).toMatchObject({ hauls: [{ ...to, itemCount: 3 }], places: [] });
    }
  });

  test("out of a haul as it's deleted leaves no wrong count, and no item without its photos", async () => {
    for (let round = 0; round < 10; round++) {
      const to = placeHaul(newPlace("Savers"));
      const { endpoint, batch, item } = await twoHauls({ from: placeHaul(), to, count: 3 });

      await Promise.all([
        endpoint.deleteHaul(batch.haul!.id),
        endpoint.saveEdit(item.id, { extraPhotos: [], notes: "", haul: { id: to.id } }),
      ]);

      const { items, hauls, places } = await endpoint.list();
      expect(hauls).toEqual([{ id: to.id, place: to.place.id, date: to.date, itemCount: items.length }]);
      expect(places).toEqual([{ ...to.place, haulCount: 1 }]);
      for (const { mainPhoto } of items) expect(endpoint.photos.has(`items/mia/${mainPhoto.id}`)).toBe(true);
    }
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

describe("Editing a haul", () => {
  test("changes its name and date, and keeps its items", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { haul: newHaul("Vinnies", "2026-12-12") });
    await endpoint.log(batch);

    const edited = await endpoint.editHaul(batch.haul!.id, { name: "  Vinted ", date: "2026-12-10" });

    const haul = { id: batch.haul!.id, name: "Vinted", date: "2026-12-10", itemCount: 2 };
    expect(edited).toEqual({ httpStatus: 200, haul, places: [] });
    const listed = await endpoint.list();
    expect(listed.hauls).toEqual([haul]);
    expect(listed.items).toHaveLength(2);
  });

  test("from a name to a place makes the place, and drops the name", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch);
    const place = newPlace();

    const edited = await endpoint.editHaul(batch.haul!.id, { place, date: "2026-12-13" });

    const haul = { id: batch.haul!.id, place: place.id, date: "2026-12-13", itemCount: 1 };
    expect(edited).toEqual({ httpStatus: 200, haul, places: [{ ...place, haulCount: 1 }] });
    expect(await endpoint.list()).toMatchObject({ hauls: [haul], places: edited.places });
    expect((await endpoint.list()).hauls[0]).not.toHaveProperty("name");
  });

  test("from a place to a name takes one off the place, and removes it at none", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const [first, second] = [newBatch(1, { haul: placeHaul(place) }), newBatch(1, { haul: placeHaul(place) })];
    await endpoint.log(first);
    await endpoint.log(second);
    const details = { name: "Vinted", date: "2026-12-13" };

    const kept = await endpoint.editHaul(first.haul!.id, details);
    expect(kept).toEqual({
      httpStatus: 200,
      haul: { id: first.haul!.id, ...details, itemCount: 1 },
      places: [{ ...place, haulCount: 1 }],
    });
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);

    const removed = await endpoint.editHaul(second.haul!.id, details);
    expect(removed.places).toEqual([{ ...place, haulCount: 0 }]);
    expect((await endpoint.list()).places).toEqual([]);
  });

  test("from one place to another moves its count, and keeps the new place's details", async () => {
    const endpoint = await itemsEndpoint();
    const [from, to] = [newPlace("Vinnies"), newPlace("Salvos")];
    const batch = newBatch(1, { haul: placeHaul(from) });
    await endpoint.log(batch);
    await endpoint.log(newBatch(1, { haul: placeHaul(to) }));

    const edited = await endpoint.editHaul(batch.haul!.id, {
      place: { ...to, name: "Salvos, renamed by Apple" },
      date: "2026-12-13",
    });

    expect(edited.haul.place).toBe(to.id);
    expect(edited.places).toEqual([{ ...from, haulCount: 0 }, { ...to, haulCount: 2 }]);
    expect((await endpoint.list()).places).toEqual([{ ...to, haulCount: 2 }]);
  });

  test("with the same place picked again leaves its count and details alone", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const batch = newBatch(1, { haul: placeHaul(place) });
    await endpoint.log(batch);

    const edited = await endpoint.editHaul(batch.haul!.id, {
      place: { ...place, name: "Another name" },
      date: "2026-12-01",
    });

    expect(edited.haul).toEqual({ id: batch.haul!.id, place: place.id, date: "2026-12-01", itemCount: 1 });
    expect(edited.places).toEqual([{ ...place, haulCount: 1 }]);
    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test("brings back a place removed meanwhile, with the same ID", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const last = newBatch(1, { haul: placeHaul(place) });
    await endpoint.log(last);
    const batch = newBatch();
    await endpoint.log(batch);
    await endpoint.delete(last.items[0].id);

    await endpoint.editHaul(batch.haul!.id, { place, date: "2026-12-13" });

    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  test("at the same moment as a batch is saved into it keeps the right count", async () => {
    for (let round = 0; round < 5; round++) {
      const endpoint = await itemsEndpoint();
      const first = newBatch();
      const { haul } = await endpoint.log(first);
      const late = { ...newBatch(2), haul: { id: haul.id } };
      const { uploads } = await endpoint.uploads(late);
      for (const upload of uploads) endpoint.upload(upload);
      const place = newPlace();

      const [edited, saved] = await Promise.all([
        endpoint.editHaul(haul.id, { place, date: "2026-12-01" }),
        endpoint.save(late),
      ]);

      expect([edited.httpStatus, saved.httpStatus]).toEqual([200, 201]);
      expect(await endpoint.list()).toMatchObject({
        hauls: [{ id: haul.id, place: place.id, date: "2026-12-01", itemCount: 3 }],
        places: [{ ...place, haulCount: 1 }],
      });
    }
  });

  test("on two phones at the same moment keeps one of them, and place counts stay right", async () => {
    for (let round = 0; round < 5; round++) {
      const endpoint = await itemsEndpoint();
      const places = [newPlace("First"), newPlace("Second"), newPlace("Third")];
      const batch = newBatch(1, { haul: placeHaul(places[0]) });
      await endpoint.log(batch);

      const edits = await Promise.all(
        places.slice(1).map((place) => endpoint.editHaul(batch.haul!.id, { place, date: "2026-12-13" })),
      );

      expect(edits.map(({ httpStatus }) => httpStatus)).toEqual([200, 200]);
      const { hauls, places: left } = await endpoint.list();
      expect(left).toEqual([{ ...places.find(({ id }) => id === hauls[0].place), haulCount: 1 }]);
    }
  });

  test("at the same moment as its last item is deleted leaves no haul and no place", async () => {
    for (let round = 0; round < 10; round++) {
      const endpoint = await itemsEndpoint();
      const batch = newBatch(1, { haul: round % 2 ? newHaul() : placeHaul() });
      await endpoint.log(batch);

      const [edited] = await Promise.all([
        endpoint.editHaul(batch.haul!.id, { place: newPlace("Salvos"), date: "2026-12-13" }),
        endpoint.delete(batch.items[0].id),
      ]);

      expect([200, 404]).toContain(edited.httpStatus);
      expect(await endpoint.list()).toMatchObject({ items: [], hauls: [], places: [] });
    }
  });

  test.each<[string, unknown]>([
    ["neither a name nor a place", { date: "2026-12-13" }],
    ["both a name and a place", { name: "Vinnies", place: newPlace(), date: "2026-12-13" }],
    ["a blank name", { name: "  ", date: "2026-12-13" }],
    ["a name over 60 characters", { name: "a".repeat(61), date: "2026-12-13" }],
    ["no date", { name: "Vinnies" }],
    ["a date two days ahead", { name: "Vinnies", date: "2026-12-15" }],
    ["a place with no name", { place: newPlace(""), date: "2026-12-13" }],
    ["nothing in it", null],
  ])("is refused with %s, and changes nothing", async (_, change) => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch);

    const edited = await endpoint.editHaul(batch.haul!.id, change as TestHaulEdit);

    expect(edited).toEqual({ httpStatus: 400, error: expect.any(String) });
    expect(await endpoint.list()).toMatchObject({ hauls: [{ ...batch.haul, itemCount: 1 }], places: [] });
  });

  test.each<[string, (endpoint: Endpoint) => Promise<string>]>([
    ["another account's haul", async (endpoint) => (await endpoint.log(newBatch(), "leo")).haul.id],
    ["a haul removed with its last item", async (endpoint) => {
      const batch = newBatch();
      await endpoint.log(batch);
      await endpoint.delete(batch.items[0].id);
      return batch.haul!.id;
    }],
    ["an ID that isn't a UUID", async () => "a".repeat(2000)],
  ])("says not found for %s", async (_, make) => {
    const endpoint = await itemsEndpoint();
    const id = await make(endpoint);

    const edited = await endpoint.editHaul(id, { place: newPlace(), date: "2026-12-01" });

    expect(edited).toEqual({ httpStatus: 404, error: "Not found" });
    expect(await endpoint.list()).toMatchObject({ hauls: [], places: [] });
    expect((await endpoint.list("leo")).hauls.map(({ date }: any) => date)).not.toContain("2026-12-01");
  });
});

describe("Deleting a haul", () => {
  test("takes it, its items, their photos and its place away, and leaves the rest", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2, { extraPhotos: 2, haul: placeHaul() });
    await endpoint.log(batch);
    const other = newBatch(1, { haul: placeHaul(newPlace("Salvos")) });
    const kept = await endpoint.log(other);

    expect(await endpoint.deleteHaul(batch.haul!.id)).toEqual({ httpStatus: 204 });

    const { items, hauls, places } = await endpoint.list();
    expect(items.map(({ id }: any) => id)).toEqual([other.items[0].id]);
    expect(hauls).toEqual([kept.haul]);
    expect(places).toEqual([kept.place]);
    const [{ mainPhoto }] = other.items;
    expect([...endpoint.photos.keys()].sort()).toEqual([`items/mia/${mainPhoto}`, `items/mia/${mainPhoto}-small`]);
  });

  test("keeps its place while another haul uses it", async () => {
    const endpoint = await itemsEndpoint();
    const place = newPlace();
    const batch = newBatch(1, { haul: placeHaul(place) });
    await endpoint.log(batch);
    await endpoint.log(newBatch(1, { haul: placeHaul(place) }));

    await endpoint.deleteHaul(batch.haul!.id);

    expect((await endpoint.list()).places).toEqual([{ ...place, haulCount: 1 }]);
  });

  /** A haul with more items than one write to the database can delete, in 13 batches. */
  async function bigHaul(endpoint: Endpoint) {
    const first = newBatch(10, { extraPhotos: 5, haul: placeHaul() });
    await endpoint.log(first);
    const more = Array.from({ length: 12 }, () => newBatch(10, { extraPhotos: 5, haul: { id: first.haul!.id } }));
    for (const batch of more) await endpoint.log(batch);
    return { id: first.haul!.id, batches: [first, ...more] };
  }

  test("works for one with more items than can be deleted at once", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 1000 });
    const { id } = await bigHaul(endpoint);

    expect(await endpoint.deleteHaul(id)).toEqual({ httpStatus: 204 });

    expect(await endpoint.list()).toEqual({ httpStatus: 200, items: [], hauls: [], places: [] });
    expect(endpoint.photos.size).toBe(0);
  });

  test("cut off halfway keeps the rest with the right count, and a retry carries on", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 1000 });
    const { id } = await bigHaul(endpoint);
    endpoint.failDeletesAfter(2);

    await expect(endpoint.deleteHaul(id)).rejects.toThrow("S3 is down");

    const first = await endpoint.list();
    const left = first.next ? [...first.items, ...(await endpoint.list("mia", first.next)).items] : first.items;
    const { hauls, places } = first.next ? await endpoint.list("mia", first.next) : first;
    expect(left.length).toBeGreaterThan(0);
    expect(left.length).toBeLessThan(130);
    expect(hauls).toMatchObject([{ id, itemCount: left.length }]);
    expect(places).toMatchObject([{ haulCount: 1 }]);

    endpoint.failDeletesAfter(Infinity);
    expect(await endpoint.deleteHaul(id)).toEqual({ httpStatus: 204 });
    expect(await endpoint.list()).toEqual({ httpStatus: 200, items: [], hauls: [], places: [] });
    expect(endpoint.photos.size).toBe(0);
  });

  test("counts as done when it's already gone, or never was", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch();
    await endpoint.log(batch);
    await endpoint.deleteHaul(batch.haul!.id);

    expect(await endpoint.deleteHaul(batch.haul!.id)).toEqual({ httpStatus: 204 });
    expect(await endpoint.deleteHaul("a".repeat(2000))).toEqual({ httpStatus: 204 });
  });

  test("leaves another account's haul alone, and looks the same as one that isn't there", async () => {
    const endpoint = await itemsEndpoint();
    const batch = newBatch(2);
    const { haul } = await endpoint.log(batch, "leo");

    expect(await endpoint.deleteHaul(haul.id, "mia")).toEqual({ httpStatus: 204 });

    expect(await endpoint.list("leo")).toMatchObject({ items: [{}, {}], hauls: [haul] });
    expect(endpoint.photos.size).toBe(4);
  });

  test("stops an old save of any of its batches, tried again, from bringing anything back", async () => {
    const endpoint = await itemsEndpoint();
    const first = newBatch(2, { haul: placeHaul() });
    const second = newBatch(1, { haul: { id: first.haul!.id } });
    await endpoint.log(first);
    await endpoint.log(second);
    await endpoint.deleteHaul(first.haul!.id);

    await endpoint.log(first);
    await endpoint.log(second);

    expect(await endpoint.list()).toEqual({ httpStatus: 200, items: [], hauls: [], places: [] });
  });

  test("doesn't give back its items' places in the daily cap", async () => {
    const endpoint = await itemsEndpoint({ dailyCap: 2 });
    const batch = newBatch(2);
    await endpoint.log(batch);

    await endpoint.deleteHaul(batch.haul!.id);

    expect((await endpoint.uploads(newBatch(1))).httpStatus).toBe(429);
  });

  test("at the same moment as other changes to it leaves nothing half done", async () => {
    for (let round = 0; round < 10; round++) {
      const endpoint = await itemsEndpoint();
      const batch = newBatch(3, { haul: placeHaul() });
      const { haul } = await endpoint.log(batch);
      const late = newBatch(2, { haul: { id: haul.id } });
      const { uploads } = await endpoint.uploads(late);
      for (const upload of uploads) endpoint.upload(upload);

      const [deleted] = await Promise.all([
        endpoint.deleteHaul(haul.id),
        endpoint.delete(batch.items[0].id),
        endpoint.save(late),
        endpoint.editHaul(haul.id, { place: newPlace("Salvos"), date: "2026-12-01" }),
      ]);

      // The late batch was saved into the haul before it went, or refused after.
      expect(deleted).toEqual({ httpStatus: 204 });
      expect(await endpoint.list()).toEqual({ httpStatus: 200, items: [], hauls: [], places: [] });
    }
  });
});
