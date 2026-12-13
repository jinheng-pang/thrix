import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import { isId } from "./batch";
import type { Item, Items } from "./items";
import { listed } from "./list";
import type { ItemPhotos } from "./photos";

/** A request about one item, which the app names in the path. */
export type ItemEvent = SignedInEvent & { pathParameters: { id: string }; body?: string };

/** GET /items/{id} */
export function getHandler(items: Items, photos: ItemPhotos) {
  return async (event: ItemEvent) => {
    const account = accountId(event);
    const { id } = event.pathParameters;
    // Anyone else's item, or a deleted one, looks the same as one that never was.
    const item = isId(id) ? await items.get(account, id) : undefined;
    if (!item) return notFound();
    return json(200, await shown(account, item, photos));
  };
}

/** The reply about an item the account doesn't have. */
export function notFound() {
  return json(404, { error: "Not found" });
}

/** An item as the app gets it for its page: as listed, plus links to its full-size photos. */
export async function shown(account: string, item: Item, photos: ItemPhotos) {
  const all = [item.mainPhoto, ...item.extraPhotos];
  const links = await Promise.all(all.map((photo) => photos.fullLink(account, photo)));
  return {
    ...(await listed(account, item, photos)),
    /** Each photo full size, by its ID: the main photo, then the extra photos. */
    fullSize: Object.fromEntries(all.map((photo, index) => [photo, links[index]])),
  };
}

export const handler = getHandler(aws.items, aws.photos);
