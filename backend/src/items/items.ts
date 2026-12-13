import { randomUUID } from "node:crypto";
import { type DynamoDBDocumentClient, GetCommand, QueryCommand } from "@aws-sdk/lib-dynamodb";
import { type Writes, writeTogether } from "../transactions";
import { type Edit, isId, type NewItem } from "./batch";

const PAGE_SIZE = 100;

/** A saved item. */
export interface Item extends NewItem {
  batch: string;
  /** When its batch was first saved, in UTC. */
  loggedAt: string;
  /** Where it was in its batch, from 0. */
  position: number;
}

/** What's kept about a saved batch, so saving it again can replace it. */
export interface SavedBatch {
  items: Pick<NewItem, "id" | "mainPhoto" | "extraPhotos">[];
  loggedAt: string;
  /** Items deleted since, which saving the batch again mustn't bring back. */
  deleted?: string[];
  /** Changes at every write, so two writes to one batch can't both replace the same one. */
  version: string;
}

/** The items of a batch, leaving out any deleted since it was saved. */
export function notDeleted<T extends Pick<NewItem, "id">>(items: T[], before: SavedBatch | undefined): T[] {
  const deleted = new Set(before?.deleted?.map((id) => id.toLowerCase()));
  return items.filter(({ id }) => !deleted.has(id.toLowerCase()));
}

/** Why a save didn't happen. */
export type Refusal =
  /** The batch was saved again in the meantime. */
  | "changed"
  /** An item's ID belongs to another batch. */
  | "taken"
  /** It would go over the daily cap. */
  | "cap";

/**
 * Every account's items, kept in one DynamoDB table. Each account's rows share its
 * partition, and their sort keys say what they are: "item#…", "batch#…", or "day#…"
 * for how many items it has logged that UTC day.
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

  /** Whether saving `count` items in place of `before` stays within the daily cap. */
  async fits(account: string, count: number, before: SavedBatch | undefined, cap: number) {
    const added = addedBy(count, before);
    if (added <= 0) return true;
    const { Item } = await this.db.send(
      new GetCommand({ TableName: this.table, Key: { account, sk: dayKey(before) } }),
    );
    return (Item?.used ?? 0) + added <= cap;
  }

  /** Saves all of a batch's items or none, replacing `before`, the batch as it was. */
  async save(
    account: string,
    batch: string,
    items: NewItem[],
    before: SavedBatch | undefined,
    cap: number,
  ): Promise<{ saved: Item[] } | { refused: Refusal }> {
    // Items deleted since an earlier try stay deleted.
    items = notDeleted(items, before);
    const loggedAt = before?.loggedAt ?? new Date().toISOString();
    const saved = items.map((item, position) => ({ ...item, batch, loggedAt, position }));
    const record: SavedBatch = {
      items: items.map(({ id, mainPhoto, extraPhotos }) => ({ id, mainPhoto, extraPhotos })),
      loggedAt,
      ...(before?.deleted && { deleted: before.deleted }),
      version: randomUUID(),
    };
    const kept = new Set(items.map(({ id }) => id));
    const removed = (before?.items ?? []).filter(({ id }) => !kept.has(id));

    // Only what it adds counts, so trying again doesn't count twice.
    const added = addedBy(items.length, before);
    if (added > cap) return { refused: "cap" };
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
          // Taking items away always fits.
          ...(added > 0
            ? {
                ConditionExpression: "attribute_not_exists(used) OR used <= :room",
                ExpressionAttributeValues: { ":added": added, ":room": cap - added },
              }
            : { ExpressionAttributeValues: { ":added": added } }),
        },
      },
      ...saved.map((item) => ({
        Put: {
          TableName: this.table,
          Item: { account, sk: `item#${item.id}`, ...item },
          ConditionExpression: "attribute_not_exists(sk) OR #batch = :batch",
          ExpressionAttributeNames: { "#batch": "batch" },
          ExpressionAttributeValues: { ":batch": batch },
        },
      })),
      ...removed.map(({ id }) => ({
        Delete: { TableName: this.table, Key: { account, sk: `item#${id}` } },
      })),
    ];
    const refused = await writeTogether(this.db, writes);
    const [batchChanged, overCap, ...itemsTaken] = refused;
    if (batchChanged) return { refused: "changed" };
    if (itemsTaken.some(Boolean)) return { refused: "taken" };
    if (overCap) return { refused: "cap" };
    return { saved };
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
      const deleted = await this.rewrite(account, item, batch, {
        item: undefined,
        batch: batch && {
          ...batch,
          items: batch.items.filter((kept) => kept.id !== item.id),
          deleted: [...(batch.deleted ?? []), item.id],
        },
      });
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
   * Says whether it did.
   */
  private async rewrite(
    account: string,
    item: Item,
    before: SavedBatch | undefined,
    after: { item: Item | undefined; batch: SavedBatch | undefined },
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
    const refused = await writeTogether(this.db, writes);
    return !refused.some(Boolean);
  }

  /**
   * One page of an account's items, in no particular order, and a marker for the next
   * page if there may be more. Says nothing if `after` isn't a marker it gave.
   */
  async page(account: string, after?: string): Promise<{ items: Item[]; next?: string } | undefined> {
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
    return {
      items: (Items ?? []).map(toItem),
      next: LastEvaluatedKey && Buffer.from(LastEvaluatedKey.sk).toString("base64url"),
    };
  }
}

/** An item's row, without the table's keys. */
function toItem({ account, sk, ...item }: Record<string, unknown>): Item {
  return item as unknown as Item;
}

/** How many more items saving `count` in place of `before` makes. */
function addedBy(count: number, before: SavedBatch | undefined): number {
  return count - (before?.items.length ?? 0);
}

/** The count a batch comes out of: the day it was first saved, such as "day#2026-12-13". */
function dayKey(before: SavedBatch | undefined): string {
  return `day#${(before?.loggedAt ?? new Date().toISOString()).slice(0, 10)}`;
}
