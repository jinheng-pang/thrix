import { accountId, json } from "../http";
import * as aws from "./aws";
import { type BatchEvent, capReached, readBatch, type Settings } from "./batch";
import { type Items, unsaved } from "./items";
import { copiesOf, type ItemPhotos } from "./photos";

/** POST /items/batches/{batch}/uploads */
export function uploadsHandler(items: Items, photos: ItemPhotos, settings: Settings) {
  return async (event: BatchEvent) => {
    const account = accountId(event);
    const batch = readBatch(event.pathParameters.batch, event.body);
    if ("problem" in batch) return json(400, { error: batch.problem });

    const before = await items.batch(account, event.pathParameters.batch);
    // Items an earlier try saved, or deleted since, won't be saved again.
    const added = unsaved(batch, before);
    if (!(await items.fits(account, added.length, before, settings.dailyCap))) {
      return capReached(settings);
    }

    const copies = await photos.missing(account, copiesOf(added));
    const uploads = await Promise.all(
      copies.map(async (copy) => ({ ...copy, ...(await photos.uploadLink(account, copy)) })),
    );
    return json(200, { uploads });
  };
}

export const handler = uploadsHandler(aws.items, aws.photos, aws.settings);
