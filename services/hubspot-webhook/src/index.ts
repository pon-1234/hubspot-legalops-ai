import crypto from "node:crypto";
import express from "express";
import { PubSub } from "@google-cloud/pubsub";
import env from "env-var";
import pino from "pino";

type HubSpotHeaders = {
  signature: string;
  timestamp: string;
};

const logger = pino({
  level: env.get("LOG_LEVEL").default("info").asString()
});

const config = {
  port: env.get("PORT").default("8080").asPortNumber(),
  hubspotSecret: env.get("HUBSPOT_APP_SECRET").required().asString(),
  pubsubTopic: env.get("PUBSUB_TOPIC").required().asString(),
  maximumSkewSeconds: env.get("SIGNATURE_MAX_SKEW_SECONDS").default("300").asIntPositive()
};

const app = express();
app.disable("x-powered-by");

// HubSpot signature requires the raw payload, so we cannot use express.json().
app.use(
  express.raw({
    type: "*/*",
    limit: env.get("MAX_BODY_SIZE").default("1mb").asString()
  })
);

const pubsub = new PubSub();

function extractHubSpotHeaders(req: express.Request): HubSpotHeaders | null {
  const signature = req.header("X-HubSpot-Signature-v3");
  const timestamp = req.header("X-HubSpot-Request-Timestamp");
  if (!signature || !timestamp) {
    return null;
  }
  return { signature, timestamp };
}

function isTimestampFresh(timestamp: string, maximumSkewSeconds: number): boolean {
  const requestTime = Number.parseInt(timestamp, 10);
  if (Number.isNaN(requestTime)) {
    return false;
  }

  const requestSeconds = requestTime > 10_000_000_000 ? Math.floor(requestTime / 1000) : requestTime;
  const nowSeconds = Math.floor(Date.now() / 1000);
  return Math.abs(nowSeconds - requestSeconds) <= maximumSkewSeconds;
}

function verifyHubSpotSignature(
  req: express.Request,
  secret: string,
  headers: HubSpotHeaders
): boolean {
  if (!isTimestampFresh(headers.timestamp, config.maximumSkewSeconds)) {
    logger.warn({ timestamp: headers.timestamp }, "HubSpot signature timestamp skew too large");
    return false;
  }

  const method = req.method.toUpperCase();
  const path = req.originalUrl.split("?")[0];
  const rawBody = Buffer.isBuffer(req.body) ? req.body.toString("utf8") : "";
  const baseString = `${method}${path}${rawBody}${headers.timestamp}`;

  const computedSignature = crypto
    .createHmac("sha256", secret)
    .update(baseString, "utf8")
    .digest("base64");

  const received = Buffer.from(headers.signature);
  const expected = Buffer.from(computedSignature);

  if (received.length !== expected.length) {
    return false;
  }

  return crypto.timingSafeEqual(received, expected);
}

app.get("/healthz", (_req, res) => {
  res.status(200).send("ok");
});

app.post("/webhook/hubspot", async (req, res) => {
  const headers = extractHubSpotHeaders(req);
  if (!headers) {
    logger.warn({ headers: req.headers }, "Missing HubSpot signature headers");
    return res.status(401).send("missing signature");
  }

  const verified = verifyHubSpotSignature(req, config.hubspotSecret, headers);
  if (!verified) {
    return res.status(401).send("invalid signature");
  }

  const payload = Buffer.isBuffer(req.body) ? req.body : Buffer.from(req.body || "");

  try {
    await pubsub.topic(config.pubsubTopic).publishMessage({ data: payload });
    res.status(202).send("accepted");
  } catch (error) {
    logger.error({ err: error }, "Failed to publish webhook payload to Pub/Sub");
    res.status(500).send("publish failed");
  }
});

// eslint-disable-next-line @typescript-eslint/no-unused-vars
app.use((err: unknown, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
  logger.error({ err }, "Unhandled error");
  res.status(500).send("internal error");
});

app.listen(config.port, () => {
  logger.info({ port: config.port, topic: config.pubsubTopic }, "HubSpot webhook service started");
});
