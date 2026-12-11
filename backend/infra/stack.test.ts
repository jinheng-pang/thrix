import { App } from "aws-cdk-lib";
import { Match, Template } from "aws-cdk-lib/assertions";
import { describe, expect, test } from "vitest";
import { ThrixStack } from "./stack";

// Skip bundling the Lambda code: these tests only read the generated config.
const app = new App({ context: { "aws:cdk:bundling-stacks": [] } });
const stack = new ThrixStack(app, "TestStack");
const template = Template.fromStack(stack);

test("runs in Sydney", () => {
  expect(stack.region).toBe("ap-southeast-2");
});

describe("API", () => {
  test("every route except /health needs a signed-in account", () => {
    const routes = Object.values(template.findResources("AWS::ApiGatewayV2::Route"));
    const open = routes.filter((route) => route.Properties.AuthorizationType !== "JWT");

    expect(open.map((route) => route.Properties.RouteKey)).toEqual(["GET /health"]);
  });

  test("has GET /me", () => {
    template.hasResourceProperties("AWS::ApiGatewayV2::Route", { RouteKey: "GET /me" });
  });
});

describe("Accounts", () => {
  test("are on the Essentials plan, which email codes need", () => {
    template.hasResourceProperties("AWS::Cognito::UserPool", { UserPoolTier: "ESSENTIALS" });
  });

  test("can be created and signed in to with an emailed code", () => {
    template.hasResourceProperties("AWS::Cognito::UserPool", {
      AdminCreateUserConfig: { AllowAdminCreateUserOnly: false },
      UsernameAttributes: ["email"],
      AutoVerifiedAttributes: ["email"],
      Policies: { SignInPolicy: { AllowedFirstAuthFactors: Match.arrayWith(["EMAIL_OTP"]) } },
    });
    template.hasResourceProperties("AWS::Cognito::UserPoolClient", {
      ExplicitAuthFlows: ["ALLOW_USER_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"],
    });
  });

  test("treat Mia@ and mia@ as the same email", () => {
    template.hasResourceProperties("AWS::Cognito::UserPool", {
      UsernameConfiguration: { CaseSensitive: false },
    });
  });

  test("can't be reached with a password", () => {
    // Cognito can't turn passwords off, so any that gets set is replaced, both when an
    // email is confirmed and at sign-in, because a sign-in code can confirm an email too.
    template.hasResourceProperties("AWS::Cognito::UserPool", {
      LambdaConfig: { PostConfirmation: Match.anyValue(), PostAuthentication: Match.anyValue() },
      AccountRecoverySetting: { RecoveryMechanisms: [{ Name: "admin_only", Priority: 1 }] },
    });
  });

  test("don't get AWS's own sign-in page, which asks for a password", () => {
    template.hasResourceProperties("AWS::Cognito::UserPoolClient", {
      SupportedIdentityProviders: ["Google"],
    });
  });

  test("have as long as Cognito allows to enter a code", () => {
    template.hasResourceProperties("AWS::Cognito::UserPoolClient", { AuthSessionValidity: 15 });
  });

  test("get their codes from the sender address set at deploy", () => {
    template.hasParameter("SenderEmail", { Type: "String", Default: Match.absent() });
    template.hasResourceProperties("AWS::Cognito::UserPool", {
      EmailConfiguration: {
        EmailSendingAccount: "DEVELOPER",
        From: { "Fn::Join": ["", ["Thrix <", { Ref: "SenderEmail" }, ">"]] },
      },
    });
  });

  test("stay signed in for a year", () => {
    template.hasResourceProperties("AWS::Cognito::UserPoolClient", {
      RefreshTokenValidity: 525600,
      TokenValidityUnits: { RefreshToken: "minutes" },
    });
  });

  test("can sign in with Google, returning to the app", () => {
    template.hasResourceProperties("AWS::Cognito::UserPoolIdentityProvider", {
      ProviderType: "Google",
      AttributeMapping: { email: "email" },
    });
    template.hasResourceProperties("AWS::Cognito::UserPoolClient", {
      AllowedOAuthFlows: ["code"],
      CallbackURLs: ["com.thrix.app://signed-in"],
      GenerateSecret: false,
    });
  });

  test("keep Google's client secret in Secrets Manager, not the repo", () => {
    template.hasResourceProperties("AWS::Cognito::UserPoolIdentityProvider", {
      ProviderDetails: {
        client_secret: Match.stringLikeRegexp("^{{resolve:secretsmanager:"),
      },
    });
  });
});
