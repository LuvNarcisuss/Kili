import { handlePurchase } from "./purchase.ts";
import { Buffer } from "node:buffer";
import { createPrivateKey } from "node:crypto";
import { createClient } from "npm:@supabase/supabase-js@2.49.8";
import { AppStoreServerAPIClient, Environment, SignedDataVerifier } from "npm:@apple/app-store-server-library@3.1.0";

function json(status: number, body: Record<string, unknown>) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

function appleVerification() {
  const bundle = Deno.env.get("APPLE_BUNDLE_ID");
  const issuer = Deno.env.get("APPLE_ISSUER_ID");
  const keyID = Deno.env.get("APPLE_KEY_ID");
  const privateKey = Deno.env.get("APPLE_PRIVATE_KEY")?.replace(/\\n/g, "\n");
  const roots = Deno.env.get("APPLE_ROOTS_BASE64");
  const store = Deno.env.get("APPLE_STORE_ENVIRONMENT");
  const appID = Number(Deno.env.get("APPLE_APP_ID"));
  if (!bundle || !issuer || !keyID || !privateKey || !roots ||
      (store !== Environment.SANDBOX && store !== Environment.PRODUCTION) ||
      (store === Environment.PRODUCTION && (!Number.isSafeInteger(appID) || appID <= 0))) return;

  try {
    if (createPrivateKey(privateKey).asymmetricKeyType !== "ec") return;
    const certificates = roots.split(",").map((root) => Buffer.from(root.trim(), "base64"));
    const verifier = new SignedDataVerifier(certificates, true, store, bundle, store === Environment.PRODUCTION ? appID : undefined);
    const client = new AppStoreServerAPIClient(privateKey, keyID, issuer, bundle, store);
    return { bundle, environment: store, verifier, client };
  } catch {
    return;
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { message: "Use a wallet request." });
  const token = req.headers.get("Authorization")?.match(/^Bearer (.+)$/i)?.[1];
  const url = Deno.env.get("SUPABASE_URL");
  const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !secret) return json(503, { message: "The wallet is unavailable." });
  if (!token) return json(401, { message: "Sign in to use your wallet." });
  try {
    const db = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
    const auth = await db.auth.getUser(token);
    const actor = auth.data.user?.id;
    if (!actor || auth.error) return json(401, { message: "Sign in again to use your wallet." });
    const body = await req.json().catch(() => null);
    if (["checkout", "verifyReceipt", "verifySimulator"].includes(body?.action)) return await handlePurchase(db, actor, body);
    if (!["offers","verify","exchange","history"].includes(body?.action)) return json(400, { message: "Invalid wallet request." });
    if (body.action === "history") {
      const history = await db.rpc("kili_wallet_history", { p_actor: actor });
      if (history.error) return json(503, { message: "Wallet activity could not be loaded." });
      return json(200, { entries: history.data });
    }
    const aiReady = Boolean(Deno.env.get("GROQ_API_KEY")?.trim());
    if (body.action === "exchange") {
      if (!aiReady) return json(503, { message: "AI time is unavailable right now." });
      const coins = Number(body.coins);
      const seconds = Number(body.seconds);
      if (!Number.isSafeInteger(coins) || !Number.isSafeInteger(seconds) || coins <= 0 || seconds <= 0 ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(body.requestID))) {
        return json(400, { message: "Refresh your wallet and select a time offer." });
      }
      const grant = await db.rpc("kili_exchange_time", { p_actor: actor, p_request: body.requestID, p_coins: coins, p_seconds: seconds });
      if (grant.error) {
        return json(409, { message: grant.error.message.includes("more coins") ? "You need more coins for this time offer." : "The time exchange could not be completed. Refresh your wallet and try again." });
      }
      return json(200, { granted: grant.data === true });
    }
    const apple = appleVerification();
    if (body.action === "offers") {
      const [catalog, rate] = await Promise.all([
        db.rpc("kili_coin_offers"),
        db.rpc("kili_time_plans"),
      ]);
      if (catalog.error) return json(503, { message: "Coin packs could not be loaded." });
      if (rate.error) return json(503, { message: "The time offer could not be loaded." });
      return json(200, { offers: apple ? catalog.data : [], verificationReady: !!apple, timeOffer: aiReady ? rate.data?.[0] : null, timePlans: rate.data, aiReady });
    }
    if (!apple) return json(503, { message: "Purchase verification is unavailable." });
    if (typeof body.transactionID !== "string" || !/^[0-9]{1,32}$/.test(body.transactionID) || typeof body.productID !== "string") {
      return json(400, { message: "The purchase could not be identified." });
    }
    const lookup = await apple.client.getTransactionInfo(body.transactionID);
    if (!lookup.signedTransactionInfo) return json(422, { message: "The App Store has not confirmed this purchase." });
    const tx = await apple.verifier.verifyAndDecodeTransaction(lookup.signedTransactionInfo);
    if (tx.transactionId !== body.transactionID || tx.productId !== body.productID ||
        tx.appAccountToken?.toLowerCase() !== actor.toLowerCase() || tx.quantity !== 1 ||
        tx.type !== "Consumable" || tx.revocationDate != null || tx.bundleId !== apple.bundle || tx.environment !== apple.environment) {
      return json(422, { message: "This purchase could not be verified for this account." });
    }
    const delivery = await db.rpc("kili_credit_purchase", { p_env: apple.environment, p_tx: tx.transactionId,
                                                          p_product: tx.productId, p_actor: actor });
    if (delivery.error || typeof delivery.data !== "boolean") {
      return json(503, { message: "Your purchase is awaiting delivery." });
    }
    return json(200, {
      verified: true,
      credited: delivery.data,
      transactionID: tx.transactionId,
      productID: tx.productId,
      environment: tx.environment,
    });
  } catch {
    return json(503, { message: "The wallet could not verify this request. Please try again." });
  }
});
