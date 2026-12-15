import { accountId, json } from "../http";
import * as aws from "./aws";
import { type Edit, haulRemoved, readEdit } from "./batch";
import { type ItemEvent, notFound, shown } from "./get";
import type { Edited, Item, Items } from "./items";
import type { ItemPhotos, PhotoCopy } from "./photos";

/** POST /items/{id}/uploads: links for an edit's new extra photos that haven't arrived yet. */
export function editUploadsHandler(items: Items, photos: ItemPhotos) {
  return async (event: ItemEvent) => {
    const account = accountId(event);
    const read = await itemAndEdit(items, account, event);
    if ("reply" in read) return read.reply;
    const { item, edit } = read;

    const missing = await photos.missing(account, onlyIn(edit, item));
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
    const read = await itemAndEdit(items, account, event);
    if ("reply" in read) return read.reply;
    const { edit } = read;
    let { item } = read;

    // If the item changes on another phone meanwhile, its photos are looked at again.
    for (let tries = 1; ; tries++) {
      const added = onlyIn(edit, item);
      const missing = await photos.missing(account, added);
      if (missing.length > 0) return json(409, { error: "Some photos haven't arrived", missing });

      // Before the item, so a saved item can never lose its photos. If the edit isn't
      // saved after all, the new photos are left to be cleared again.
      await photos.keep(account, added);
      let edited: Edited | "changed" | "removed" | undefined;
      try {
        edited = await items.edit(account, item, edit);
      } catch (error) {
        await releaseUnused(items, photos, account, item.id, added);
        throw error;
      }
      if (edited === undefined) {
        // Deleted meanwhile.
        await photos.release(account, added);
        return notFound();
      }
      if (edited === "removed") {
        await releaseUnused(items, photos, account, item.id, added);
        return haulRemoved(edit.haul!.id);
      }
      if (edited === "changed") {
        await releaseUnused(items, photos, account, item.id, added);
        const now = await items.get(account, item.id, { consistent: true });
        if (!now) return notFound();
        if (tries === 10) throw new Error("The item kept changing while it was edited");
        item = now;
        continue;
      }

      // The edit is saved, so this mustn't turn into an error the app would retry.
      await photos.remove(account, onlyIn(item, edit)).catch((error) => {
        console.error("Couldn't delete the photos an edit removed", error);
      });
      const { haul, place } = edited;
      return json(200, {
        ...(await shown(account, edited.item, photos)),
        // Named as in the list, as an item's own "haul" is just its ID.
        hauls: haul ? [haul] : [],
        places: place ? [place] : [],
      });
    }
  };
}

/** The item an edit is for, and the edit, or the reply to give if it can't be made. */
async function itemAndEdit(
  items: Items,
  account: string,
  event: ItemEvent,
): Promise<{ item: Item; edit: Edit } | { reply: ReturnType<typeof json> }> {
  const item = await items.get(account, event.pathParameters.id, { consistent: true });
  if (!item) return { reply: notFound() };
  const edit = readEdit(event.body, item);
  if ("problem" in edit) return { reply: json(400, { error: edit.problem }) };
  return { item, edit };
}

/**
 * Puts the unsaved tag back on photos an edit added, so S3 clears them, unless the item
 * has them after all: a save can work even when its reply never came.
 */
async function releaseUnused(items: Items, photos: ItemPhotos, account: string, id: string, added: PhotoCopy[]) {
  const now = await items.get(account, id, { consistent: true });
  await photos.release(account, onlyIn({ extraPhotos: added.map(({ photo }) => photo) }, now ?? { extraPhotos: [] }));
}

type HasExtraPhotos = Pick<Edit, "extraPhotos">;

/** The extra photos `one` has and `other` doesn't. IDs are S3 keys, so case counts. */
function onlyIn(one: HasExtraPhotos, other: HasExtraPhotos): PhotoCopy[] {
  const theirs = new Set(other.extraPhotos);
  return one.extraPhotos
    .filter((photo) => !theirs.has(photo))
    .map((photo) => ({ photo, copy: "full" as const }));
}

export const uploads = editUploadsHandler(aws.items, aws.photos);
export const handler = editHandler(aws.items, aws.photos);
