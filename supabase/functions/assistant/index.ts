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
    if (body.action !== "stop" && body.consent !== "assistant-groq-1") {
      return json(409, { message: "Open AI Helper in the latest version of Kili and agree to share your messages with Groq." });
    }
    const groqKey = Deno.env.get("GROQ_API_KEY")?.trim();
    const model = Deno.env.get("GROQ_MODEL")?.trim() || "openai/gpt-oss-20b";
    if (body.action !== "stop" && !groqKey) {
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
      const response = await fetch("https://api.groq.com/openai/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: "Bearer " + groqKey, "Content-Type": "application/json" },
        body: JSON.stringify({
          model,
          max_completion_tokens: 1024,
          ...(model.startsWith("openai/gpt-oss-") ? { reasoning_effort: "low" } : {}),
          messages: [
            { role: "system", content: "You are Kili's everyday inspiration assistant. Offer concise, practical and kind ideas. For health questions, offer general lifestyle information and encourage professional help when appropriate." },
            { role: "user", content: body.text },
          ],
        }),
        signal: AbortSignal.timeout(42000),
      });
      if (!response.ok) throw new Error("Provider unavailable");
      const result = await response.json();
      const content = result.choices?.[0]?.message?.content;
      if (typeof content !== "string" || !content.trim()) throw new Error("Empty provider response");
      reply = content.trim();
    } catch {
      await db.rpc("kili_assistant_turn", { ...turn, p_release: true });
      return json(503, { message: "The assistant could not reply. Your message is ready to retry." });
    }
    const stored = await db.rpc("kili_assistant_turn", { ...turn, p_reply: reply });
    if (stored.error) return json(503, { message: "The reply could not be saved. Please try again." });
    const current = await db.from("wallets").select("seconds,ai_pass_until").eq("actor", actor).single();
    if (current.error) return json(503, { message: "Please retry to collect your reply." });
    const passSeconds = current.data.ai_pass_until
      ? Math.max(0, Math.ceil((Date.parse(current.data.ai_pass_until) - Date.now()) / 1000)) : 0;
    return json(200, { text: stored.data.reply, seconds: current.data.seconds + passSeconds });
  } catch {
    return json(503, { message: "The assistant is unavailable. Please try again." });
  }
});
