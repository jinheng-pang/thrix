import { GetParameterCommand, SSMClient } from "@aws-sdk/client-ssm";
import type { S3Event } from "aws-lambda";
import * as aws from "./aws";
import { Gemini } from "./gemini";
import type { Jobs } from "./jobs";
import type { Photos } from "./photos";

/** The part of SQS's event we read. */
interface QueueEvent {
  Records: { body: string }[];
}

/** Runs when the queue says an original has arrived in S3. */
export function prettifyHandler(jobs: Jobs, photos: Photos, gemini: Gemini) {
  async function prettify(id: string) {
    const job = await jobs.claim(id);
    if (!job) return;

    try {
      const original = await photos.original(id);
      if (!isJpeg(original)) throw new Error("The original isn't a JPEG");
      await photos.savePrettified(id, await gemini.prettify(original));
    } catch (error) {
      console.error(`Prettify job ${id} failed:`, error);
      await jobs.fail(job);
      return;
    }
    await jobs.finish(job);
  }

  return async (event: QueueEvent) => {
    for (const { body } of event.Records) {
      const arrived: Partial<S3Event> = JSON.parse(body);
      // There are none in the test message S3 sends when it's first connected.
      for (const { s3 } of arrived.Records ?? []) {
        await prettify(s3.object.key.replace("originals/", ""));
      }
    }
  };
}

function isJpeg(photo: Uint8Array): boolean {
  return photo[0] === 0xff && photo[1] === 0xd8;
}

const ssm = new SSMClient();

async function geminiApiKey(): Promise<string> {
  const { Parameter } = await ssm.send(
    new GetParameterCommand({ Name: process.env.GEMINI_KEY_NAME, WithDecryption: true }),
  );
  return Parameter!.Value!;
}

export const handler = prettifyHandler(
  aws.jobs,
  aws.photos,
  new Gemini(geminiApiKey, process.env.GEMINI_MODEL!),
);
