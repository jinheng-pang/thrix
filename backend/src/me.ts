import { accountId, json, type SignedInEvent } from "./http";

export async function handler(event: SignedInEvent) {
  return json(200, { accountId: accountId(event) });
}
