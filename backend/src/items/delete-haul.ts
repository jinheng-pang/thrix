import type { APIGatewayProxyStructuredResultV2 } from "aws-lambda";
import { accountId } from "../http";
import * as aws from "./aws";
import { deleteWithPhotos } from "./delete";
import type { HaulEvent } from "./edit-haul";
import { deletableTogether, type Items } from "./items";
import type { ItemPhotos } from "./photos";

/**
 * DELETE /hauls/{id}: deletes a haul's items, a group at a time, and the haul goes with the
 * last one. If it's cut off, trying again carries on with the items that are left.
 */
export function deleteHaulHandler(items: Items, photos: ItemPhotos) {
  return async (event: HaulEvent): Promise<APIGatewayProxyStructuredResultV2> => {
    const account = accountId(event);
    // Again if another phone saved more items into it meanwhile.
    for (let tries = 1; ; tries++) {
      const inHaul = await items.inHaul(account, event.pathParameters.id);
      // One that's already gone, or was never there, or is someone else's, counts as done.
      if (!inHaul) return { statusCode: 204 };
      if (tries === 10) throw new Error("The haul kept getting items while it was deleted");
      for (const group of deletableTogether(inHaul)) await deleteWithPhotos(items, photos, account, group);
    }
  };
}

export const handler = deleteHaulHandler(aws.items, aws.photos);
