import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import { readHaulEdit } from "./batch";
import { notFound } from "./get";
import type { Items } from "./items";

/** A request about one haul, which the app names in the path. */
export type HaulEvent = SignedInEvent & { pathParameters: { id: string }; body?: string };

/** PUT /hauls/{id}: saves an edit. The last one saved wins. */
export function editHaulHandler(items: Items) {
  return async (event: HaulEvent) => {
    const edit = readHaulEdit(event.body);
    if ("problem" in edit) return json(400, { error: edit.problem });
    const edited = await items.editHaul(accountId(event), event.pathParameters.id, edit);
    return edited ? json(200, edited) : notFound();
  };
}

export const handler = editHaulHandler(aws.items);
