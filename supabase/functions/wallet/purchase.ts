import type { SupabaseClient } from "npm:@supabase/supabase-js@2.49.8";

import { simulatorPurchase } from "./simulator.ts";

type Fields = Record<string, string>;
type Store = "Production" | "Sandbox";

function activeStore(): Store | undefined {
  const store = Deno.env.get("APPLE_STORE_ENVIRONMENT") ?? "Production";
  return store === "Production" || store === "Sandbox" ? store : undefined;
}

function json(status: number, body: Record<string, unknown>) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

type ReceiptItem = {
  product_id: string; transaction_id: string; quantity: string; app_account_token?: string;
  cancellation_date?: string; cancellation_date_ms?: string;
};

async function appleReceipt(receipt: string, store: "Production" | "Sandbox") {
  const url = store === "Production" ? "https://buy.itunes.apple.com/verifyReceipt"
                                    : "https://sandbox.itunes.apple.com/verifyReceipt";
  const reply = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ "receipt-data": receipt }), signal: AbortSignal.timeout(10000) });
  if (!reply.ok) throw new Error("Apple verification unavailable");
  return await reply.json() as { status: number; environment?: string;
    receipt?: { bundle_id: string; in_app?: ReceiptItem[] }; latest_receipt_info?: ReceiptItem[] };
}

function acknowledgment(store: Store, body: Fields, credited: boolean) {
  return json(200, { verified: true, transactionID: body.transactionID, productID: body.productID,
                     environment: store, credited });
}

export async function handlePurchase(db: SupabaseClient, actor: string, body: Fields) {
  const catalog = await db.rpc("kili_coin_offers");
  if (catalog.error) return json(503, { message: "Coin packs could not be loaded." });
  const offer = catalog.data?.find((item: {productID: string}) => item.productID === body.productID);
  if (!offer) return json(422, { message: "This offer has changed. Refresh your wallet." });
  if (body.action === "verifySimulator") return await simulatorPurchase(db, actor, body);
  if (body.action === "checkout") {
    if (!["Sandbox","Production","Xcode"].includes(body.store) || String(offer.coins) !== body.coins) {
      return json(422, { message: "Refresh your wallet and select this pack again." });
    }
    if (body.store === "Xcode") return await simulatorPurchase(db, actor, body);
    if (body.store !== activeStore()) return json(409, {message: "This wallet is linked to a different App Store environment."});
    return json(200, { eligible: true });
  }
  if (typeof body.transactionID !== "string" || !/^\d{1,32}$/.test(body.transactionID)) {
    return json(400, { message: "This transaction could not be identified." });
  }
  const bundle = Deno.env.get("APPLE_BUNDLE_ID") || "app.kili.social";
  if (typeof body.receipt !== "string" || !body.receipt.length || body.receipt.length > 1000000) {
    return json(400, { message: "The App Store receipt is missing." });
  }
  let store: "Sandbox" | "Production" = "Production";
  let receipt = await appleReceipt(body.receipt, store);
  if (receipt.status === 21007) {
    store = "Sandbox";
    receipt = await appleReceipt(body.receipt, store);
  }
  if (receipt.status !== 0 || receipt.environment !== store || receipt.receipt?.bundle_id !== bundle ||
      store !== activeStore()) return json(422, {message: "This purchase could not be verified for this wallet."});
  const matches = [...receipt.receipt?.in_app ?? [], ...receipt.latest_receipt_info ?? []]
    .filter(item => item.transaction_id === body.transactionID);
  if (!matches.length) return json(200, {verified:false, refreshReceipt:true, transactionID:body.transactionID, environment:store});
  if (matches.some(item => item.product_id !== body.productID || Number(item.quantity) !== 1 ||
      item.cancellation_date || item.cancellation_date_ms || (item.app_account_token && item.app_account_token.toLowerCase() !== actor.toLowerCase())) ||
      !matches.some(item => item.app_account_token?.toLowerCase() === actor.toLowerCase())) {
    return json(422, {message:"The App Store receipt does not confirm this purchase for your account."});
  }
  const grant = await db.rpc("kili_credit_purchase", { p_actor:actor, p_env:store, p_product:body.productID, p_tx:body.transactionID });
  if (grant.error || typeof grant.data !== "boolean") throw new Error("Wallet delivery unavailable");
  return acknowledgment(store, body, grant.data);
}
