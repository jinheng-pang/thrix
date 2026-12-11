import { randomUUID } from "node:crypto";
import { CreateTableCommand, DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";
import { checkHandler } from "../prettify/check";
import { prettifyHandler } from "../prettify/prettify";
import { expireHandler } from "../prettify/expire";
import { Gemini } from "../prettify/gemini";
import { Jobs } from "../prettify/jobs";
import { Photos } from "../prettify/photos";
import { startHandler } from "../prettify/start";
import { FakeGoogle, type Reply, sendsPhoto } from "./fake-google";
import { FakeS3 } from "./fake-s3";

/** The first bytes of every JPEG, which is all the endpoint looks at. */
export const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0]);

const credentials = { accessKeyId: "test", secretAccessKey: "test" };

/** The Prettify endpoint with a real (local) database, and stand-ins for S3 and Google. */
export async function prettifyEndpoint({
  google = [sendsPhoto] as Reply[],
  caps = { month: 20, day: 100 },
} = {}) {
  const jobs = new Jobs(...(await database()));
  const s3 = new FakeS3();
  const photos = new Photos(s3, "photos");
  const fakeGoogle = new FakeGoogle(google);
  const gemini = new Gemini(async () => "test-key", "test-model", fakeGoogle.fetch, [0, 0]);

  const start = startHandler(jobs, photos, caps);
  const check = checkHandler(jobs, photos);
  const prettify = prettifyHandler(jobs, photos, gemini);
  const expire = expireHandler(jobs);

  /** S3 tells the queue a photo arrived, and the queue passes it on. */
  const announce = (id: string) =>
    prettify({ Records: [{ body: JSON.stringify({ Records: [{ s3: { object: { key: `originals/${id}` } } }] }) }] });

  return {
    google: fakeGoogle,
    photos: s3.photos,
    announce,

    /** The regular clean-up of jobs that have taken too long. */
    expire,

    /** S3 checks it can reach the queue, when it's first connected to it. */
    async testMessage() {
      await prettify({ Records: [{ body: JSON.stringify({ Event: "s3:TestEvent" }) }] });
    },

    /** The app sends its photo to the upload link. */
    async upload(id: string, photo = jpeg) {
      s3.photos.set(`originals/${id}`, photo);
      await announce(id);
    },

    /** The app asks to prettify a photo. */
    async start(account = "mia") {
      const response = await start(signedIn(account));
      return { httpStatus: response.statusCode, ...JSON.parse(response.body!) };
    },

    /** The app checks on a job. */
    async check(id: string, account = "mia") {
      const response = await check({ ...signedIn(account), pathParameters: { id } });
      return { httpStatus: response.statusCode, ...JSON.parse(response.body!) };
    },
  };
}

function signedIn(account: string) {
  return { requestContext: { authorizer: { jwt: { claims: { sub: account } } } } };
}

async function database() {
  const client = new DynamoDBClient({
    endpoint: process.env.LOCAL_DYNAMODB,
    region: "ap-southeast-2",
    credentials,
  });
  const tables = { jobs: `jobs-${randomUUID()}`, uses: `uses-${randomUUID()}` };
  await client.send(
    new CreateTableCommand({
      TableName: tables.jobs,
      BillingMode: "PAY_PER_REQUEST",
      AttributeDefinitions: [
        { AttributeName: "id", AttributeType: "S" },
        { AttributeName: "unfinished", AttributeType: "S" },
        { AttributeName: "deadline", AttributeType: "S" },
      ],
      KeySchema: [{ AttributeName: "id", KeyType: "HASH" }],
      GlobalSecondaryIndexes: [
        {
          IndexName: "unfinished",
          KeySchema: [
            { AttributeName: "unfinished", KeyType: "HASH" },
            { AttributeName: "deadline", KeyType: "RANGE" },
          ],
          Projection: { ProjectionType: "ALL" },
        },
      ],
    }),
  );
  await client.send(
    new CreateTableCommand({
      TableName: tables.uses,
      BillingMode: "PAY_PER_REQUEST",
      AttributeDefinitions: [{ AttributeName: "id", AttributeType: "S" }],
      KeySchema: [{ AttributeName: "id", KeyType: "HASH" }],
    }),
  );
  return [DynamoDBDocumentClient.from(client), tables] as const;
}
