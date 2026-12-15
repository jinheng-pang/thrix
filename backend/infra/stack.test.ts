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

  test("prints its address at deploy, for the app", () => {
    const [api] = Object.keys(template.findResources("AWS::ApiGatewayV2::Api"));
    template.hasOutput("ApiUrl", {
      Value: { "Fn::GetAtt": [api, "ApiEndpoint"] },
    });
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

describe("Prettify", () => {
  test("has its two routes", () => {
    template.hasResourceProperties("AWS::ApiGatewayV2::Route", { RouteKey: "POST /prettify" });
    template.hasResourceProperties("AWS::ApiGatewayV2::Route", { RouteKey: "GET /prettify/{id}" });
  });

  test("keeps photos where the public can't read them", () => {
    template.hasResourceProperties("AWS::S3::Bucket", {
      PublicAccessBlockConfiguration: {
        BlockPublicAcls: true,
        BlockPublicPolicy: true,
        IgnorePublicAcls: true,
        RestrictPublicBuckets: true,
      },
    });
  });

  test("keeps photos and jobs even if the stack is deleted", () => {
    template.allResources("AWS::S3::Bucket", { DeletionPolicy: "Retain" });
    template.allResources("AWS::DynamoDB::Table", { DeletionPolicy: "Retain" });
  });

  test("starts when an original arrives, but not when a result is saved", () => {
    template.hasResourceProperties("Custom::S3BucketNotifications", {
      NotificationConfiguration: {
        QueueConfigurations: [
          {
            Events: ["s3:ObjectCreated:*"],
            Filter: { Key: { FilterRules: [{ Name: "prefix", Value: "originals/" }] } },
          },
        ],
      },
    });
  });

  test("gives up on a queue message after 3 tries", () => {
    template.hasResourceProperties("AWS::SQS::Queue", {
      RedrivePolicy: { maxReceiveCount: 3 },
    });
  });

  test("allows 20 a month per account and 100 a day in total", () => {
    template.hasResourceProperties("AWS::Lambda::Function", {
      Environment: { Variables: { MONTH_CAP: "20", DAY_CAP: "100" } },
    });
  });

  test("uses Nano Banana 3", () => {
    template.hasResourceProperties("AWS::Lambda::Function", {
      Environment: { Variables: { GEMINI_MODEL: "gemini-nano-banana-3" } },
    });
  });

  test("looks for jobs that have taken too long every 5 minutes", () => {
    template.hasResourceProperties("AWS::Events::Rule", { ScheduleExpression: "rate(5 minutes)" });
    template.hasResourceProperties("AWS::DynamoDB::Table", {
      GlobalSecondaryIndexes: [
        {
          IndexName: "unfinished",
          KeySchema: [
            { AttributeName: "unfinished", KeyType: "HASH" },
            { AttributeName: "deadline", KeyType: "RANGE" },
          ],
        },
      ],
    });
  });
});

describe("Items", () => {
  test("and their hauls have their nine routes", () => {
    for (const route of [
      "POST /items/batches/{batch}/uploads",
      "PUT /items/batches/{batch}",
      "GET /items",
      "GET /items/{id}",
      "POST /items/{id}/uploads",
      "PUT /items/{id}",
      "DELETE /items/{id}",
      "PUT /hauls/{id}",
      "DELETE /hauls/{id}",
    ]) {
      template.hasResourceProperties("AWS::ApiGatewayV2::Route", { RouteKey: route });
    }
  });

  test("are kept by account, with 35 days of backups", () => {
    template.hasResourceProperties("AWS::DynamoDB::Table", {
      KeySchema: [
        { AttributeName: "account", KeyType: "HASH" },
        { AttributeName: "sk", KeyType: "RANGE" },
      ],
      PointInTimeRecoverySpecification: { PointInTimeRecoveryEnabled: true },
    });
  });

  test("have photos from failed saves cleared after 2 days", () => {
    template.hasResourceProperties("AWS::S3::Bucket", {
      LifecycleConfiguration: {
        Rules: [
          {
            Prefix: "items/",
            TagFilters: [{ Key: "unsaved", Value: "yes" }],
            ExpirationInDays: 2,
            Status: "Enabled",
          },
        ],
      },
    });
  });

  test("allows 100 a day per account", () => {
    template.hasResourceProperties("AWS::Lambda::Function", {
      Environment: { Variables: { DAILY_ITEM_CAP: "100" } },
    });
  });
});
