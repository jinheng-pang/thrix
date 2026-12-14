import { accountId, json } from "../http";
import * as aws from "./aws";
import { type BatchEvent, capReached, readBatch, readHaul, type Settings } from "./batch";
import { type Items, notDeleted, type SavedBatch } from "./items";
import { copiesOf, type ItemPhotos, type PhotoCopy } from "./photos";

/** PUT /items/batches/{batch} */
export function saveHandler(items: Items, photos: ItemPhotos, settings: Settings) {
  return async (event: BatchEvent) => {
    const account = accountId(event);
    const id = event.pathParameters.batch;
    const batch = readBatch(id, event.body);
    if ("problem" in batch) return json(400, { error: batch.problem });
    const haul = readHaul(event.body);
    if ("problem" in haul) return json(400, { error: haul.problem });

    // Items deleted since an earlier try won't be saved, so their photos aren't needed.
    const copies = copiesOf(notDeleted(batch, await items.batch(account, id)));
    const missing = await photos.missing(account, copies);
    if (missing.length > 0) return json(409, { error: "Some photos haven't arrived", missing });

    // Before the items, so a saved item can never lose its photos. If the items
    // aren't saved after all, the new photos are left to be cleared again.
    await photos.keep(account, copies);
    let before: SavedBatch | undefined;
    let result: Awaited<ReturnType<Items["save"]>>;
    try {
      // If the same batch is saved twice at once, the one that loses goes again on top.
      for (let tries = 1; ; tries++) {
        before = await items.batch(account, id);
        result = await items.save(account, id, batch, haul, before, settings.dailyCap);
        if (!("refused" in result && result.refused === "changed")) break;
        if (tries === 10) throw new Error("The batch kept changing while it was saved");
      }
    } catch (error) {
      await photos.release(account, without(copies, copiesOf(before?.items ?? [])));
      throw error;
    }

    const saved = copiesOf(before?.items ?? []);
    if ("refused" in result) {
      await photos.release(account, without(copies, saved));
      if (result.refused === "cap") return capReached(settings);
      if (result.refused === "removed") return haulRemoved(haul.id);
      return json(409, { error: "An item's ID belongs to another batch" });
    }

    // The items are saved, so this mustn't turn into an error the app would retry.
    await photos.remove(account, without(saved, copiesOf(result.saved))).catch((error) => {
      console.error("Couldn't delete the photos of items a batch no longer has", error);
    });
    return json(before ? 200 : 201, { items: result.saved, haul: result.haul });
  };
}

/** The reply when the haul a batch is sent with isn't there, which the app can tell apart. */
function haulRemoved(haul: string) {
  return json(409, { error: "The haul was removed", removedHaul: haul });
}

function without(copies: PhotoCopy[], keep: PhotoCopy[]): PhotoCopy[] {
  const kept = new Set(keep.map(({ photo, copy }) => `${photo}/${copy}`));
  return copies.filter(({ photo, copy }) => !kept.has(`${photo}/${copy}`));
}

export const handler = saveHandler(aws.items, aws.photos, aws.settings);
