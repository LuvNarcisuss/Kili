import { Buffer } from "node:buffer";
import { createClient } from "npm:@supabase/supabase-js@2.49.8";
import { AppStoreServerAPIClient, Environment, SignedDataVerifier } from "npm:@apple/app-store-server-library@3.1.0";

function json(status: number, body: Record<string, unknown>) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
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
    if (!["offers","verify","exchange"].includes(body?.action)) return json(400, { message: "Invalid wallet request." });
    const aiReady = !!Deno.env.get("OPENAI_API_KEY") && !!Deno.env.get("KILI_AI_MODEL");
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
    const rate = aiReady ? await db.rpc("kili_time_offer") : {data: null, error: null};
    if (rate.error) return json(503, {message: "The time offer could not be loaded."});
    const configured = await db.rpc("kili_coin_offers");
    if (configured.error) return json(503, { message: "Coin packs could not be loaded." });
    const bundle = Deno.env.get("APPLE_BUNDLE_ID");
    const issuer = Deno.env.get("APPLE_ISSUER_ID");
    const keyID = Deno.env.get("APPLE_KEY_ID");
    const privateKey = Deno.env.get("APPLE_PRIVATE_KEY");
    const roots = Deno.env.get("APPLE_ROOTS_BASE64");
    const store = Deno.env.get("APPLE_STORE_ENVIRONMENT");
    const appID = Number(Deno.env.get("APPLE_APP_ID") || "");
    const sandbox = store === Environment.SANDBOX;
    const production = store === Environment.PRODUCTION;
    if (!bundle || !issuer || !keyID || !privateKey || !roots || (!sandbox && !production) || (production && !appID)) {
      return body.action === "offers" ? json(200, { offers: [], timeOffer: rate.data }) : json(503, { message: "Purchase verification is unavailable." });
    }
    const environment = sandbox ? Environment.SANDBOX : Environment.PRODUCTION;
    const verifier = new SignedDataVerifier(roots.split(",").map((s) => Buffer.from(s.trim(),"base64")),true,environment,bundle,production ? appID : undefined);
    const storeAPI = new AppStoreServerAPIClient(privateKey.replace(/\\n/g,"\n"), keyID, issuer, bundle, environment);
    if (body.action === "offers") return json(200, { offers: configured.data, timeOffer: rate.data });
    if (typeof body.transactionID !== "string" || !/^[0-9]{1,32}$/.test(body.transactionID) || typeof body.productID !== "string") {
      return json(400, { message: "The purchase could not be identified." });
    }
    const lookup = await storeAPI.getTransactionInfo(body.transactionID);
    if (!lookup.signedTransactionInfo) return json(422, { message: "The App Store has not confirmed this purchase." });
    const tx = await verifier.verifyAndDecodeTransaction(lookup.signedTransactionInfo);
    if (tx.transactionId !== body.transactionID || tx.productId !== body.productID ||
        tx.appAccountToken?.toLowerCase() !== actor.toLowerCase() || tx.quantity !== 1 ||
        tx.type !== "Consumable" || tx.revocationDate != null || tx.bundleId !== bundle || tx.environment !== environment) {
      return json(422, { message: "This purchase could not be verified for this account." });
    }
    const delivery = await db.rpc("kili_credit_purchase", { p_env: environment, p_tx: tx.transactionId,
                                                          p_product: tx.productId, p_actor: actor });
    if (delivery.error) return json(503, { message: "Your purchase is awaiting delivery." });
    return json(200, { verified: true, transactionID: tx.transactionId });
  } catch {
    return json(503, { message: "The wallet could not verify this request. Please try again." });
  }
});
