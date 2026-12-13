import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { S3Client } from "@aws-sdk/client-s3";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";
import { Items } from "./items";
import { ItemPhotos } from "./photos";
import type { Settings } from "./uploads";

// What the functions use when they're deployed. stack.ts sets these variables.
const { ITEMS_TABLE, PHOTOS_BUCKET, DAILY_ITEM_CAP } = process.env;

export const items = new Items(DynamoDBDocumentClient.from(new DynamoDBClient()), ITEMS_TABLE!);

export const photos = new ItemPhotos(new S3Client(), PHOTOS_BUCKET!);

export const settings: Settings = { dailyCap: Number(DAILY_ITEM_CAP) };
