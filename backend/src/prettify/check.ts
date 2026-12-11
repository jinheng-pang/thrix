import { accountId, json, type SignedInEvent } from "../http";
import * as aws from "./aws";
import type { Jobs } from "./jobs";
import type { Photos } from "./photos";

/** GET /prettify/{id} */
export function checkHandler(jobs: Jobs, photos: Photos) {
  return async (event: SignedInEvent & { pathParameters: { id: string } }) => {
    const job = await jobs.find(event.pathParameters.id);
    if (job?.account !== accountId(event)) return json(404, { error: "No such job" });

    if (job.status === "done") {
      return json(200, { status: job.status, photo: await photos.prettifiedLink(job.id) });
    }
    return json(200, { status: job.status });
  };
}

export const handler = checkHandler(aws.jobs, aws.photos);
