import { accountId, json } from "../http";
import * as aws from "./aws";
import { type Change, isId, readChange } from "./batch";
import { type ItemEvent, notFound, shown } from "./get";
import type { Item, Items } from "./items";
import type { ItemPhotos, PhotoCopy } from "./photos";

/** POST /items/{id}/uploads: links for an edit's new extra photos that haven't arrived yet. */
export function editUploadsHandler(items: Items, photos: ItemPhotos) {
  return async (event: ItemEvent) => {
    const account = accountId(event);
    const read = await readEdit(items, account, event);
    if ("reply" in read) return read.reply;
    const { item, change } = read;

    const missing = await photos.missing(account, onlyIn(change, item));
    const uploads = await Promise.all(
      missing.map(async (copy) => ({ ...copy, ...(await photos.uploadLink(account, copy)) })),
    );
    return json(200, { uploads });
  };
}

/** PUT /items/{id}: saves an edit. The last one saved wins. */
export function editHandler(items: Items, photos: ItemPhotos) {
  return async (event: ItemEvent) => {
    const account = accountId(event);
    const read = await readEdit(items, account, event);
    if ("reply" in read) return read.reply;
    const { item, change } = read;

    const copies = onlyIn(change, item);
    const missing = await photos.missing(account, copies);
    if (missing.length > 0) return json(409, { error: "Some photos haven't arrived", missing });

    // Before the item, so a saved item can never lose its photos. If the edit isn't
    // saved after all, the new photos are left to be cleared again.
    await photos.keep(account, copies);
    let edited: Awaited<ReturnType<Items["edit"]>>;
    try {
      edited = await items.edit(account, item.id, change);
    } catch (error) {
      await photos.release(account, copies);
      throw error;
    }
    if (!edited) {
      // Deleted in the meantime.
      await photos.release(account, copies);
      return notFound();
    }

    // The edit is saved, so this mustn't turn into an error the app would retry.
    await photos.remove(account, onlyIn(edited.before, change)).catch((error) => {
      console.error("Couldn't delete the photos an edit removed", error);
    });
    return json(200, await shown(account, edited.after, photos));
  };
}

/** The item an edit is for, and the edit, or the reply to give if it can't be made. */
async function readEdit(
  items: Items,
  account: string,
  event: ItemEvent,
): Promise<{ item: Item; change: Change } | { reply: ReturnType<typeof json> }> {
  const { id } = event.pathParameters;
  // Anyone else's item, or a deleted one, looks the same as one that never was.
  const item = isId(id) ? await items.get(account, id, { consistent: true }) : undefined;
  if (!item) return { reply: notFound() };
  const change = readChange(event.body, item);
  if ("problem" in change) return { reply: json(400, { error: change.problem }) };
  return { item, change };
}

type HasExtraPhotos = Pick<Change, "extraPhotos">;

/** The extra photos `one` has and `other` doesn't. */
function onlyIn(one: HasExtraPhotos, other: HasExtraPhotos): PhotoCopy[] {
  const theirs = new Set(other.extraPhotos.map((photo) => photo.toLowerCase()));
  return one.extraPhotos
    .filter((photo) => !theirs.has(photo.toLowerCase()))
    .map((photo) => ({ photo, copy: "full" as const }));
}

export const uploads = editUploadsHandler(aws.items, aws.photos);
export const handler = editHandler(aws.items, aws.photos);
