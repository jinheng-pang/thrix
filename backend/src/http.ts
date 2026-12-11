import type { APIGatewayProxyStructuredResultV2 } from "aws-lambda";

/** The part of API Gateway's event that says who's signed in. It has already checked the token. */
export interface SignedInEvent {
  requestContext: { authorizer: { jwt: { claims: { sub: string } } } };
}

export function accountId(event: SignedInEvent): string {
  return event.requestContext.authorizer.jwt.claims.sub;
}

export function json(statusCode: number, body: object): APIGatewayProxyStructuredResultV2 {
  return { statusCode, headers: { "content-type": "application/json" }, body: JSON.stringify(body) };
}
