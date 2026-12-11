import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import {
  badRequest,
  neverReplies,
  overloaded,
  prettified,
  refusesPhoto,
  refusesResult,
  sendsPhoto,
  tooManyRequests,
  unreachable,
} from "../testing/fake-google";
import { jpeg, prettifyEndpoint } from "../testing/prettify";

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-12-11T10:00:00Z") });
  vi.spyOn(console, "error").mockImplementation(() => {});
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe("Starting a job", () => {
  test("returns a job ID and an upload link", async () => {
    const endpoint = await prettifyEndpoint();

    const response = await endpoint.start();

    expect(response).toMatchObject({
      httpStatus: 201,
      id: expect.any(String),
      upload: { url: expect.stringMatching(/^https:/) },
    });
  });

  test("gives a link that only takes JPEGs up to 10 MB", async () => {
    const endpoint = await prettifyEndpoint();

    const { upload } = await endpoint.start();

    expect(upload.fields["Content-Type"]).toBe("image/jpeg");
    const policy = JSON.parse(Buffer.from(upload.fields.Policy, "base64").toString());
    expect(policy.conditions).toContainEqual({ "Content-Type": "image/jpeg" });
    expect(policy.conditions).toContainEqual(["content-length-range", 1, 10485760]);
  });
});

describe("Checking a job", () => {
  test("says it's waiting until the photo arrives", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    expect(await endpoint.check(id)).toEqual({ httpStatus: 200, status: "waiting" });
  });

  test("someone else's job looks the same as one that doesn't exist", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start("mia");

    const someoneElses = await endpoint.check(id, "leo");
    const missing = await endpoint.check("no-such-job", "leo");

    expect(someoneElses.httpStatus).toBe(404);
    expect(missing).toEqual(someoneElses);
  });
});

describe("Prettifying", () => {
  test("ends with a temporary link to the prettified photo", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    await endpoint.upload(id);

    const { status, photo } = await endpoint.check(id);
    expect(status).toBe("done");
    expect(photo).toContain("X-Amz-Expires=3600");
    const key = new URL(photo).pathname.slice(1);
    expect(endpoint.photos.get(key)).toEqual(prettified);
  });

  test("keeps the original", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    await endpoint.upload(id, jpeg);

    expect(endpoint.photos.get(`originals/${id}`)).toEqual(jpeg);
    expect(endpoint.photos.size).toBe(2);
  });

  test("asks the chosen model for a 4:5, 1K edit of the original", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    await endpoint.upload(id, jpeg);

    const [{ url, body }] = endpoint.google.requests;
    expect(url).toContain("/models/test-model:generateContent");
    expect(body.generationConfig.imageConfig).toEqual({ aspectRatio: "4:5", imageSize: "1K" });
    expect(body.contents[0].parts).toEqual([
      { inlineData: { mimeType: "image/jpeg", data: "/9j/4A==" } },
      { text: expect.stringContaining("Keep the garment's exact colour") },
    ]);
  });
});

