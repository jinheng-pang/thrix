import { execFileSync } from "node:child_process";
import { setTimeout } from "node:timers/promises";

/** Runs Amazon's local copy of DynamoDB in Docker for as long as the tests take. */
export default async function setup() {
  let container: string;
  try {
    container = docker("run", "--detach", "--rm", "--publish", "127.0.0.1::8000", "amazon/dynamodb-local");
  } catch (error) {
    throw new Error("The tests need Docker. Is Docker Desktop running?", { cause: error });
  }
  const address = `http://${docker("port", container, "8000")}`;
  for (let tries = 0; !(await answers(address)); tries++) {
    if (tries === 300) throw new Error("The local DynamoDB didn't start within 30 seconds.");
    await setTimeout(100);
  }

  process.env.LOCAL_DYNAMODB = address;
  return () => void docker("stop", container);
}

function docker(...args: string[]): string {
  return execFileSync("docker", args, { encoding: "utf8" }).trim();
}

/** Any reply will do: it refuses a plain request, but only once it's running. */
async function answers(address: string): Promise<boolean> {
  return fetch(address).then(
    () => true,
    () => false,
  );
}
