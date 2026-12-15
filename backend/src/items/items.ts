import { randomUUID } from "node:crypto";
import { type DynamoDBDocumentClient, GetCommand, QueryCommand } from "@aws-sdk/lib-dynamodb";
import { type Writes, writeTogether } from "../transactions";
import {
  type Edit,
  type Haul,
  type HaulChoice,
  type HaulDetails,
  isId,
  isNewHaul,
  type NewItem,
  type NewPlace,
  type Place,
} from "./batch";

const PAGE_SIZE = 100;

/** A saved item. */
export interface Item extends NewItem {
  batch: string;
  haul: string;
  /** When its batch was first saved, in UTC. */
  loggedAt: string;
  /** Where it was in its batch, from 0. */
  position: number;
}

/** What's kept about a saved batch, so saving it again only adds what it hasn't saved. */
export interface SavedBatch {
  items: Pick<NewItem, "id" | "mainPhoto" | "extraPhotos">[];
  loggedAt: string;
  /** The haul it went into. Saving it again keeps that one. */
  haul: string;
  /** Items deleted since, which saving the batch again mustn't bring back. */
  deleted?: string[];
  /** Changes at every write, so two writes to one batch can't both replace the same one. */
  version: string;
}

/**
 * The items of a batch that an earlier try didn't save. Saving it again leaves the others
 * as they are now, edited or moved, and those deleted since stay deleted.
 */
export function unsaved<T extends Pick<NewItem, "id">>(items: T[], before: SavedBatch | undefined): T[] {
  const done = new Set([...(before?.items ?? []).map(({ id }) => id), ...(before?.deleted ?? [])]);
  const lower = new Set([...done].map((id) => id.toLowerCase()));
  return items.filter(({ id }) => !lower.has(id.toLowerCase()));
}

/** The most writes DynamoDB can make together. */
const MAX_WRITES = 100;

/**
 * A haul's items in groups small enough to delete together: each item, the records of the
 * batches they're from, the haul and its place are a write each.
 */
export function deletableTogether(items: Item[]): Item[][] {
  const groups: Item[][] = [];
  let writes = Infinity;
  // A batch's items together, so there are fewer records to write.
  for (const [, batch] of Map.groupBy(items, (item) => item.batch)) {
    // At most 10 items, so a batch always fits in one group.
    const more = batch.length + 1;
    if (writes + more > MAX_WRITES) {
      groups.push([]);
      writes = 2;
    }
    groups.at(-1)!.push(...batch);
    writes += more;
  }
  return groups;
}

/** Why a save didn't happen. */
export type Refusal =
  /** The batch was saved again in the meantime. */
  | "changed"
  /** An item's ID belongs to another batch. */
  | "taken"
  /** It would go over the daily cap. */
  | "cap"
  /** The haul it was sent with isn't there: removed, or never made. */
  | "removed";

/**
 * Every account's items, kept in one DynamoDB table. Each account's rows share its
 * partition, and their sort keys say what they are: "item#…", "batch#…", "haul#…",
 * "place#…", or "day#…" for how many items it has logged that UTC day.
 */
export class Items {
  constructor(
    private readonly db: DynamoDBDocumentClient,
    private readonly table: string,
  ) {}

  /** The batch as it was last saved, if it has been. */
  async batch(account: string, id: string): Promise<SavedBatch | undefined> {
    const { Item } = await this.db.send(
      new GetCommand({ TableName: this.table, Key: { account, sk: `batch#${id}` }, ConsistentRead: true }),
    );
    return Item as SavedBatch | undefined;
  }

  /** Whether adding `added` items to the batch `before` stays within the daily cap. */
  async fits(account: string, added: number, before: SavedBatch | undefined, cap: number) {
    if (added === 0) return true;
    const { Item } = await this.db.send(
      new GetCommand({ TableName: this.table, Key: { account, sk: dayKey(before) } }),
    );
    return (Item?.used ?? 0) + added <= cap;
  }