describe("Prettify caps", () => {
  test("each account gets so many a month", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 2, day: 100 } });

    expect((await endpoint.start("mia")).httpStatus).toBe(201);
    expect((await endpoint.start("mia")).httpStatus).toBe(201);
    expect(await endpoint.start("mia")).toMatchObject({ httpStatus: 429, cap: "month" });
    expect((await endpoint.start("leo")).httpStatus).toBe(201);
  });

  test("everyone shares so many a day", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 20, day: 2 } });

    expect((await endpoint.start("mia")).httpStatus).toBe(201);
    expect((await endpoint.start("leo")).httpStatus).toBe(201);
    expect(await endpoint.start("ana")).toMatchObject({ httpStatus: 429, cap: "day" });
  });

  test("being refused by one cap doesn't use up the other", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 1, day: 2 } });

    await endpoint.start("mia");
    await endpoint.start("mia");
    await endpoint.start("mia");

    expect((await endpoint.start("leo")).httpStatus).toBe(201);
  });

  test("the monthly one resets at midnight UTC on the 1st", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 1, day: 100 } });

    vi.setSystemTime("2026-12-01T00:00:00Z");
    await endpoint.start();
    vi.setSystemTime("2026-12-31T23:59:59Z");
    expect((await endpoint.start()).httpStatus).toBe(429);
    vi.setSystemTime("2027-01-01T00:00:00Z");
    expect((await endpoint.start()).httpStatus).toBe(201);
  });

  test("the daily one resets at midnight UTC", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 20, day: 1 } });

    vi.setSystemTime("2026-12-11T00:00:00Z");
    await endpoint.start();
    vi.setSystemTime("2026-12-11T23:59:59Z");
    expect((await endpoint.start()).httpStatus).toBe(429);
    vi.setSystemTime("2026-12-12T00:00:00Z");
    expect((await endpoint.start()).httpStatus).toBe(201);
  });

  test("requests made at the same moment can't get past one", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 5, day: 100 } });

    const responses = await Promise.all(Array.from({ length: 15 }, () => endpoint.start()));

    const started = responses.filter(({ httpStatus }) => httpStatus === 201);
    const refused = responses.filter(({ httpStatus }) => httpStatus === 429);
    expect(started).toHaveLength(5);
    expect(refused).toHaveLength(10);
  });
});

describe("When Google refuses the photo", () => {
  test.each([
    ["before making anything", refusesPhoto],
    ["after seeing the result", refusesResult],
    ["as a bad request", badRequest],
  ])("the job fails straight away: %s", async (_, refusal) => {
    const endpoint = await prettifyEndpoint({ google: [refusal] });
    const { id } = await endpoint.start();

    await endpoint.upload(id);

    expect(await endpoint.check(id)).toEqual({ httpStatus: 200, status: "failed" });
    expect(endpoint.google.requests).toHaveLength(1);
  });
});

describe("When Google has a temporary error", () => {
  test.each([
    ["overloaded", overloaded],
    ["too many requests", tooManyRequests],
    ["unreachable", unreachable],
  ])("it's tried again: %s", async (_, error) => {
    const endpoint = await prettifyEndpoint({ google: [error, error, sendsPhoto] });
    const { id } = await endpoint.start();

    await endpoint.upload(id);

    expect((await endpoint.check(id)).status).toBe("done");
  });

  test("the job fails after 3 tries", async () => {
    const endpoint = await prettifyEndpoint({ google: [overloaded] });
    const { id } = await endpoint.start();

    await endpoint.upload(id);

    expect((await endpoint.check(id)).status).toBe("failed");
    expect(endpoint.google.requests).toHaveLength(3);
  });
});

describe("A failed job", () => {
  test("gives its use back", async () => {
    const endpoint = await prettifyEndpoint({
      google: [refusesPhoto],
      caps: { month: 1, day: 1 },
    });
    const { id } = await endpoint.start();
    await endpoint.upload(id);

    expect((await endpoint.start()).httpStatus).toBe(201);
    expect((await endpoint.start()).httpStatus).toBe(429);
  });

  test("gives it back to the day and month it came from", async () => {
    const endpoint = await prettifyEndpoint({
      google: [refusesPhoto],
      caps: { month: 1, day: 1 },
    });
    vi.setSystemTime("2026-12-31T23:59:59Z");
    const { id } = await endpoint.start();
    vi.setSystemTime("2027-01-01T00:00:00Z");
    await endpoint.start();

    await endpoint.upload(id);

    expect((await endpoint.start()).httpStatus).toBe(429);
  });
});

