import { expect, test } from "vitest";
import { handler } from "./health";

test("health check returns 200 and ok", async () => {
  const response = await handler();

  expect(response.statusCode).toBe(200);
  expect(JSON.parse(response.body ?? "")).toEqual({ ok: true });
});
