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

/** The reply when the haul that items are sent to isn't there, which the app can tell apart. */
export function haulRemoved(haul: string) {
  return json(409, { error: "The haul was removed", removedHaul: haul });
}

/** One item in a batch, as the app sends it. The app makes all the IDs. */
export interface NewItem {
  id: string;
  mainPhoto: string;
  extraPhotos: string[];
  notes: string;
}

/** The app checks these too. */
const LIMITS = {
  items: 10,
  extraPhotos: 5,
  notes: 1000,
  haulName: 60,
  placeName: 100,
  area: 100,
  appleId: 200,
};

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

/**
 * A haul as it's saved: where it was and the day it was, with how many items it has. It has
 * a place, or a name of its own if it has none, never both.
 */
export type Haul = {
  id: string;
  /** A plain calendar day as the phone saw it, such as "2026-12-14". */
  date: string;
  itemCount: number;
} & ({ name: string; place?: never } | { place: string; name?: never });

/** A shop or market that hauls are from, found on Apple Maps or dropped as a pin. */
export interface Place {
  /** Made on the phone. */
  id: string;
  name: string;
  latitude: number;
  longitude: number;
  /** Such as "Camberwell". Can be empty. */
  area: string;
  source: "apple" | "pin";
  /** Apple's ID for it, if the phone had one. */
  appleId?: string;
  /** How many hauls are from it. A place with none left is removed. */
  haulCount: number;
}

/** A place as the app sends it, in full, with a new haul. */
export type NewPlace = Omit<Place, "haulCount">;

/** What someone fills in about a haul: the day it was, and where, as a name or a place. */
export type HaulDetails = { date: string } & ({ name: string } | { place: NewPlace });

/** A haul the app made, sent with the first batch that goes into it. */
export type NewHaul = { id: string } & HaulDetails;

/** The haul a batch or a moved item goes into, as the app sends it: one already saved, or a new one. */
export type HaulChoice = { id: string } | NewHaul;

export function isNewHaul(haul: HaulChoice): haul is NewHaul {
  return "date" in haul;
}

/** The haul a batch is sent with, or what's wrong with it. */
export function readHaul(body: string | undefined): HaulChoice | { problem: string } {
  let haul: any;
  try {
    haul = JSON.parse(body ?? "").haul;
  } catch {
    return { problem: "The body isn't JSON" };
  }
  return readChoice(haul);
}

/** A haul that's already saved, or a new one, or what's wrong with it. */
function readChoice(haul: any): HaulChoice | { problem: string } {
  if (typeof haul !== "object" || haul === null || !isId(haul.id)) {
    return { problem: "It needs a haul with an ID" };
  }
  if (haul.name === undefined && haul.place === undefined && haul.date === undefined) return { id: haul.id };
  const details = readDetails(haul);
  return "problem" in details ? details : { id: haul.id, ...details };
}

/** An edit of a haul, with all its details as they should be now, or what's wrong with it. */
export function readHaulEdit(body: string | undefined): HaulDetails | { problem: string } {
  let edit: any;
  try {
    edit = JSON.parse(body ?? "");
  } catch {
    return { problem: "The body isn't JSON" };
  }
  if (typeof edit !== "object" || edit === null) return { problem: "An edit needs a haul's details" };
  return readDetails(edit);
}

/**
 * A new or edited haul's details, or what's wrong with them. Its name is trimmed, and its
 * date can't be later than tomorrow in UTC, which is today somewhere.
 */
function readDetails(haul: any): HaulDetails | { problem: string } {
  if (!isDay(haul.date)) return { problem: "A haul needs a date, such as 2026-12-14" };
  const tomorrow = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
  if (haul.date > tomorrow) return { problem: "A haul's date can't be in the future" };

  if (haul.place !== undefined) {
    if (haul.name !== undefined) return { problem: "A haul has a name or a place, not both" };
    const place = readPlace(haul.place);
    if ("problem" in place) return place;
    return { place, date: haul.date };
  }
  if (typeof haul.name !== "string") return { problem: "A haul needs a name or a place" };
  const name = readName(haul.name, "A haul's", LIMITS.haulName);
  if (typeof name !== "string") return name;
  return { name, date: haul.date };
}

/** A haul's place, or what's wrong with it. Its name and area are trimmed. */
function readPlace(place: any): NewPlace | { problem: string } {
  if (typeof place !== "object" || place === null || !isId(place.id)) {
    return { problem: "A place needs an ID" };
  }
  const { latitude, longitude, source, appleId } = place;
  if (typeof place.name !== "string") return { problem: "A place needs a name" };
  const name = readName(place.name, "A place's", LIMITS.placeName);
  if (typeof name !== "string") return name;
  if (!isBetween(latitude, 90) || !isBetween(longitude, 180)) {
    return { problem: "A place needs a latitude from -90 to 90 and a longitude from -180 to 180" };
  }
  if (typeof place.area !== "string") return { problem: "A place needs an area, which can be empty" };
  const area = place.area.trim();
  if (characters(area) > LIMITS.area || isMultiline(area)) {
    return { problem: `A place's area must be one line of up to ${LIMITS.area} characters` };
  }
  if (source !== "apple" && source !== "pin") return { problem: "A place is from Apple Maps or a pin" };
  if (appleId !== undefined) {
    if (source !== "apple") return { problem: "Only a place from Apple Maps has an Apple ID" };
    if (typeof appleId !== "string" || appleId === "" || appleId.length > LIMITS.appleId) {
      return { problem: `A place's Apple ID must be text of up to ${LIMITS.appleId} characters` };
    }
  }
  return { id: place.id, name, latitude, longitude, area, source, ...(appleId !== undefined && { appleId }) };
}

/** A name trimmed, or what's wrong with it: blank, too long or not one line. */
function readName(text: string, whose: string, limit: number): string | { problem: string } {
  const name = text.trim();
  if (name === "") return { problem: `${whose} name can't be blank` };
  if (characters(name) > limit) return { problem: `${whose} name can't be over ${limit} characters` };
  if (isMultiline(name)) return { problem: `${whose} name must be one line` };
  return name;
}

/** Whether it's a number from -`limit` to `limit`. */
function isBetween(value: unknown, limit: number): value is number {
  return typeof value === "number" && Number.isFinite(value) && Math.abs(value) <= limit;
}

/** Whether it's a real calendar day written as "2026-12-14". */
function isDay(date: unknown): date is string {
  if (typeof date !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return false;
  const day = new Date(`${date}T00:00:00Z`);
  return !Number.isNaN(day.getTime()) && day.toISOString().slice(0, 10) === date;
}

/**
 * What an edit can change: an item's extra photos and notes, as they should be now, and the
 * haul it's in. With no haul, or its own, it stays where it is.
 */
export type Edit = Pick<NewItem, "extraPhotos" | "notes"> & { haul?: HaulChoice };

/**
 * An edit of `item`, from a request, or what's wrong with it. It has the same limits as
 * an item in a batch, and can't use the item's main photo as an extra one.
 */
export function readEdit(
  body: string | undefined,
  item: Pick<NewItem, "mainPhoto">,
): Edit | { problem: string } {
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
  const { extraPhotos, notes } = edit;
  if (edit.haul === undefined) return { extraPhotos, notes };
  const haul = readChoice(edit.haul);
  return "problem" in haul ? haul : { extraPhotos, notes, haul };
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

/** Whether it has a line break in it. */
function isMultiline(text: string): boolean {
  return /[\n\r\u2028\u2029]/.test(text);
}

function hasRepeats(values: string[]): boolean {
  return new Set(values).size !== values.length;
}
