export type Reply = () => Response | Promise<Response>;

/** Answers requests to Gemini in place of Google, with `replies` in order, repeating the last. */
export class FakeGoogle {
  readonly requests: { url: string; body: any }[] = [];

  constructor(private readonly replies: Reply[]) {}

  readonly fetch = async (url: string | URL | Request, init?: RequestInit): Promise<Response> => {
    this.requests.push({ url: String(url), body: JSON.parse(init!.body as string) });
    return this.replies[Math.min(this.requests.length, this.replies.length) - 1]();
  };
}

export const prettified = new TextEncoder().encode("the prettified photo");

export const sendsPhoto: Reply = () =>
  Response.json({
    candidates: [
      {
        content: {
          role: "model",
          parts: [
            { inlineData: { mimeType: "image/png", data: Buffer.from(prettified).toString("base64") } },
          ],
        },
        finishReason: "STOP",
      },
    ],
  });

export const refusesPhoto: Reply = () =>
  Response.json({ promptFeedback: { blockReason: "PROHIBITED_CONTENT" } });

export const refusesResult: Reply = () =>
  Response.json({ candidates: [{ finishReason: "IMAGE_SAFETY" }] });

export const overloaded: Reply = () => googleError(503, "UNAVAILABLE");

export const tooManyRequests: Reply = () => googleError(429, "RESOURCE_EXHAUSTED");

export const badRequest: Reply = () => googleError(400, "INVALID_ARGUMENT");

export const unreachable: Reply = () => {
  throw new TypeError("fetch failed");
};

function googleError(code: number, status: string): Response {
  return Response.json({ error: { code, status, message: status } }, { status: code });
}

export const neverReplies: Reply = () => new Promise(() => {});
