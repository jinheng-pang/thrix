import { setTimeout } from "node:timers/promises";
import { ApiError, GoogleGenAI } from "@google/genai";
import type { Photo } from "./photos";
import { prompt } from "./prompt";

/** Google usually takes about 16 seconds. All 3 tries must fit in the function's 5 minutes. */
const TIMEOUT = 80_000;

/** Google answered, but without a photo. */
class RefusedError extends Error {}

/** Google's AI, which does the prettifying. */
export class Gemini {
  constructor(
    private readonly apiKey: () => Promise<string>,
    private readonly model: string,
    private readonly fetch = globalThis.fetch,
    /** How long to wait before each new try, in milliseconds. */
    private readonly pauses = [5_000, 20_000],
  ) {}

  /** Tries again after temporary errors, up to 3 times in total. */
  async prettify(original: Uint8Array): Promise<Photo> {
    for (const pause of this.pauses) {
      try {
        return await this.tryOnce(original);
      } catch (error) {
        if (!isTemporary(error)) throw error;
        await setTimeout(pause);
      }
    }
    return this.tryOnce(original);
  }

  private async tryOnce(original: Uint8Array): Promise<Photo> {
    const google = new GoogleGenAI({
      apiKey: await this.apiKey(),
      httpOptions: { fetch: this.fetch, timeout: TIMEOUT },
    });
    const reply = await google.models.generateContent({
      model: this.model,
      contents: [
        {
          role: "user",
          parts: [
            { inlineData: { mimeType: "image/jpeg", data: Buffer.from(original).toString("base64") } },
            { text: prompt },
          ],
        },
      ],
      config: {
        responseModalities: ["IMAGE"],
        imageConfig: { aspectRatio: "4:5", imageSize: "1K" },
      },
    });
    const [candidate] = reply.candidates ?? [];
    // Skips any drafts the model made while thinking.
    const image = candidate?.content?.parts?.findLast((part) => part.inlineData && !part.thought);
    if (!image?.inlineData?.data) {
      const reason = reply.promptFeedback?.blockReason ?? candidate?.finishReason;
      throw new RefusedError(`Google sent no photo back: ${reason}`);
    }
    return {
      data: Buffer.from(image.inlineData.data, "base64"),
      type: image.inlineData.mimeType ?? "image/png",
    };
  }
}

function isTemporary(error: unknown): boolean {
  if (error instanceof RefusedError) return false;
  if (error instanceof ApiError) return error.status >= 500 || [408, 429].includes(error.status);
  // Anything else is a problem reaching Google, such as a timeout.
  return true;
}