  /**
   * Saves all of a batch's new items or none. If an earlier try saved some (`before`), those
   * are left as they are, and so is the haul it saved them in. Gives all the batch's items.
   */
  async save(
    account: string,
    batch: string,
    items: NewItem[],
    chosen: HaulChoice,
    before: SavedBatch | undefined,
    cap: number,
  ): Promise<{ saved: Item[]; haul?: Haul; place?: Place } | { refused: Refusal }> {
    const added = unsaved(items, before);
    // Only what it adds counts, so trying again doesn't count twice.
    if (added.length > cap) return { refused: "cap" };

    // If the haul it was first saved in is gone, so are all the items saved in it, and the
    // new ones go in the one it's sent with.
    const earlierHaul = before && (await this.haul(account, before.haul));
    const existing = earlierHaul ?? (await this.haul(account, chosen.id));
    let haul: Haul;
    if (existing) haul = { ...existing, itemCount: existing.itemCount + added.length };
    else if (!isNewHaul(chosen)) return { refused: "removed" };
    else haul = toSave(chosen.id, chosen, added.length);

    // Saving a batch counts its haul on the place once, when the haul is made.
    let place: { before?: Place; after: Place } | undefined;
    if (!existing && haul.itemCount > 0 && isNewHaul(chosen) && "place" in chosen) {
      const before = await this.place(account, chosen.place.id);
      place = { before, after: withHaul(chosen.place, before) };
    }

    const loggedAt = before?.loggedAt ?? new Date().toISOString();
    // After every item the batch has had, so no two share a position.
    const first = (before?.items.length ?? 0) + (before?.deleted?.length ?? 0);
    const saved: Item[] = added.map((item, index) => ({
      ...item,
      batch,
      haul: haul.id,
      loggedAt,
      position: first + index,
    }));
    const record: SavedBatch = {
      items: [...(before?.items ?? []), ...added].map(({ id, mainPhoto, extraPhotos }) => ({
        id,
        mainPhoto,
        extraPhotos,
      })),
      loggedAt,
      haul: haul.id,
      ...(before?.deleted && { deleted: before.deleted }),
      version: randomUUID(),
    };
    // The batch is written first and the day's count second, so refusals can say which.
    const writes: Writes = [
      {
        Put: {
          TableName: this.table,
          Item: { account, sk: `batch#${batch}`, ...record },
          ...(before
            ? {
                ConditionExpression: "#version = :version",
                ExpressionAttributeNames: { "#version": "version" },
                ExpressionAttributeValues: { ":version": before.version },
              }
            : { ConditionExpression: "attribute_not_exists(sk)" }),
        },
      },
      {
        Update: {
          TableName: this.table,
          Key: { account, sk: dayKey(before) },
          UpdateExpression: "ADD used :added",
          ConditionExpression: "attribute_not_exists(used) OR used <= :room",
          ExpressionAttributeValues: { ":added": added.length, ":room": cap - added.length },
        },
      },
      this.countWrite(account, haul, existing),
      ...(place ? [this.placeWrite(account, place.after, place.before)] : []),
      ...saved.map((item) => ({
        Put: {
          TableName: this.table,
          Item: { account, sk: `item#${item.id}`, ...item },
          ConditionExpression: "attribute_not_exists(sk)",
        },
      })),
    ];
    const refused = await writeTogether(this.db, writes);
    const [batchChanged, overCap, haulChanged, ...rest] = refused;
    const placeChanged = place && rest.shift();
    const itemsTaken = rest;
    if (batchChanged || haulChanged || placeChanged) return { refused: "changed" };
    if (itemsTaken.some(Boolean)) return { refused: "taken" };
    if (overCap) return { refused: "cap" };

    const earlier = await Promise.all(
      (before?.items ?? []).map(({ id }) => this.get(account, id, { consistent: true })),
    );
    const all = [...earlier.filter((item) => item !== undefined), ...saved];
    if (haul.itemCount <= 0) return { saved: all };
    const haulPlace =
      place?.after ?? (haul.place === undefined ? undefined : await this.place(account, haul.place));
    return { saved: all, haul, ...(haulPlace && { place: haulPlace }) };
  }

  /**
   * Gives a haul new details, and says what it and the places it left and went to are now.
   * A place with no hauls left has been removed. Says nothing if the account has no such haul.
   */
  async editHaul(
    account: string,
    id: string,
    edit: HaulDetails,
  ): Promise<{ haul: Haul; places: Place[] } | undefined> {
    for (let tries = 1; ; tries++) {
      const before = await this.haul(account, id);
      if (!before) return undefined;
      const picked = "place" in edit ? edit.place : undefined;
      const [from, to] = await Promise.all([
        before.place === undefined ? undefined : this.place(account, before.place),
        picked && this.place(account, picked.id),
      ]);
      const haul = toSave(id, edit, before.itemCount);

      let places = from ? [from] : [];
      const counts: Writes = [];
      if (haul.place !== before.place) {
        const left = from && { ...from, haulCount: from.haulCount - 1 };
        const joined = picked && withHaul(picked, to);
        if (left) counts.push(this.placeWrite(account, left, from));
        if (joined) counts.push(this.placeWrite(account, joined, to));
        places = [left, joined].filter((place) => place !== undefined);
      }
      const refused = await writeTogether(this.db, [this.detailsWrite(account, haul, before), ...counts]);
      if (!refused.some(Boolean)) {
        // A batch may have been saved into it since it was read, or its last item deleted.
        const now = await this.haul(account, id);
        return now && { haul: { ...haul, itemCount: now.itemCount }, places };
      }
      // The haul or a place's count changed in the meantime, so look again.
      if (tries === 10) throw new Error("The haul kept changing while it was edited");
    }
  }

