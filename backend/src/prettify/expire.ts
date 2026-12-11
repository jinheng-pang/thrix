import * as aws from "./aws";
import type { Jobs } from "./jobs";

/** Runs on a schedule, so no job stays unfinished forever. */
export function expireHandler(jobs: Jobs) {
  return () => jobs.expire();
}

export const handler = expireHandler(aws.jobs);
