import { randomBytes } from "node:crypto";
import {
  AdminSetUserPasswordCommand,
  CognitoIdentityProviderClient,
} from "@aws-sdk/client-cognito-identity-provider";
import type { PostConfirmationTriggerEvent } from "aws-lambda";

const cognito = new CognitoIdentityProviderClient();

/**
 * Accounts have no passwords, but Cognito can't refuse one at sign-up. So someone
 * could register another person's email with a password they know, then wait for the
 * owner to confirm it. Once an email is confirmed, this swaps any password for a
 * random one that nobody knows.
 */
export async function handler(event: PostConfirmationTriggerEvent) {
  const fromGoogle = event.request.userAttributes["cognito:user_status"] === "EXTERNAL_PROVIDER";
  if (!fromGoogle) {
    await cognito.send(
      new AdminSetUserPasswordCommand({
        UserPoolId: event.userPoolId,
        Username: event.userName,
        // "Aa1!" meets Cognito's rules on character types.
        Password: `Aa1!${randomBytes(32).toString("base64url")}`,
        Permanent: true,
      }),
    );
  }
  return event;
}
