const origin = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
function reply(status: number, body: unknown) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return reply(405, { message: "Use POST." });
  try {
    const input = await request.json();
    const email = typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    const password = input.password;
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254 ||
        typeof password !== "string" || !password) {
      return reply(400, { message: "Enter your email and password." });
    }
    const grant = await fetch(origin + "/auth/v1/token?grant_type=password", {
      method: "POST", headers: { apikey: anonKey, "Content-Type": "application/json" },
      body: JSON.stringify({ email, password }),
    });
    const result = await grant.json();
    if (grant.ok) return reply(200, result);
    if (grant.status === 429) return reply(429, { message: "Please wait before trying again." });
    if (grant.status >= 500) throw new Error();
    if (result.error_code !== "invalid_credentials") {
      return reply(401, { message: result.error_code === "email_not_confirmed"
        ? "Confirm your email before signing in." : "Unable to sign in to this account." });
    }
    const status = await fetch(origin + "/rest/v1/rpc/kili_registration_status", {
      method: "POST",
      headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" },
      body: JSON.stringify({ candidate_email: email, client_address: request.headers.get("cf-connecting-ip") || "shared" }),
    });
    if (!status.ok) throw new Error();
    switch (await status.json()) {
      case "registration_available": return reply(404, { code: "registration_available" });
      case "invalid_credentials": return reply(401, { message: "The email or password is incorrect." });
      case "limited": return reply(429, { message: "Please wait before trying again." });
      default: throw new Error();
    }
  } catch {
    return reply(503, { message: "The account service is unavailable. Please try again." });
  }
});
