import type { APIGatewayProxyStructuredResultV2 } from "aws-lambda";
import { accountId, type SignedInEvent } from "../http";
import * as aws from "./aws";
import { isId } from "./batch";
import type { Items } from "./items";
import { copiesOf, type ItemPhotos } from "./photos";

/** DELETE /items/{id} */
export function deleteHandler(items: Items, photos: ItemPhotos) {
  return async (
    event: SignedInEvent & { pathParameters: { id: string } },
  ): Promise<APIGatewayProxyStructuredResultV2> => {
    const account = accountId(event);
    const { id } = event.pathParameters;
    // One that's already gone, or was never there, or is someone else's, counts as done.
    const item = isId(id) ? await items.get(account, id, { consistent: true }) : undefined;
    if (!item) return { statusCode: 204 };

    // Photos first: if this fails, the item is still there for the app to try again.
    await photos.remove(account, copiesOf([item]));
    const deleted = await items.delete(account, id);
    // An edit in the meantime may have added photos.
    if (deleted) await photos.remove(account, copiesOf([deleted]));
    return { statusCode: 204 };
  };
}

export const handler = deleteHandler(aws.items, aws.photos);