  /**
   * The write that gives a haul new details, as long as it's still where it was `before`,
   * so the right place's count goes down. Its own count is left alone.
   */
  private detailsWrite(account: string, after: Haul, before: Haul): Writes[number] {
    const { name, place } = after;
    const at = atSamePlace(before);
    return {
      Update: {
        TableName: this.table,
        Key: { account, sk: `haul#${after.id}` },
        UpdateExpression:
          place === undefined
            ? "SET #date = :date, #name = :name REMOVE #place"
            : "SET #date = :date, #place = :place REMOVE #name",
        ConditionExpression: `attribute_exists(sk) AND ${at.condition}`,
        ExpressionAttributeNames: { "#date": "date", "#name": "name", ...at.names },
        ExpressionAttributeValues: {
          ":date": after.date,
          ...(place === undefined ? { ":name": name } : { ":place": place }),
          ...at.values,
        },
      },
    };
  }

  /** One of the account's hauls, if it has it. Any other ID looks the same as one it never had. */
  private async haul(account: string, id: string): Promise<Haul | undefined> {
    if (!isId(id)) return undefined;
    const { Item } = await this.db.send(
      new GetCommand({ TableName: this.table, Key: { account, sk: `haul#${id}` }, ConsistentRead: true }),
    );
    return Item && toHaul(Item);
  }

  /** One of the account's places, if it has it. */
  private async place(account: string, id: string): Promise<Place | undefined> {
    const { Item } = await this.db.send(
      new GetCommand({ TableName: this.table, Key: { account, sk: `place#${id}` }, ConsistentRead: true }),
    );
    return Item && toPlace(Item);
  }

  /**
   * The write that leaves a haul as `after`, as long as its count and place are still as
   * `before` was read. A haul with no items left is removed, and one that wasn't there is made.
   */
  private countWrite(account: string, after: Haul, before: Haul | undefined): Writes[number] {
    const at = before && atSamePlace(before);
    return this.counted(account, `haul#${after.id}`, "itemCount", after, before?.itemCount, at);
  }

  /** The same for a place and how many hauls it has. Only its count ever changes. */
  private placeWrite(account: string, after: Place, before: Place | undefined): Writes[number] {
    return this.counted(account, `place#${after.id}`, "haulCount", after, before?.haulCount);
  }

  /**
   * The write that leaves a counted row as `after`, as long as its count is still `before`,
   * and any other condition `and` gives holds. A row that counts nothing is removed, and one
   * that wasn't there is made.
   */
  private counted<Count extends string>(
    account: string,
    sk: string,
    count: Count,
    after: { [key in Count]: number },
    before: number | undefined,
    and?: ReturnType<typeof atSamePlace>,
  ): Writes[number] {
    const Key = { account, sk };
    const notThere = { ConditionExpression: "attribute_not_exists(sk)" };
    const unchanged = {
      ConditionExpression: ["#count = :before", ...(and ? [and.condition] : [])].join(" AND "),
      ExpressionAttributeNames: { "#count": count, ...and?.names },
      ExpressionAttributeValues: { ":before": before, ...and?.values },
    };
    if (before === undefined) {
      return after[count] > 0
        ? { Put: { TableName: this.table, Item: { ...Key, ...after }, ...notThere } }
        : { ConditionCheck: { TableName: this.table, Key, ...notThere } };
    }
    if (after[count] <= 0) return { Delete: { TableName: this.table, Key, ...unchanged } };
    return {
      Update: {
        TableName: this.table,
        Key,
        UpdateExpression: "SET #count = :after",
        ...unchanged,
        ExpressionAttributeValues: { ...unchanged.ExpressionAttributeValues, ":after": after[count] },
      },
    };
  }

