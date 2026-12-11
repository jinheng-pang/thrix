import { json } from "./http";

export async function handler() {
  return json(200, { ok: true });
}
