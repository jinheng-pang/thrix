import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { S3Client } from "@aws-sdk/client-s3";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";
import { Jobs } from "./jobs";
import { Photos } from "./photos";

// What the functions use when they're deployed. stack.ts sets these variables.
const { JOBS_TABLE, USES_TABLE, PHOTOS_BUCKET } = process.env;

export const jobs = new Jobs(DynamoDBDocumentClient.from(new DynamoDBClient()), {
  jobs: JOBS_TABLE!,
  uses: USES_TABLE!,
});

export const photos = new Photos(new S3Client(), PHOTOS_BUCKET!);
