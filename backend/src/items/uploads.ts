import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import { readBatch } from "./batch";
import type { Items } from "./items";
import { copiesOf, type ItemPhotos } from "./photos";

export interface Settings {
  /** The most items one account can log in a UTC day. */
  dailyCap: number;
}

export type BatchEvent = SignedInEvent & { pathParameters: { batch: string }; body?: string };

/** POST /items/batches/{batch}/uploads */
export function uploadsHandler(items: Items, photos: ItemPhotos, settings: Settings) {
  return async (event: BatchEvent) => {
    const account = accountId(event);
    const batch = readBatch(event.pathParameters.batch, event.body);
    if ("problem" in batch) return json(400, { error: batch.problem });

    const before = await items.batch(account, event.pathParameters.batch);
    if (!(await items.fits(account, batch.length, before, settings.dailyCap))) {
      return json(429, { error: "Daily cap reached", cap: settings.dailyCap });
    }

    const copies = await photos.missing(account, copiesOf(batch));
    const uploads = await Promise.all(
      copies.map(async (copy) => ({ ...copy, ...(await photos.uploadLink(account, copy)) })),
    );
    return json(200, { uploads });
  };
}

export const handler = uploadsHandler(aws.items, aws.photos, aws.settings);