  /**
   * One of the account's items, if it has it. Anyone else's item, or a deleted one, or an
   * ID that isn't one, looks the same as one that never was.
   */
  async get(account: string, id: string, { consistent = false } = {}): Promise<Item | undefined> {
    if (!isId(id)) return undefined;
    const { Item } = await this.db.send(
      new GetCommand({
        TableName: this.table,
        Key: { account, sk: `item#${id}` },
        ConsistentRead: consistent,
      }),
    );
    return Item && toItem(Item);
  }

  /** The items in one of the account's hauls. Says nothing if it has no such haul. */
  async inHaul(account: string, id: string): Promise<Item[] | undefined> {
    if (!(await this.haul(account, id))) return undefined;
    const items = (await this.rowsStartingWith(account, "item#", { consistent: true })).map(toItem);
    return items.filter(({ haul }) => haul === id);
  }

  /**
   * Deletes items that are in one haul, all or none, and says what they were, leaving out
   * any already gone. There can be as many as `deletableTogether` puts in a group. Their
   * batches' records note them, so saving a batch again can't bring them back.
   */
  async delete(account: string, group: Item[]): Promise<Item[]> {
    for (let tries = 1; ; tries++) {
      const { items, batches } = await this.withBatches(account, group);
      if (items.length === 0) return [];
      const writes: Writes = items.map((item) => ({
        Delete: { TableName: this.table, Key: { account, sk: `item#${item.id}` }, ...stillThere(item) },
      }));
      const gone = new Set(items.map(({ id }) => id));
      for (const [id, batch] of batches) {
        const after = {
          ...batch,
          items: batch.items.filter((kept) => !gone.has(kept.id)),
          deleted: [...(batch.deleted ?? []), ...items.filter((item) => item.batch === id).map((item) => item.id)],
        };
        writes.push(this.recordWrite(account, id, after, batch));
      }
      // Their haul counts that many less, and goes with its last item. A place goes with its last haul.
      const haul = await this.haul(account, items[0].haul);
      if (haul) {
        const after = { ...haul, itemCount: haul.itemCount - items.length };
        writes.push(this.countWrite(account, after, haul));
        const place =
          after.itemCount <= 0 && haul.place !== undefined && (await this.place(account, haul.place));
        if (place) writes.push(this.placeWrite(account, { ...place, haulCount: place.haulCount - 1 }, place));
      }
      const refused = await writeTogether(this.db, writes);
      if (!refused.some(Boolean)) return items;
      // Something changed in the meantime, so look again.
      if (tries === 10) throw new Error("The items kept changing while they were deleted");
    }
  }

  /**
   * Edits an item, as long as it's still as `before` was when the edit was checked.
   * Says "changed" if it isn't, and nothing if the account no longer has it.
   */
  async edit(account: string, before: Item, edit: Edit): Promise<Item | "changed" | undefined> {
    const { items, batches } = await this.withBatches(account, [before]);
    const [item] = items;
    if (!item) return undefined;
    if (item.extraPhotos.join() !== before.extraPhotos.join()) return "changed";

    const edited: Item = { ...item, ...edit };
    const writes: Writes = [
      {
        Put: {
          TableName: this.table,
          Item: { account, sk: `item#${item.id}`, ...edited },
          ...stillThere(item),
        },
      },
    ];
    const batch = batches.get(item.batch);
    if (batch) {
      // The record knows each item's photos, so saving the batch again deletes the right ones.
      const after = {
        ...batch,
        items: batch.items.map((kept) =>
          kept.id === item.id ? { ...kept, extraPhotos: edit.extraPhotos } : kept,
        ),
      };
      writes.push(this.recordWrite(account, item.batch, after, batch));
    }
    const refused = await writeTogether(this.db, writes);
    return refused.some(Boolean) ? "changed" : edited;
  }

  /**
   * These items as they are now, leaving out any that are gone, and the records of their
   * batches by ID. The records are read first, and every write to an item changes its
   * batch's, so a write that needs the records unchanged can't miss a change to the items
   * either.
   */
  private async withBatches(account: string, items: Item[]) {
    const batches = new Map<string, SavedBatch>();
    await Promise.all(
      [...new Set(items.map(({ batch }) => batch))].map(async (id) => {
        const batch = await this.batch(account, id);
        if (batch) batches.set(id, batch);
      }),
    );
    const now = await Promise.all(items.map(({ id }) => this.get(account, id, { consistent: true })));
    return { items: now.filter((item) => item !== undefined), batches };
  }

