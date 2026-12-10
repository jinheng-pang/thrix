import type { APIGatewayProxyStructuredResultV2 } from "aws-lambda";

/** The part of API Gateway's event we read. It has already checked the token. */
interface SignedInEvent {
  requestContext: { authorizer: { jwt: { claims: { sub: string } } } };
}

export async function handler(event: SignedInEvent): Promise<APIGatewayProxyStructuredResultV2> {
  return {
    statusCode: 200,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ accountId: event.requestContext.authorizer.jwt.claims.sub }),
  };
}
