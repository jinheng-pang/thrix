import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import { isId } from "./batch";
import type { Items } from "./items";
import type { ItemPhotos } from "./photos";

/** GET /items/{id} */
export function getHandler(items: Items, photos: ItemPhotos) {
  return async (event: SignedInEvent & { pathParameters: { id: string } }) => {
    const account = accountId(event);
    const { id } = event.pathParameters;
    // Anyone else's item, or a deleted one, looks the same as one that never was.
    const item = isId(id) ? await items.get(account, id) : undefined;
    if (!item) return json(404, { error: "Not found" });

    const { mainPhoto, extraPhotos, ...rest } = item;
    return json(200, {
      ...rest,
      mainPhoto: {
        id: mainPhoto,
        small: await photos.smallLink(account, mainPhoto),
        full: await photos.fullLink(account, mainPhoto),
      },
      extraPhotos: await Promise.all(
        extraPhotos.map(async (id) => ({ id, full: await photos.fullLink(account, id) })),
      ),
    });
  };
}

export const handler = getHandler(aws.items, aws.photos);
