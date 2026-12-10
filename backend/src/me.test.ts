import { expect, test } from "vitest";
import { handler } from "./me";

test("returns the account ID of whoever is signed in", async () => {
  const response = await handler({
    requestContext: { authorizer: { jwt: { claims: { sub: "account-123" } } } },
  });

  expect(response.statusCode).toBe(200);
  expect(JSON.parse(response.body ?? "")).toEqual({ accountId: "account-123" });
});
