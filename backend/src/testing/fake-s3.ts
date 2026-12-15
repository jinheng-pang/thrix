import {
  DeleteObjectsCommand,
  DeleteObjectTaggingCommand,
  GetObjectCommand,
  HeadObjectCommand,
  ListObjectsV2Command,
  NotFound,
  PutObjectCommand,
  PutObjectTaggingCommand,
  S3Client,
} from "@aws-sdk/client-s3";

/** S3, but the photos are kept in memory. Links are still made by the real code. */
export class FakeS3 extends S3Client {
  readonly photos = new Map<string, Uint8Array>();
  /** Each photo's tags, such as { unsaved: "yes" }. */
  readonly tags = new Map<string, Record<string, string>>();

  /** How many more requests to delete photos work before S3 goes down. */
  deletesLeft = Infinity;

  constructor() {
    super({
      region: "ap-southeast-2",
      credentials: { accessKeyId: "test", secretAccessKey: "test" },
    });
  }

  /** What S3 does with a form post to one of `createPresignedPost`'s links. */
  post(fields: Record<string, string>, photo: Uint8Array) {
    this.photos.set(fields.key, photo);
    const tags = [...(fields.tagging ?? "").matchAll(/<Key>(.*?)<\/Key><Value>(.*?)<\/Value>/g)];
    this.tags.set(fields.key, Object.fromEntries(tags.map(([, key, value]) => [key, value])));
  }

  override send = (async (command: unknown) => {
    if (command instanceof PutObjectCommand) {
      this.photos.set(command.input.Key!, new Uint8Array(command.input.Body as Uint8Array));
      return {};
    }
    if (command instanceof GetObjectCommand) {
      const photo = this.photos.get(command.input.Key!);
      if (!photo) throw new Error(`No photo at ${command.input.Key}`);
      return { Body: { transformToByteArray: async () => photo } };
    }
    if (command instanceof HeadObjectCommand) {
      const photo = this.photos.get(command.input.Key!);
      if (!photo) throw new NotFound({ message: "NotFound", $metadata: { httpStatusCode: 404 } });
      return { ContentLength: photo.length };
    }
    if (command instanceof PutObjectTaggingCommand) {
      const { Key, Tagging } = command.input;
      this.tags.set(Key!, Object.fromEntries(Tagging!.TagSet!.map(({ Key, Value }) => [Key, Value])));
      return {};
    }
    if (command instanceof DeleteObjectTaggingCommand) {
      this.tags.set(command.input.Key!, {});
      return {};
    }
    if (command instanceof DeleteObjectsCommand) {
      if (this.deletesLeft-- <= 0) throw new Error("S3 is down");
      if (command.input.Delete!.Objects!.length > 1000) throw new Error("S3 takes 1,000 keys at once");
      for (const { Key } of command.input.Delete!.Objects!) {
        this.photos.delete(Key!);
        this.tags.delete(Key!);
      }
      return { Deleted: command.input.Delete!.Objects };
    }
    if (command instanceof ListObjectsV2Command) {
      // Like S3: up to 1,000 keys a page, in order, and a token for the next page.
      const keys = [...this.photos.keys()].sort();
      const start = Number(command.input.ContinuationToken ?? 0);
      const page = keys.slice(start, start + 1000);
      const more = start + 1000 < keys.length;
      return {
        Contents: page.map((Key) => ({ Key })),
        NextContinuationToken: more ? String(start + 1000) : undefined,
      };
    }
    throw new Error("FakeS3 doesn't know this command");
  }) as S3Client["send"];
}