describe("The queue", () => {
  test("delivering a message twice doesn't pay for a second edit", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    await endpoint.upload(id);
    await endpoint.announce(id);

    expect(endpoint.google.requests).toHaveLength(1);
  });

  test("delivering it twice at the same moment doesn't either", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    await Promise.all([endpoint.upload(id), endpoint.upload(id)]);

    expect(endpoint.google.requests).toHaveLength(1);
    expect((await endpoint.check(id)).status).toBe("done");
  });

  test("uploading again after a failure doesn't restart the job", async () => {
    const endpoint = await prettifyEndpoint({ google: [refusesPhoto, sendsPhoto] });
    const { id } = await endpoint.start();

    await endpoint.upload(id);
    await endpoint.upload(id);

    expect((await endpoint.check(id)).status).toBe("failed");
    expect(endpoint.google.requests).toHaveLength(1);
  });

  test("ignores the test message S3 sends when it's connected", async () => {
    const endpoint = await prettifyEndpoint();

    await endpoint.testMessage();

    expect(endpoint.google.requests).toHaveLength(0);
  });
});

test("a photo that isn't really a JPEG fails without asking Google", async () => {
  const endpoint = await prettifyEndpoint();
  const { id } = await endpoint.start();

  await endpoint.upload(id, new TextEncoder().encode("not a photo"));

  expect((await endpoint.check(id)).status).toBe("failed");
  expect(endpoint.google.requests).toHaveLength(0);
});

describe("A job that takes too long", () => {
  test("fails and gives its use back if the photo never arrives", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 1, day: 100 } });
    const { id } = await endpoint.start();

    vi.setSystemTime("2026-12-11T11:00:01Z");
    await endpoint.expire();

    expect((await endpoint.check(id)).status).toBe("failed");
    expect((await endpoint.start()).httpStatus).toBe(201);
  });

  test("is given an hour for the photo to arrive", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();

    vi.setSystemTime("2026-12-11T10:59:59Z");
    await endpoint.expire();

    expect((await endpoint.check(id)).status).toBe("waiting");
  });

  test("doesn't start if the photo arrives after that", async () => {
    const endpoint = await prettifyEndpoint();
    const { id } = await endpoint.start();
    vi.setSystemTime("2026-12-11T11:00:01Z");
    await endpoint.expire();

    await endpoint.upload(id);

    expect((await endpoint.check(id)).status).toBe("failed");
    expect(endpoint.google.requests).toHaveLength(0);
  });

  test("fails and gives its use back if the work never ends", async () => {
    const endpoint = await prettifyEndpoint({
      google: [neverReplies],
      caps: { month: 1, day: 100 },
    });
    const { id } = await endpoint.start();
    void endpoint.upload(id);
    await vi.waitFor(() => expect(endpoint.google.requests).toHaveLength(1));
    expect((await endpoint.check(id)).status).toBe("working");

    vi.setSystemTime("2026-12-11T10:10:01Z");
    await endpoint.expire();

    expect((await endpoint.check(id)).status).toBe("failed");
    expect((await endpoint.start()).httpStatus).toBe(201);
  });

  test("gets 10 minutes to work, however late the photo arrived", async () => {
    const endpoint = await prettifyEndpoint({ google: [neverReplies] });
    const { id } = await endpoint.start();
    vi.setSystemTime("2026-12-11T10:55:00Z");
    void endpoint.upload(id);
    await vi.waitFor(() => expect(endpoint.google.requests).toHaveLength(1));

    vi.setSystemTime("2026-12-11T11:04:59Z");
    await endpoint.expire();

    expect((await endpoint.check(id)).status).toBe("working");
  });

  test("only gives its use back once", async () => {
    const endpoint = await prettifyEndpoint({ caps: { month: 2, day: 100 } });
    await endpoint.start();
    vi.setSystemTime("2026-12-11T10:30:00Z");
    await endpoint.start();

    vi.setSystemTime("2026-12-11T11:00:01Z");
    await Promise.all([endpoint.expire(), endpoint.expire()]);
    await endpoint.expire();

    expect((await endpoint.start()).httpStatus).toBe(201);
    expect((await endpoint.start()).httpStatus).toBe(429);
  });
});

test("finished jobs are left alone, however old", async () => {
  const endpoint = await prettifyEndpoint();
  const { id } = await endpoint.start();
  await endpoint.upload(id);

  vi.setSystemTime("2027-12-11T10:00:00Z");
  await endpoint.expire();

  expect((await endpoint.check(id)).status).toBe("done");
});
