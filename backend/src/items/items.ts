import { randomUUID } from "node:crypto";
import { type DynamoDBDocumentClient, GetCommand, QueryCommand } from "@aws-sdk/lib-dynamodb";
import { type Writes, writeTogether } from "../transactions";
import { type Edit, type Haul, type HaulChoice, isId, isNewHaul, type NewItem, type Place } from "./batch";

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
    else if ("place" in chosen)
      haul = { id: chosen.id, place: chosen.place.id, date: chosen.date, itemCount: added.length };
    else haul = { id: chosen.id, name: chosen.name, date: chosen.date, itemCount: added.length };

    // A haul counts on its place once, when it's made. Saving an existing place keeps its
    // details, and one removed meanwhile comes back as it's sent.
    let place: { before?: Place; after: Place } | undefined;
    if (!existing && haul.itemCount > 0 && isNewHaul(chosen) && "place" in chosen) {
      const before = await this.place(account, chosen.place.id);
      place = {
        before,
        after: before ? { ...before, haulCount: before.haulCount + 1 } : { ...chosen.place, haulCount: 1 },
      };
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

  /** One of the account's hauls, if it has it. */
  private async haul(account: string, id: string): Promise<Haul | undefined> {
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
   * The write that leaves a haul as `after`, as long as it's still as `before` was read.
   * A haul with no items left is removed, and one that wasn't there is made.
   */
  private countWrite(account: string, after: Haul, before: Haul | undefined): Writes[number] {
    return this.counted(account, `haul#${after.id}`, "itemCount", after, before?.itemCount);
  }

  /** The same for a place and how many hauls it has. Only its count ever changes. */
  private placeWrite(account: string, after: Place, before: Place | undefined): Writes[number] {
    return this.counted(account, `place#${after.id}`, "haulCount", after, before?.haulCount);
  }

  /**
   * The write that leaves a counted row as `after`, as long as its count is still `before`.
   * A row that counts nothing is removed, and one that wasn't there is made.
   */
  private counted<Count extends string>(
    account: string,
    sk: string,
    count: Count,
    after: { [key in Count]: number },
    before: number | undefined,
  ): Writes[number] {
    const Key = { account, sk };
    const notThere = { ConditionExpression: "attribute_not_exists(sk)" };
    const unchanged = {
      ConditionExpression: "#count = :before",
      ExpressionAttributeNames: { "#count": count },
      ExpressionAttributeValues: { ":before": before },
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

  /**
   * Deletes one of the account's items, and says what it was. Says nothing if it had no
   * such item. Its batch's record notes it, so saving the batch again can't bring it back.
   */
  async delete(account: string, id: string): Promise<Item | undefined> {
    for (let tries = 1; ; tries++) {
      const read = await this.withBatch(account, id);
      if (!read) return undefined;
      const { item, batch } = read;
      // Its haul counts one less, and goes with its last item. A place goes with its last haul.
      const haul = await this.haul(account, item.haul);
      const counts: Writes = [];
      if (haul) {
        const after = { ...haul, itemCount: haul.itemCount - 1 };
        counts.push(this.countWrite(account, after, haul));
        const place =
          after.itemCount <= 0 && haul.place !== undefined && (await this.place(account, haul.place));
        if (place) counts.push(this.placeWrite(account, { ...place, haulCount: place.haulCount - 1 }, place));
      }
      const deleted = await this.rewrite(
        account,
        item,
        batch,
        {
          item: undefined,
          batch: batch && {
            ...batch,
            items: batch.items.filter((kept) => kept.id !== item.id),
            deleted: [...(batch.deleted ?? []), item.id],
          },
        },
        counts,
      );
      if (deleted) return item;
      // The item or its batch changed in the meantime, so look again.
      if (tries === 10) throw new Error("The item kept changing while it was deleted");
    }
  }

  /**
   * Edits an item, as long as it's still as `before` was when the edit was checked.
   * Says "changed" if it isn't, and nothing if the account no longer has it.
   */
  async edit(account: string, before: Item, edit: Edit): Promise<Item | "changed" | undefined> {
    const read = await this.withBatch(account, before.id);
    if (!read) return undefined;
    const { item, batch } = read;
    if (item.extraPhotos.join() !== before.extraPhotos.join()) return "changed";

    const edited: Item = { ...item, ...edit };
    const saved = await this.rewrite(account, item, batch, {
      item: edited,
      // The record knows each item's photos, so saving the batch again deletes the right ones.
      batch: batch && {
        ...batch,
        items: batch.items.map((kept) =>
          kept.id === item.id ? { ...kept, extraPhotos: edit.extraPhotos } : kept,
        ),
      },
    });
    return saved ? edited : "changed";
  }

  /**
   * An item, and its batch's record if it has one. The record is read first, and every
   * write to an item changes it, so a write that needs the record unchanged can't miss
   * a change to the item either.
   */
  private async withBatch(account: string, id: string) {
    const first = await this.get(account, id, { consistent: true });
    if (!first) return undefined;
    const batch = await this.batch(account, first.batch);
    const item = await this.get(account, id, { consistent: true });
    return item && { item, batch };
  }

  /**
   * Replaces an item and its batch's record together, as `after` has them, unless the item
   * has gone or the record has changed since `before`. No item after means it's deleted.
   * Any `more` writes are made with them, all or none. Says whether it did.
   */
  private async rewrite(
    account: string,
    item: Item,
    before: SavedBatch | undefined,
    after: { item: Item | undefined; batch: SavedBatch | undefined },
    more: Writes = [],
  ): Promise<boolean> {
    const key = { account, sk: `item#${item.id}` };
    const stillThere = {
      ConditionExpression: "#batch = :batch",
      ExpressionAttributeNames: { "#batch": "batch" },
      ExpressionAttributeValues: { ":batch": item.batch },
    };
    const writes: Writes = [
      after.item
        ? { Put: { TableName: this.table, Item: { ...key, ...after.item }, ...stillThere } }
        : { Delete: { TableName: this.table, Key: key, ...stillThere } },
    ];
    if (before && after.batch) {
      writes.push({
        Put: {
          TableName: this.table,
          Item: { account, sk: `batch#${item.batch}`, ...after.batch, version: randomUUID() },
          ConditionExpression: "#version = :version",
          ExpressionAttributeNames: { "#version": "version" },
          ExpressionAttributeValues: { ":version": before.version },
        },
      });
    }
    const refused = await writeTogether(this.db, [...writes, ...more]);
    return !refused.some(Boolean);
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
  private async rowsStartingWith(account: string, prefix: string): Promise<Record<string, unknown>[]> {
    const rows: Record<string, unknown>[] = [];
    let start: Record<string, unknown> | undefined;
    do {
      const { Items, LastEvaluatedKey } = await this.db.send(
        new QueryCommand({
          TableName: this.table,
          KeyConditionExpression: "account = :account AND begins_with(sk, :prefix)",
          ExpressionAttributeValues: { ":account": account, ":prefix": prefix },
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

function toPlace({ account, sk, ...place }: Record<string, unknown>): Place {
  return place as unknown as Place;
}

/** The count a batch comes out of: the day it was first saved, such as "day#2026-12-13". */
function dayKey(before: SavedBatch | undefined): string {
  return `day#${(before?.loggedAt ?? new Date().toISOString()).slice(0, 10)}`;
}
