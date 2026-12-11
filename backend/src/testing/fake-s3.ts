import { GetObjectCommand, PutObjectCommand, S3Client } from "@aws-sdk/client-s3";

/** S3, but the photos are kept in memory. Links are still made by the real code. */
export class FakeS3 extends S3Client {
  readonly photos = new Map<string, Uint8Array>();

  constructor() {
    super({
      region: "ap-southeast-2",
      credentials: { accessKeyId: "test", secretAccessKey: "test" },
    });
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
    throw new Error("FakeS3 doesn't know this command");
  }) as S3Client["send"];
}
