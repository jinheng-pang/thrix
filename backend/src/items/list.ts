import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import type { Item, Items } from "./items";
import type { ItemPhotos } from "./photos";

/** GET /items */
export function listHandler(items: Items, photos: ItemPhotos) {
  return async (event: SignedInEvent & { queryStringParameters?: { after?: string } }) => {
    const account = accountId(event);
    const page = await items.page(account, event.queryStringParameters?.after);
    if (!page) return json(400, { error: "That isn't a page marker" });

    return json(200, {
      next: page.next,
      items: await Promise.all(page.items.map((item) => listed(account, item, photos))),
      hauls: page.hauls,
      places: page.places,
    });
  };
}

/** An item as the app gets it in the collection, with a link to its main photo's small copy. */
export async function listed(account: string, { mainPhoto, ...item }: Item, photos: ItemPhotos) {
  return { ...item, mainPhoto: { id: mainPhoto, small: await photos.smallLink(account, mainPhoto) } };
}

export const handler = listHandler(aws.items, aws.photos);
