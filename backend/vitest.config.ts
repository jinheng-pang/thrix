import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    globalSetup: "./src/testing/local-dynamodb.ts",
    // The local DynamoDB is slow until it has warmed up.
    testTimeout: 20_000,
  },
});
