/**
 * One-off, before hauls go live: deletes phase 1's test items for every account.
 * Run it after deploying the haul backend, and before installing the new app.
 *
 *   ITEMS_TABLE=… JOBS_TABLE=… PHOTOS_BUCKET=… npm run wipe
 *
 * The names are the stack's Items and PrettifyJobs tables and its Photos bucket. It says
 * how many of each kind it found, and deletes nothing until you type "wipe".
 */
import { createInterface } from "node:readline/promises";
import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { S3Client } from "@aws-sdk/client-s3";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";
import { Wipe } from "./wipe";

const { ITEMS_TABLE, JOBS_TABLE, PHOTOS_BUCKET } = process.env;
if (!ITEMS_TABLE || !JOBS_TABLE || !PHOTOS_BUCKET) {
  console.error("Set ITEMS_TABLE, JOBS_TABLE and PHOTOS_BUCKET to the stack's table and bucket names.");
  process.exit(1);
}

const region = "ap-southeast-2";
const wipe = new Wipe(
  DynamoDBDocumentClient.from(new DynamoDBClient({ region })),
  new S3Client({ region }),
  { items: ITEMS_TABLE, jobs: JOBS_TABLE, photos: PHOTOS_BUCKET },
);

console.log(`This deletes, for every account, from ${ITEMS_TABLE}, ${JOBS_TABLE} and ${PHOTOS_BUCKET}:`);
for (const [kind, count] of Object.entries(await wipe.count())) console.log(`  ${count} ${kind}`);
console.log("Accounts and Prettify cap counts stay.");

const prompt = createInterface({ input: process.stdin, output: process.stdout });
const answer = await prompt.question('Type "wipe" to delete all of it: ');
prompt.close();
if (answer.trim() !== "wipe") {
  console.log("Nothing deleted.");
  process.exit(0);
}
await wipe.run();
console.log("Done. Everything above is deleted.");
