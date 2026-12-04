import { createClient } from "npm:@supabase/supabase-js@2.49.8";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function json(status: number, body: Record<string, unknown>) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { message: "Use a message request." });
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return json(503, { message: "The assistant is unavailable." });
  const db = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const bearer = req.headers.get("Authorization")?.match(/^Bearer (.+)$/i)?.[1];
  if (!bearer) return json(401, { message: "Sign in to use the assistant." });

  try {
    const auth = await db.auth.getUser(bearer);
    const actor = auth.data.user?.id;
    if (auth.error || !actor) return json(401, { message: "Sign in again to use the assistant." });
    const raw = await req.text();
    if (raw.length > 16000) return json(400, { message: "Please shorten your message." });
    let body;
    try { body = JSON.parse(raw); } catch { return json(400, { message: "The message could not be read." }); }
    if (!body || !uuid.test(String(body.sessionID))) return json(400, { message: "Reopen the conversation." });
    const session = { p_actor: actor, p_session: body.sessionID };
    const openAIKey = Deno.env.get("OPENAI_API_KEY");
    const model = Deno.env.get("KILI_AI_MODEL");
    if (body.action !== "stop" && (!openAIKey || !model)) {
      return json(503, { message: "The assistant is unavailable right now. Try again later." });
    }
    if (body.action !== undefined) {
      if (!["start", "tick", "stop"].includes(body.action)) return json(400, { message: "Reopen the conversation." });
      const { data, error } = await db.rpc("kili_assistant_clock", { ...session, p_action: body.action });
      if (error) return json(409, { message: "Assistant time is unavailable. Check your wallet or reopen the conversation." });
      return json(200, { seconds: data });
    }
    if (!uuid.test(String(body.requestID)) || typeof body.text !== "string" || !body.text.trim() || body.text.length > 10000) {
      return json(400, { message: "Enter a shorter message and try again." });
    }
    const clock = await db.rpc("kili_assistant_clock", { ...session, p_action: "check" });
    if (clock.error || clock.data <= 0) return json(409, { message: "Check your remaining assistant time." });
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body.text));
    const fingerprint = Array.from(new Uint8Array(digest), (n) => n.toString(16).padStart(2, "0")).join("");
    const turn = { p_actor: actor, p_request: body.requestID, p_fingerprint: fingerprint };
    const claim = await db.rpc("kili_assistant_turn", turn);
    if (claim.error) return json(409, { message: "Please try sending the message again." });
    if (claim.data.reply) return json(200, { text: claim.data.reply, seconds: clock.data });
    if (!claim.data.created) return json(409, { message: "The previous request is still processing. Try again shortly." });
    let reply: string;
    try {
      const response = await fetch("https://api.openai.com/v1/responses", {
        method: "POST",
        headers: { Authorization: "Bearer " + openAIKey, "Content-Type": "application/json" },
        body: JSON.stringify({
          model, store: false, max_output_tokens: 900,
          instructions: "You are Kili's everyday inspiration assistant. Offer concise, practical and kind ideas. For health questions, offer general lifestyle information and encourage professional help when appropriate.",
          input: body.text,
        }),
        signal: AbortSignal.timeout(42000),
      });
      if (!response.ok) throw new Error("Provider unavailable");
      const result = await response.json();
      reply = (result.output ?? []).flatMap((item: {content?: {type:string;text?:string}[]}) =>
        (item.content ?? []).filter((c) => c.type === "output_text").map((c) => c.text)
      ).join("\n").trim();
      if (!reply) throw new Error("Empty provider response");
    } catch {
      await db.rpc("kili_assistant_turn", { ...turn, p_release: true });
      return json(503, { message: "The assistant could not reply. Your message is ready to retry." });
    }
    const stored = await db.rpc("kili_assistant_turn", { ...turn, p_reply: reply });
    if (stored.error) return json(503, { message: "The reply could not be saved. Please try again." });
    const current = await db.from("wallets").select("seconds").eq("actor", actor).single();
    if (current.error) return json(503, { message: "Please retry to collect your reply." });
    return json(200, { text: stored.data.reply, seconds: current.data.seconds });
  } catch {
    return json(503, { message: "The assistant is unavailable. Please try again." });
  }
});
