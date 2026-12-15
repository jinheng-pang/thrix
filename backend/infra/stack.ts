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
import { AttributeType, BillingMode, Table } from "aws-cdk-lib/aws-dynamodb";
import { Rule, Schedule } from "aws-cdk-lib/aws-events";
import { LambdaFunction } from "aws-cdk-lib/aws-events-targets";
import { Policy, PolicyStatement } from "aws-cdk-lib/aws-iam";
import { Runtime } from "aws-cdk-lib/aws-lambda";
import { SqsEventSource } from "aws-cdk-lib/aws-lambda-event-sources";
import { NodejsFunction, type NodejsFunctionProps } from "aws-cdk-lib/aws-lambda-nodejs";
import { BlockPublicAccess, Bucket, EventType } from "aws-cdk-lib/aws-s3";
import { SqsDestination } from "aws-cdk-lib/aws-s3-notifications";
import { Queue } from "aws-cdk-lib/aws-sqs";
import { StringParameter } from "aws-cdk-lib/aws-ssm";
import type { Construct } from "constructs";

/** Caps count in UTC: one account's month, and everyone's day. */
const PRETTIFY = { model: "gemini-nano-banana-3", monthCap: 20, dayCap: 100 };

/** The most items one account can log in a UTC day. */
const ITEMS = { dailyCap: 100 };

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

    // The address the app's Backend calls.
    new CfnOutput(this, "ApiUrl", { value: api.apiEndpoint });

    // Prettify's photos and items' photos, under different prefixes.
    const photos = new Bucket(this, "Photos", {
      blockPublicAccess: BlockPublicAccess.BLOCK_ALL,
      enforceSSL: true,
      lifecycleRules: [
        {
          // Item photos are tagged like this until their batch is saved (src/items/photos.ts).
          prefix: "items/",
          tagFilters: { unsaved: "yes" },
          expiration: Duration.days(2),
        },
      ],
    });
    this.prettify(api, photos);
    this.items(api, photos);
  }

  /** Prettifies photos with Gemini, in the background because it's slow. */
  private prettify(api: HttpApi, photos: Bucket) {
    const jobs = new Table(this, "PrettifyJobs", {
      partitionKey: { name: "id", type: AttributeType.STRING },
      billingMode: BillingMode.PAY_PER_REQUEST,
    });
    jobs.addGlobalSecondaryIndex({
      indexName: "unfinished",
      partitionKey: { name: "unfinished", type: AttributeType.STRING },
      sortKey: { name: "deadline", type: AttributeType.STRING },
    });
    const uses = new Table(this, "PrettifyUses", {
      partitionKey: { name: "id", type: AttributeType.STRING },
      billingMode: BillingMode.PAY_PER_REQUEST,
    });
    const places = {
      JOBS_TABLE: jobs.tableName,
      USES_TABLE: uses.tableName,
      PHOTOS_BUCKET: photos.bucketName,
    };

    const start = this.handler("StartPrettify", "prettify/start", {
      environment: {
        ...places,
        MONTH_CAP: String(PRETTIFY.monthCap),
        DAY_CAP: String(PRETTIFY.dayCap),
      },
      // Leaves time to try again when several people start at once.
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    jobs.grantWriteData(start);
    uses.grantWriteData(start);
    photos.grantPut(start, "originals/*");
    api.addRoutes({
      path: "/prettify",
      methods: [HttpMethod.POST],
      integration: new HttpLambdaIntegration("StartPrettifyIntegration", start),
    });

    const check = this.handler("CheckPrettify", "prettify/check", {
      environment: places,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    jobs.grantReadData(check);
    photos.grantRead(check, "prettified/*");
    api.addRoutes({
      path: "/prettify/{id}",
      methods: [HttpMethod.GET],
      integration: new HttpLambdaIntegration("CheckPrettifyIntegration", check),
    });

    const geminiKey = StringParameter.fromSecureStringParameterAttributes(this, "GeminiKey", {
      parameterName: "/thrix/gemini-api-key",
    });
    const prettify = this.handler("Prettify", "prettify/prettify", {
      environment: {
        ...places,
        GEMINI_MODEL: PRETTIFY.model,
        GEMINI_KEY_NAME: geminiKey.parameterName,
      },
      // Three tries of up to 80 seconds each, and the waits between them. If this goes up,
      // so must the queue's timeout below and the working limit in jobs.ts.
      timeout: Duration.minutes(5),
      memorySize: 512,
    });
    jobs.grantReadWriteData(prettify);
    uses.grantWriteData(prettify);
    photos.grantRead(prettify, "originals/*");
    photos.grantPut(prettify, "prettified/*");
    geminiKey.grantRead(prettify);

    const queue = new Queue(this, "PrettifyQueue", {
      enforceSSL: true,
      // Must be longer than the function can run for.
      visibilityTimeout: Duration.minutes(6),
      deadLetterQueue: {
        queue: new Queue(this, "PrettifyDeadLetters", { enforceSSL: true }),
        maxReceiveCount: 3,
      },
    });
    photos.addEventNotification(EventType.OBJECT_CREATED, new SqsDestination(queue), {
      prefix: "originals/",
    });
    // One photo at a time, so a slow one can't use up another's time.
    prettify.addEventSource(new SqsEventSource(queue, { batchSize: 1 }));

    const expire = this.handler("ExpirePrettify", "prettify/expire", {
      environment: places,
      timeout: Duration.minutes(1),
    });
    jobs.grantReadWriteData(expire);
    uses.grantWriteData(expire);
    new Rule(this, "ExpirePrettifySchedule", {
      schedule: Schedule.rate(Duration.minutes(5)),
      targets: [new LambdaFunction(expire)],
    });
  }

  /**
   * Saves batches of items, lists them, gets, edits or deletes one, and edits or deletes a
   * haul. Their photos go straight between the app and S3.
   */
  private items(api: HttpApi, photos: Bucket) {
    const table = new Table(this, "Items", {
      partitionKey: { name: "account", type: AttributeType.STRING },
      sortKey: { name: "sk", type: AttributeType.STRING },
      billingMode: BillingMode.PAY_PER_REQUEST,
      // Backups to go back to from any moment in the last 35 days.
      pointInTimeRecoverySpecification: { pointInTimeRecoveryEnabled: true },
    });
    const environment = {
      ITEMS_TABLE: table.tableName,
      PHOTOS_BUCKET: photos.bucketName,
      DAILY_ITEM_CAP: String(ITEMS.dailyCap),
    };
    const route = (path: string, method: HttpMethod, fn: NodejsFunction) =>
      api.addRoutes({
        path,
        methods: [method],
        integration: new HttpLambdaIntegration(`${fn.node.id}Integration`, fn),
      });

    // Reading includes listing the bucket, without which S3 says a photo that hasn't
    // arrived is forbidden rather than missing.
    const uploads = this.handler("ItemUploads", "items/uploads", {
      environment,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    table.grantReadData(uploads);
    photos.grantRead(uploads, "items/*");
    // The links let the app upload, and tag, as this function.
    photos.grantPut(uploads, "items/*");
    route("/items/batches/{batch}/uploads", HttpMethod.POST, uploads);

    // Up to 70 photos to look at and untag, inside API Gateway's 30 seconds.
    const save = this.handler("SaveItems", "items/save", {
      environment,
      timeout: Duration.seconds(28),
      memorySize: 512,
    });
    table.grantReadWriteData(save);
    photos.grantRead(save, "items/*");
    photos.grantPut(save, "items/*");
    // Also covers taking tags off.
    photos.grantDelete(save, "items/*");
    route("/items/batches/{batch}", HttpMethod.PUT, save);

    const list = this.handler("ListItems", "items/list", {
      environment,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    table.grantReadData(list);
    photos.grantRead(list, "items/*");
    route("/items", HttpMethod.GET, list);

    const get = this.handler("GetItem", "items/get", {
      environment,
      timeout: Duration.seconds(10),
      memorySize: 256,
    });
    table.grantReadData(get);
    photos.grantRead(get, "items/*");
    route("/items/{id}", HttpMethod.GET, get);

    // Edits work like saving a batch: links for new photos first, then the save.
    const editUploads = this.handler("EditItemUploads", "items/edit", {
      handler: "uploads",
      environment,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    table.grantReadData(editUploads);
    photos.grantRead(editUploads, "items/*");
    photos.grantPut(editUploads, "items/*");
    route("/items/{id}/uploads", HttpMethod.POST, editUploads);

    const edit = this.handler("EditItem", "items/edit", {
      environment,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    table.grantReadWriteData(edit);
    photos.grantRead(edit, "items/*");
    photos.grantPut(edit, "items/*");
    photos.grantDelete(edit, "items/*");
    route("/items/{id}", HttpMethod.PUT, edit);

    const remove = this.handler("DeleteItem", "items/delete", {
      environment,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    table.grantReadWriteData(remove);
    photos.grantDelete(remove, "items/*");
    route("/items/{id}", HttpMethod.DELETE, remove);

    const editHaul = this.handler("EditHaul", "items/edit-haul", {
      environment,
      timeout: Duration.seconds(15),
      memorySize: 256,
    });
    table.grantReadWriteData(editHaul);
    route("/hauls/{id}", HttpMethod.PUT, editHaul);

    // As long as API Gateway waits, because a big haul is deleted a group at a time.
    const deleteHaul = this.handler("DeleteHaul", "items/delete-haul", {
      environment,
      timeout: Duration.seconds(28),
      memorySize: 512,
    });
    table.grantReadWriteData(deleteHaul);
    photos.grantDelete(deleteHaul, "items/*");
    route("/hauls/{id}", HttpMethod.DELETE, deleteHaul);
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
