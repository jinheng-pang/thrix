import { join } from "node:path";
import { CfnOutput, CfnParameter, Duration, SecretValue, Stack } from "aws-cdk-lib";
import { HttpApi, HttpMethod, HttpNoneAuthorizer } from "aws-cdk-lib/aws-apigatewayv2";
import { HttpUserPoolAuthorizer } from "aws-cdk-lib/aws-apigatewayv2-authorizers";
import { HttpLambdaIntegration } from "aws-cdk-lib/aws-apigatewayv2-integrations";
import {
  AccountRecovery,
  type CfnUserPool,
  FeaturePlan,
  OAuthScope,
  ProviderAttribute,
  UserPool,
  UserPoolClient,
  UserPoolClientIdentityProvider,
  UserPoolIdentityProviderGoogle,
} from "aws-cdk-lib/aws-cognito";
import { Policy, PolicyStatement } from "aws-cdk-lib/aws-iam";
import { Runtime } from "aws-cdk-lib/aws-lambda";
import { NodejsFunction, type NodejsFunctionProps } from "aws-cdk-lib/aws-lambda-nodejs";
import type { Construct } from "constructs";

export class ThrixStack extends Stack {
  constructor(scope: Construct, id: string) {
    super(scope, id, { env: { region: "ap-southeast-2" } });

    const { pool, client } = this.accounts();

    // Routes need a signed-in account unless they opt out.
    const api = new HttpApi(this, "Api", {
      defaultAuthorizer: new HttpUserPoolAuthorizer("SignedIn", pool, {
        userPoolClients: [client],
      }),
    });
    api.addRoutes({
      path: "/health",
      methods: [HttpMethod.GET],
      integration: new HttpLambdaIntegration("HealthIntegration", this.handler("Health")),
      authorizer: new HttpNoneAuthorizer(),
    });
    api.addRoutes({
      path: "/me",
      methods: [HttpMethod.GET],
      integration: new HttpLambdaIntegration("MeIntegration", this.handler("Me")),
    });
  }

  /** Where people sign up and sign in, with Google or an emailed code. */
  private accounts(): { pool: UserPool; client: UserPoolClient } {
    const senderEmail = new CfnParameter(this, "SenderEmail", {
      description: "The address sign-in codes are sent from.",
    });
    const senderIdentity = new CfnParameter(this, "SenderIdentity", {
      description: "What's verified in SES: the sender address itself, or its whole domain.",
    });
    const googleClientId = new CfnParameter(this, "GoogleClientId", {
      description: "The client ID of the Google sign-in key.",
    });

    const removePassword = this.handler("RemovePassword", "remove-password", {
      // Cognito waits 5 seconds. More memory also means a faster start.
      timeout: Duration.seconds(5),
      memorySize: 256,
    });
    const pool = new UserPool(this, "Accounts", {
      featurePlan: FeaturePlan.ESSENTIALS,
      selfSignUpEnabled: true,
      signInAliases: { email: true },
      signInCaseSensitive: false,
      autoVerify: { email: true },
      // Mutable because Google sends the email again at every sign-in.
      standardAttributes: { email: { required: true, mutable: true } },
      // Cognito insists on allowing passwords here; RemovePassword makes them useless.
      signInPolicy: { allowedFirstAuthFactors: { password: true, emailOtp: true } },
      accountRecovery: AccountRecovery.NONE,
      lambdaTriggers: { postConfirmation: removePassword, postAuthentication: removePassword },
    });
    // A separate policy, because the function's own one would depend on the pool in a loop.
    new Policy(this, "RemovePasswordPolicy", {
      roles: [removePassword.role!],
      statements: [
        new PolicyStatement({
          actions: ["cognito-idp:AdminSetUserPassword"],
          resources: [pool.userPoolArn],
        }),
      ],
    });
    // Set directly because UserPoolEmail.withSES can't take deploy-time parameters.
    (pool.node.defaultChild as CfnUserPool).emailConfiguration = {
      emailSendingAccount: "DEVELOPER",
      from: `Thrix <${senderEmail.valueAsString}>`,
      sourceArn: this.formatArn({
        service: "ses",
        resource: "identity",
        resourceName: senderIdentity.valueAsString,
      }),
    };

    // Google sends people here, and this sends them back to the app.
    pool.addDomain("SignInDomain", { cognitoDomain: { domainPrefix: "thrix-app" } });
    const google = new UserPoolIdentityProviderGoogle(this, "Google", {
      userPool: pool,
      clientId: googleClientId.valueAsString,
      clientSecretValue: SecretValue.secretsManager("thrix/google-client-secret"),
      scopes: ["openid", "email"],
      attributeMapping: { email: ProviderAttribute.GOOGLE_EMAIL },
    });

    const client = pool.addClient("App", {
      generateSecret: false,
      authFlows: { user: true },
      refreshTokenValidity: Duration.days(365),
      // How long there is to enter a code. 15 minutes is the most Cognito allows.
      authSessionValidity: Duration.minutes(15),
      // Leaves out Cognito, whose own web page asks for a password. Email codes still work.
      supportedIdentityProviders: [UserPoolClientIdentityProvider.GOOGLE],
      oAuth: {
        flows: { authorizationCodeGrant: true },
        scopes: [OAuthScope.OPENID, OAuthScope.EMAIL],
        callbackUrls: ["com.thrix.app://signed-in"],
      },
    });
    client.node.addDependency(google);

    // Goes in the app's CognitoConfig.swift.
    new CfnOutput(this, "ClientId", { value: client.userPoolClientId });
    return { pool, client };
  }

  /** A Lambda function for the handler in `src`, e.g. "Me" runs `src/me.ts`. */
  private handler(
    id: string,
    file = id.toLowerCase(),
    options?: NodejsFunctionProps,
  ): NodejsFunction {
    return new NodejsFunction(this, id, {
      entry: join(import.meta.dirname, `../src/${file}.ts`),
      runtime: Runtime.NODEJS_26_X,
      ...options,
    });
  }
}
