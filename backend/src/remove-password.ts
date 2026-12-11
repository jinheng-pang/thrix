import { randomBytes } from "node:crypto";
import {
  AdminSetUserPasswordCommand,
  CognitoIdentityProviderClient,
} from "@aws-sdk/client-cognito-identity-provider";
import type { PostAuthenticationTriggerEvent, PostConfirmationTriggerEvent } from "aws-lambda";

const cognito = new CognitoIdentityProviderClient();

/**
 * Accounts have no passwords, but Cognito can't refuse one at sign-up. So someone
 * could register another person's email with a password they know, then wait for the
 * owner to confirm it. This swaps any password for a random one that nobody knows.
 *
 * It runs when an email is confirmed, and at every sign-in because entering a
 * sign-in code can confirm an email too. If it fails at sign-in, so does the sign-in.
 */
export async function handler(
  event: PostConfirmationTriggerEvent | PostAuthenticationTriggerEvent,
) {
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
