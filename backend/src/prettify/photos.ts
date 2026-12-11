import { GetObjectCommand, PutObjectCommand, type S3Client } from "@aws-sdk/client-s3";
import { createPresignedPost } from "@aws-sdk/s3-presigned-post";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";

export interface Photo {
  data: Uint8Array;
  /** Such as "image/png". */
  type: string;
}

const MAX_BYTES = 10 * 1024 * 1024;

/** Originals and prettified photos, kept in S3. */
export class Photos {
  constructor(
    private readonly s3: S3Client,
    private readonly bucket: string,
  ) {}

  /** Lets the app send a job's original straight to S3, as a form post. */
  async uploadLink(id: string): Promise<{ url: string; fields: Record<string, string> }> {
    return createPresignedPost(this.s3, {
      Bucket: this.bucket,
      Key: originalKey(id),
      Fields: { "Content-Type": "image/jpeg" },
      Conditions: [["content-length-range", 1, MAX_BYTES]],
      Expires: 15 * 60,
    });
  }

  /** The job whose original is kept under this key. */
  jobId(key: string): string {
    return key.slice(originalKey("").length);
  }

  async original(id: string): Promise<Uint8Array> {
    const { Body } = await this.s3.send(
      new GetObjectCommand({ Bucket: this.bucket, Key: originalKey(id) }),
    );
    return Body!.transformToByteArray();
  }

  async savePrettified(id: string, photo: Photo): Promise<void> {
    await this.s3.send(
      new PutObjectCommand({
        Bucket: this.bucket,
        Key: `prettified/${id}`,
        Body: photo.data,
        ContentType: photo.type,
      }),
    );
  }

  /** Lets the app download a prettified photo for the next hour. */
  async prettifiedLink(id: string): Promise<string> {
    const command = new GetObjectCommand({ Bucket: this.bucket, Key: `prettified/${id}` });
    return getSignedUrl(this.s3, command, { expiresIn: 60 * 60 });
  }
}

/** stack.ts watches for uploads that start with "originals/". */
function originalKey(id: string): string {
  return `originals/${id}`;
}
