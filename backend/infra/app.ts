import { join } from "node:path";
import { App, Stack } from "aws-cdk-lib";
import { HttpApi, HttpMethod } from "aws-cdk-lib/aws-apigatewayv2";
import { HttpLambdaIntegration } from "aws-cdk-lib/aws-apigatewayv2-integrations";
import { Runtime } from "aws-cdk-lib/aws-lambda";
import { NodejsFunction } from "aws-cdk-lib/aws-lambda-nodejs";
import type { Construct } from "constructs";

class ThrixStack extends Stack {
  constructor(scope: Construct, id: string) {
    super(scope, id);

    const health = new NodejsFunction(this, "Health", {
      entry: join(import.meta.dirname, "../src/health.ts"),
      runtime: Runtime.NODEJS_26_X,
    });

    const api = new HttpApi(this, "Api");
    api.addRoutes({
      path: "/health",
      methods: [HttpMethod.GET],
      integration: new HttpLambdaIntegration("HealthIntegration", health),
    });
  }
}

new ThrixStack(new App(), "ThrixStack");
