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
const LIMITS = { items: 10, extraPhotos: 5, notes: 1000 };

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
    if (item.extraPhotos.length > LIMITS.extraPhotos) {
      return { problem: `An item has more than ${LIMITS.extraPhotos} extra photos` };
    }
    if (characters(item.notes) > LIMITS.notes) {
      return { problem: `An item's notes are over ${LIMITS.notes} characters` };
    }
  }
  const ids = items.map(({ id }) => id.toLowerCase());
  const photos = items.flatMap(({ mainPhoto, extraPhotos }) => [mainPhoto, ...extraPhotos]);
  if (hasRepeats(ids)) return { problem: "Two items have the same ID" };
  if (hasRepeats(photos.map((photo) => photo.toLowerCase()))) {
    return { problem: "A photo is used twice" };
  }
  return items.map(({ id, mainPhoto, extraPhotos, notes }) => ({ id, mainPhoto, extraPhotos, notes }));
}

/** What an edit can change: an item's extra photos and notes, as they should be now. */
export type Change = Pick<NewItem, "extraPhotos" | "notes">;

/**
 * An edit of `item`, from a request, or what's wrong with it. It has the same limits as
 * an item in a batch, and can't use the item's main photo as an extra one.
 */
export function readChange(
  body: string | undefined,
  item: Pick<NewItem, "mainPhoto">,
): Change | { problem: string } {
  let change: any;
  try {
    change = JSON.parse(body ?? "");
  } catch {
    return { problem: "The body isn't JSON" };
  }
  if (
    typeof change !== "object" ||
    change === null ||
    !Array.isArray(change.extraPhotos) ||
    !change.extraPhotos.every(isId) ||
    typeof change.notes !== "string"
  ) {
    return { problem: "An edit needs a list of extra photos and notes" };
  }
  const { extraPhotos, notes } = change as Change;
  if (extraPhotos.length > LIMITS.extraPhotos) {
    return { problem: `There are more than ${LIMITS.extraPhotos} extra photos` };
  }
  if (characters(notes) > LIMITS.notes) return { problem: `The notes are over ${LIMITS.notes} characters` };
  if (hasRepeats([item.mainPhoto, ...extraPhotos].map((photo) => photo.toLowerCase()))) {
    return { problem: "A photo is used twice" };
  }
  return { extraPhotos, notes };
}

function isItem(item: any): item is NewItem {
  return (
    typeof item === "object" &&
    item !== null &&
    isId(item.id) &&
    isId(item.mainPhoto) &&
    Array.isArray(item.extraPhotos) &&
    item.extraPhotos.every(isId) &&
    typeof item.notes === "string"
  );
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
