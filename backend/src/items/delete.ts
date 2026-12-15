import type { APIGatewayProxyStructuredResultV2 } from "aws-lambda";
import { accountId } from "../http";
import * as aws from "./aws";
import type { ItemEvent } from "./get";
import type { Item, Items } from "./items";
import { copiesOf, type ItemPhotos } from "./photos";

/** DELETE /items/{id} */
export function deleteHandler(items: Items, photos: ItemPhotos) {
  return async (event: ItemEvent): Promise<APIGatewayProxyStructuredResultV2> => {
    const account = accountId(event);
    // One that's already gone, or was never there, or is someone else's, counts as done.
    const item = await items.get(account, event.pathParameters.id, { consistent: true });
    if (item) await deleteWithPhotos(items, photos, account, [item]);
    return { statusCode: 204 };
  };
}

/** Deletes items that are in one haul, few enough to delete together, and all their photos. */
export async function deleteWithPhotos(items: Items, photos: ItemPhotos, account: string, group: Item[]) {
  // Photos first: if this fails, the items are still there for the app to try again.
  await photos.remove(account, copiesOf(group));
  const deleted = await items.delete(account, group);
  // An edit meanwhile may have added photos. The items are gone, so this mustn't turn
  // into an error the app would retry.
  await photos.remove(account, copiesOf(deleted)).catch((error) => {
    console.error("Couldn't delete the photos of deleted items", error);
  });
}

export const handler = deleteHandler(aws.items, aws.photos);
