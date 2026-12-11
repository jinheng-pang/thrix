import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import type { Cap, Jobs } from "./jobs";
import type { Photos } from "./photos";

/** POST /prettify */
export function startHandler(jobs: Jobs, photos: Photos, caps: Record<Cap, number>) {
  return async (event: SignedInEvent) => {
    const job = await jobs.start(accountId(event), caps);
    if ("reached" in job) {
      return json(429, { error: "Prettify cap reached", cap: job.reached });
    }
    return json(201, { id: job.id, upload: await photos.uploadLink(job.id) });
  };
}

export const handler = startHandler(aws.jobs, aws.photos, {
  month: Number(process.env.MONTH_CAP),
  day: Number(process.env.DAY_CAP),
});
