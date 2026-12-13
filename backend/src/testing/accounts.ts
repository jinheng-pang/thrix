/** The part of a request that API Gateway adds once it has checked who's signed in. */
export function signedIn(account: string) {
  return { requestContext: { authorizer: { jwt: { claims: { sub: account } } } } };
}
