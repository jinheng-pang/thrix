import type { APIGatewayProxyStructuredResultV2 } from "aws-lambda";
import { accountId } from "../http";
import * as aws from "./aws";
import type { ItemEvent } from "./get";
import type { Items } from "./items";
import { copiesOf, type ItemPhotos } from "./photos";

/** DELETE /items/{id} */
export function deleteHandler(items: Items, photos: ItemPhotos) {
  return async (event: ItemEvent): Promise<APIGatewayProxyStructuredResultV2> => {
    const account = accountId(event);
    const { id } = event.pathParameters;
    // One that's already gone, or was never there, or is someone else's, counts as done.
    const item = await items.get(account, id, { consistent: true });
    if (!item) return { statusCode: 204 };

    // Photos first: if this fails, the item is still there for the app to try again.
    await photos.remove(account, copiesOf([item]));
    const deleted = await items.delete(account, id);
    // An edit meanwhile may have added photos. The item is gone, so this mustn't turn
    // into an error the app would retry.
    if (deleted) {
      await photos.remove(account, copiesOf([deleted])).catch((error) => {
        console.error("Couldn't delete the photos of a deleted item", error);
      });
    }
    return { statusCode: 204 };
  };
}

export const handler = deleteHandler(aws.items, aws.photos);
