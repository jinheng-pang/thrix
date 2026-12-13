import { accountId, json } from "../http";
import * as aws from "./aws";
import { readBatch } from "./batch";
import type { Items } from "./items";
import { copiesOf, type ItemPhotos, type PhotoCopy } from "./photos";
import type { BatchEvent, Settings } from "./uploads";

/** PUT /items/batches/{batch} */
export function saveHandler(items: Items, photos: ItemPhotos, settings: Settings) {
  return async (event: BatchEvent) => {
    const account = accountId(event);
    const id = event.pathParameters.batch;
    const batch = readBatch(id, event.body);
    if ("problem" in batch) return json(400, { error: batch.problem });

    const copies = copiesOf(batch);
    const missing = await photos.missing(account, copies);
    if (missing.length > 0) return json(409, { error: "Some photos haven't arrived", missing });

    // Before the items, so a saved item can never lose its photos.
    await photos.keep(account, copies);

    // If the same batch is saved twice at once, the one that loses goes again on top.
    for (;;) {
      const before = await items.batch(account, id);
      const result = await items.save(account, id, batch, before, settings.dailyCap);
      const saved = copiesOf(before?.items ?? []);
      if ("saved" in result) {
        await photos.remove(account, without(saved, copies));
        return json(before ? 200 : 201, { items: result.saved });
      }
      if (result.refused === "changed") continue;

      await photos.release(account, without(copies, saved));
      if (result.refused === "cap") {
        return json(429, { error: "Daily cap reached", cap: settings.dailyCap });
      }
      return json(409, { error: "An item's ID belongs to another batch" });
    }
  };
}

function without(copies: PhotoCopy[], keep: PhotoCopy[]): PhotoCopy[] {
  const kept = new Set(keep.map(({ photo, copy }) => `${photo}/${copy}`));
  return copies.filter(({ photo, copy }) => !kept.has(`${photo}/${copy}`));
}

export const handler = saveHandler(aws.items, aws.photos, aws.settings);
