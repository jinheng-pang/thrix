import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import { isId } from "./batch";
import type { Items } from "./items";
import { listed } from "./list";
import type { ItemPhotos } from "./photos";

/** GET /items/{id} */
export function getHandler(items: Items, photos: ItemPhotos) {
  return async (event: SignedInEvent & { pathParameters: { id: string } }) => {
    const account = accountId(event);
    const { id } = event.pathParameters;
    // Anyone else's item, or a deleted one, looks the same as one that never was.
    const item = isId(id) ? await items.get(account, id) : undefined;
    if (!item) return json(404, { error: "Not found" });

    const all = [item.mainPhoto, ...item.extraPhotos];
    const links = await Promise.all(all.map((photo) => photos.fullLink(account, photo)));
    return json(200, {
      ...(await listed(account, item, photos)),
      /** Each photo full size, by its ID: the main photo, then the extra photos. */
      fullSize: Object.fromEntries(all.map((photo, index) => [photo, links[index]])),
    });
  };
}

export const handler = getHandler(aws.items, aws.photos);
