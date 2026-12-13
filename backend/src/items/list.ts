import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import type { Items } from "./items";
import type { ItemPhotos } from "./photos";

/** GET /items */
export function listHandler(items: Items, photos: ItemPhotos) {
  return async (event: SignedInEvent & { queryStringParameters?: { after?: string } }) => {
    const account = accountId(event);
    const page = await items.page(account, event.queryStringParameters?.after);
    if (!page) return json(400, { error: "That isn't a page marker" });

    return json(200, {
      next: page.next,
      items: await Promise.all(
        page.items.map(async ({ mainPhoto, ...item }) => ({
          ...item,
          mainPhoto: { id: mainPhoto, small: await photos.smallLink(account, mainPhoto) },
        })),
      ),
    });
  };
}

export const handler = listHandler(aws.items, aws.photos);
