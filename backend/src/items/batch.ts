import { json, type SignedInEvent } from "../http";

export interface Settings {
  /** The most items one account can log in a UTC day. */
  dailyCap: number;
}

/** A request about one batch, which the app names in the path. */
export type BatchEvent = SignedInEvent & { pathParameters: { batch: string }; body?: string };

/** The reply when a batch would take an account over its daily cap. */
export function capReached(settings: Settings) {
  return json(429, { error: "Daily cap reached", cap: settings.dailyCap });
}

/** One item in a batch, as the app sends it. The app makes all the IDs. */
export interface NewItem {
  id: string;
  mainPhoto: string;
  extraPhotos: string[];
  notes: string;
}

/** The app checks these too. */
const LIMITS = { items: 10, extraPhotos: 5, notes: 1000, haulName: 60 };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The items of a batch, from a request, or what's wrong with it. */
export function readBatch(batch: string, body: string | undefined): NewItem[] | { problem: string } {
  if (!UUID.test(batch)) return { problem: "The batch ID isn't a UUID" };
  let items: unknown;
  try {
    items = JSON.parse(body ?? "").items;
  } catch {
    return { problem: "The body isn't JSON" };
  }
  if (!Array.isArray(items) || items.length === 0) return { problem: "There are no items" };
  if (items.length > LIMITS.items) return { problem: `There are more than ${LIMITS.items} items` };
  if (!items.every(isItem)) {
    return { problem: "Each item needs an ID, a main photo, a list of extra photos and notes" };
  }

  for (const item of items) {
    const problem = tooBig(item);
    if (problem) return { problem: `An item has ${problem}` };
  }
  const ids = items.map(({ id }) => id.toLowerCase());
  const photos = items.flatMap(({ mainPhoto, extraPhotos }) => [mainPhoto, ...extraPhotos]);
  if (hasRepeats(ids)) return { problem: "Two items have the same ID" };
  if (hasRepeats(photos.map((photo) => photo.toLowerCase()))) {
    return { problem: "A photo is used twice" };
  }
  return items.map(({ id, mainPhoto, extraPhotos, notes }) => ({ id, mainPhoto, extraPhotos, notes }));
}

/** A haul as it's saved: a name and the day it was, with how many items it has. */
export interface Haul {
  id: string;
  name: string;
  /** A plain calendar day as the phone saw it, such as "2026-12-14". */
  date: string;
  itemCount: number;
}

/** A haul the app made, sent with the first batch that goes into it. */
export type NewHaul = Omit<Haul, "itemCount">;

/** The haul a batch goes into, as the app sends it: one already saved, or a new one. */
export type HaulChoice = { id: string } | NewHaul;

export function isNewHaul(haul: HaulChoice): haul is NewHaul {
  return "name" in haul;
}

/**
 * The haul a batch is sent with, or what's wrong with it. A new one's name is trimmed,
 * and its date can't be later than tomorrow in UTC, which is today somewhere.
 */
export function readHaul(body: string | undefined, now = new Date()): HaulChoice | { problem: string } {
  let haul: any;
  try {
    haul = JSON.parse(body ?? "").haul;
  } catch {
    return { problem: "The body isn't JSON" };
  }
  if (typeof haul !== "object" || haul === null || !isId(haul.id)) {
    return { problem: "A batch needs a haul with an ID" };
  }
  if (haul.name === undefined && haul.date === undefined) return { id: haul.id };

  if (typeof haul.name !== "string") return { problem: "A new haul needs a name" };
  const name = haul.name.trim();
  if (name === "") return { problem: "A haul's name can't be blank" };
  if (characters(name) > LIMITS.haulName) {
    return { problem: `A haul's name can't be over ${LIMITS.haulName} characters` };
  }
  if (/[\n\r\u2028\u2029]/.test(name)) return { problem: "A haul's name must be one line" };
  if (!isDay(haul.date)) return { problem: "A new haul needs a date, such as 2026-12-14" };
  const tomorrow = new Date(now.getTime() + 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
  if (haul.date > tomorrow) return { problem: "A haul's date can't be in the future" };
  return { id: haul.id, name, date: haul.date };
}

/** Whether it's a real calendar day written as "2026-12-14". */
function isDay(date: unknown): date is string {
  if (typeof date !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return false;
  const day = new Date(`${date}T00:00:00Z`);
  return !Number.isNaN(day.getTime()) && day.toISOString().slice(0, 10) === date;
}

/** What an edit can change: an item's extra photos and notes, as they should be now. */
export type Edit = Pick<NewItem, "extraPhotos" | "notes">;

/**
 * An edit of `item`, from a request, or what's wrong with it. It has the same limits as
 * an item in a batch, and can't use the item's main photo as an extra one.
 */
export function readEdit(body: string | undefined, item: Pick<NewItem, "mainPhoto">): Edit | { problem: string } {
  let edit: any;
  try {
    edit = JSON.parse(body ?? "");
  } catch {
    return { problem: "The body isn't JSON" };
  }
  if (!isEdit(edit)) return { problem: "An edit needs a list of extra photos and notes" };
  const problem = tooBig(edit);
  if (problem) return { problem: `The item would have ${problem}` };
  if (hasRepeats([item.mainPhoto, ...edit.extraPhotos].map((photo) => photo.toLowerCase()))) {
    return { problem: "A photo is used twice" };
  }
  return { extraPhotos: edit.extraPhotos, notes: edit.notes };
}

/** What makes an item too big, if anything. */
function tooBig({ extraPhotos, notes }: Edit): string | undefined {
  if (extraPhotos.length > LIMITS.extraPhotos) return `more than ${LIMITS.extraPhotos} extra photos`;
  if (characters(notes) > LIMITS.notes) return `notes over ${LIMITS.notes} characters`;
  return undefined;
}

function isEdit(edit: any): edit is Edit {
  return (
    typeof edit === "object" &&
    edit !== null &&
    Array.isArray(edit.extraPhotos) &&
    edit.extraPhotos.every(isId) &&
    typeof edit.notes === "string"
  );
}

function isItem(item: any): item is NewItem {
  return isEdit(item) && isId((item as any).id) && isId((item as any).mainPhoto);
}

/** Whether it's an ID the app could have made: a UUID. */
export function isId(id: unknown): id is string {
  return typeof id === "string" && UUID.test(id);
}

/** Counted the way the app counts them, so an emoji such as 👍🏽 is one. */
function characters(text: string): number {
  return [...new Intl.Segmenter().segment(text)].length;
}

function hasRepeats(values: string[]): boolean {
  return new Set(values).size !== values.length;
}
