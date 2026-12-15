import {
  DeleteObjectsCommand,
  DeleteObjectTaggingCommand,
  GetObjectCommand,
  HeadObjectCommand,
  PutObjectTaggingCommand,
  type S3Client,
} from "@aws-sdk/client-s3";
import { createPresignedPost } from "@aws-sdk/s3-presigned-post";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import type { NewItem } from "./batch";

const MAX_BYTES = 10 * 1024 * 1024;

/**
 * Photos carry this tag until their batch is saved. stack.ts has S3 delete them
 * after a while if they still have it, so failed saves don't leave photos behind.
 */
const UNSAVED = { Key: "unsaved", Value: "yes" };

/** Each main photo is kept full size, and as a small copy for the collection's grid. */
type Copy = "full" | "small";

export interface PhotoCopy {
  photo: string;
  copy: Copy;
}

/** Every photo a batch needs, in the order the app picked them. */
export function copiesOf(items: Pick<NewItem, "mainPhoto" | "extraPhotos">[]): PhotoCopy[] {
  return items.flatMap((item) => [
    { photo: item.mainPhoto, copy: "full" as const },
    { photo: item.mainPhoto, copy: "small" as const },
    ...item.extraPhotos.map((photo) => ({ photo, copy: "full" as const })),
  ]);
}

/** Items' photos, kept in S3 apart from Prettify's. */
export class ItemPhotos {
  constructor(
    private readonly s3: S3Client,
    private readonly bucket: string,
  ) {}

  /** The ones that haven't been uploaded yet. */
  async missing(account: string, copies: PhotoCopy[]): Promise<PhotoCopy[]> {
    const arrived = await Promise.all(copies.map((copy) => this.has(account, copy)));
    return copies.filter((_, index) => !arrived[index]);
  }

  /** Takes off the unsaved tag, so S3 keeps them. */
  async keep(account: string, copies: PhotoCopy[]): Promise<void> {
    await Promise.all(
      copies.map((copy) =>
        this.s3.send(
          new DeleteObjectTaggingCommand({ Bucket: this.bucket, Key: photoKey(account, copy) }),
        ),
      ),
    );
  }

  /** Puts the unsaved tag back, so S3 clears them. */
  async release(account: string, copies: PhotoCopy[]): Promise<void> {
    await Promise.all(
      copies.map((copy) =>
        this.s3.send(
          new PutObjectTaggingCommand({
            Bucket: this.bucket,
            Key: photoKey(account, copy),
            Tagging: { TagSet: [UNSAVED] },
          }),
        ),
      ),
    );
  }

  /** Deletes them for good. */
  async remove(account: string, copies: PhotoCopy[]): Promise<void> {
    if (copies.length === 0) return;
    // S3 takes 1,000 at once. The most asked for is 686: 98 items deleted together, with 7 each.
    const { Errors } = await this.s3.send(
      new DeleteObjectsCommand({
        Bucket: this.bucket,
        Delete: { Objects: copies.map((copy) => ({ Key: photoKey(account, copy) })), Quiet: true },
      }),
    );
    if (Errors?.length) throw new Error(`Couldn't delete ${Errors.length} photos`, { cause: Errors });
  }

  /** Lets the app send one photo straight to S3, as a form post. */
  async uploadLink(account: string, copy: PhotoCopy) {
    return createPresignedPost(this.s3, {
      Bucket: this.bucket,
      Key: photoKey(account, copy),
      Fields: {
        "Content-Type": "image/jpeg",
        tagging: `<Tagging><TagSet><Tag><Key>${UNSAVED.Key}</Key><Value>${UNSAVED.Value}</Value></Tag></TagSet></Tagging>`,
      },
      Conditions: [["content-length-range", 1, MAX_BYTES]],
      Expires: 15 * 60,
    });
  }

  /** Lets the app download a main photo's small copy for the next hour. */
  async smallLink(account: string, photo: string): Promise<string> {
    return this.downloadLink(account, { photo, copy: "small" });
  }

  /** Lets the app download a photo full size for the next hour. */
  async fullLink(account: string, photo: string): Promise<string> {
    return this.downloadLink(account, { photo, copy: "full" });
  }

  private async downloadLink(account: string, copy: PhotoCopy): Promise<string> {
    const Key = photoKey(account, copy);
    return getSignedUrl(this.s3, new GetObjectCommand({ Bucket: this.bucket, Key }), {
      expiresIn: 60 * 60,
    });
  }

  private async has(account: string, copy: PhotoCopy): Promise<boolean> {
    try {
      await this.s3.send(new HeadObjectCommand({ Bucket: this.bucket, Key: photoKey(account, copy) }));
      return true;
    } catch (error) {
      if ((error as Error).name === "NotFound") return false;
      throw error;
    }
  }
}

/** Not under "originals/", which would start a Prettify. */
function photoKey(account: string, { photo, copy }: PhotoCopy): string {
  return `items/${account}/${photo}${copy === "small" ? "-small" : ""}`;
}
