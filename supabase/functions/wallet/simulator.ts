import type { SupabaseClient } from "npm:@supabase/supabase-js@2.49.8";

const bundle = "app.kili.social";

export async function simulatorPurchase(db: SupabaseClient, actor: string, body: Record<string, string>) {
  const reply = (status: number, contents: Record<string, unknown>) =>
    Response.json(contents, { status, headers: { "Cache-Control": "no-store" } });
  const publicKey = body.publicKey;
  if (body.bundleID !== bundle || typeof publicKey !== "string" || !/^B[A-Za-z0-9+/]{86}=$/.test(publicKey)) {
    return reply(403, { message: "Purchases are unavailable on this device." });
  }
  const enrollment = await db.rpc("kili_wallet_simulator_enabled", { p_actor: actor, p_key: publicKey });
  if (enrollment.error) throw new Error("Wallet enrollment unavailable");
  if (enrollment.data !== true) return reply(403, { message: "Purchases are unavailable for this account on this device." });
  if (body.action === "checkout") return reply(200, { eligible: true });

  const { transactionID, productID, purchasedAtMS, signature } = body;
  if (!/^(0|[1-9][0-9]{0,19})$/.test(transactionID) || !/^[1-9][0-9]{11,14}$/.test(purchasedAtMS)
      || Number(purchasedAtMS) > Date.now() + 300000 || !/^[A-Za-z0-9+/]{86}==$/.test(signature)) {
    return reply(422, { message: "The purchase details could not be verified." });
  }
  const decode = (value: string) => Uint8Array.from(atob(value), char => char.charCodeAt(0));
  const key = await crypto.subtle.importKey("raw", decode(publicKey), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  const payload = [ "kili-wallet-xcode-v1", bundle, actor.toLowerCase(), productID, transactionID, purchasedAtMS ].join("\n");
  if (!await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, decode(signature), new TextEncoder().encode(payload))) {
    return reply(422, { message: "The purchase signature could not be verified." });
  }
  const credit = await db.rpc("kili_credit_simulator_purchase", {
    p_actor: actor, p_key: publicKey, p_tx: transactionID, p_ms: Number(purchasedAtMS), p_product: productID,
  });
  if (credit.error || typeof credit.data !== "boolean") throw new Error("Wallet delivery unavailable");
  return reply(200, { verified: true, credited: credit.data, transactionID, productID, environment: "Xcode" });
}