  /** The write that leaves a batch's record as `after`, as long as it's still as `before` was read. */
  private recordWrite(account: string, id: string, after: SavedBatch, before: SavedBatch): Writes[number] {
    return {
      Put: {
        TableName: this.table,
        Item: { account, sk: `batch#${id}`, ...after, version: randomUUID() },
        ConditionExpression: "#version = :version",
        ExpressionAttributeNames: { "#version": "version" },
        ExpressionAttributeValues: { ":version": before.version },
      },
    };
  }

  /**
   * One page of an account's items, in no particular order, and a marker for the next
   * page if there may be more. Says nothing if `after` isn't a marker it gave.
   */
  async page(
    account: string,
    after?: string,
  ): Promise<{ items: Item[]; next?: string; hauls?: Haul[]; places?: Place[] } | undefined> {
    const start = after === undefined ? undefined : Buffer.from(after, "base64url").toString();
    if (start !== undefined && !/^item#[0-9a-f-]{36}$/i.test(start)) return undefined;

    const { Items, LastEvaluatedKey } = await this.db.send(
      new QueryCommand({
        TableName: this.table,
        KeyConditionExpression: "account = :account AND begins_with(sk, :item)",
        ExpressionAttributeValues: { ":account": account, ":item": "item#" },
        ExclusiveStartKey: start === undefined ? undefined : { account, sk: start },
        Limit: PAGE_SIZE,
      }),
    );
    const next = LastEvaluatedKey && Buffer.from(LastEvaluatedKey.sk).toString("base64url");
    const items = (Items ?? []).map(toItem);
    if (next) return { items, next };
    // Every haul and place comes with the last page.
    const [hauls, places] = await Promise.all([
      this.rowsStartingWith(account, "haul#"),
      this.rowsStartingWith(account, "place#"),
    ]);
    return { items, hauls: hauls.map(toHaul), places: places.map(toPlace) };
  }

  /** All of the account's rows whose sort keys start with `prefix`, such as "haul#". */
  private async rowsStartingWith(
    account: string,
    prefix: string,
    { consistent = false } = {},
  ): Promise<Record<string, unknown>[]> {
    const rows: Record<string, unknown>[] = [];
    let start: Record<string, unknown> | undefined;
    do {
      const { Items, LastEvaluatedKey } = await this.db.send(
        new QueryCommand({
          TableName: this.table,
          KeyConditionExpression: "account = :account AND begins_with(sk, :prefix)",
          ExpressionAttributeValues: { ":account": account, ":prefix": prefix },
          ConsistentRead: consistent,
          ExclusiveStartKey: start,
        }),
      );
      rows.push(...(Items ?? []));
      start = LastEvaluatedKey;
    } while (start);
    return rows;
  }
}

/** An item's row, without the table's keys. */
function toItem({ account, sk, ...item }: Record<string, unknown>): Item {
  return item as unknown as Item;
}

function toHaul({ id, name, place, date, itemCount }: Record<string, unknown>): Haul {
  return { id, ...(place === undefined ? { name } : { place }), date, itemCount } as Haul;
}

/** A haul with these details, with its place's ID rather than the place itself. */
function toSave(id: string, details: HaulDetails, itemCount: number): Haul {
  const { date } = details;
  return "place" in details
    ? { id, place: details.place.id, date, itemCount }
    : { id, name: details.name, date, itemCount };
}

function toPlace({ account, sk, ...place }: Record<string, unknown>): Place {
  return place as unknown as Place;
}

/**
 * A place with one more haul. One the account already has keeps its details, and one
 * removed meanwhile comes back as it's sent.
 */
function withHaul(sent: NewPlace, before: Place | undefined): Place {
  return before ? { ...before, haulCount: before.haulCount + 1 } : { ...sent, haulCount: 1 };
}

/** The condition that an item hasn't been deleted. */
function stillThere(item: Item) {
  return {
    ConditionExpression: "#batch = :batch",
    ExpressionAttributeNames: { "#batch": "batch" },
    ExpressionAttributeValues: { ":batch": item.batch },
  };
}

/** The condition that a haul is still at the place it was, or still has none. */
function atSamePlace({ place }: Haul) {
  const names = { "#place": "place" };
  return place === undefined
    ? { condition: "attribute_not_exists(#place)", names, values: {} }
    : { condition: "#place = :placeBefore", names, values: { ":placeBefore": place } };
}

/** The count a batch comes out of: the day it was first saved, such as "day#2026-12-13". */
function dayKey(before: SavedBatch | undefined): string {
  return `day#${(before?.loggedAt ?? new Date().toISOString()).slice(0, 10)}`;
}
