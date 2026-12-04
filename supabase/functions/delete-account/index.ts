import { createClient } from "npm:@supabase/supabase-js@2.49.8";

function reply(status: number, body: Record<string, unknown>) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return reply(405, { message: "Use an account deletion request." });
  const token = req.headers.get("Authorization")?.match(/^Bearer (.+)$/i)?.[1];
  const url = Deno.env.get("SUPABASE_URL");
  const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !secret) return reply(503, { message: "Account deletion is unavailable." });
  if (!token) return reply(401, { message: "Sign in to delete your account." });
  const admin = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const auth = await admin.auth.getUser(token);
    const actor = auth.data.user?.id;
    if (!actor || auth.error) return reply(401, { message: "Sign in again to delete your account." });
    const body = await req.json().catch(() => null);
    if (body?.confirm !== true) return reply(400, { message: "Confirm that you want to delete your account." });
    const job = { p_actor: actor };
    const locked = await admin.rpc("kili_begin_deletion", job);
    if (locked.error) return reply(503, { message: "Deletion could not start. Please try again." });
    for (let i = 0; i < 24; i++) {
      const files = await admin.rpc("kili_deletion_files", job);
      if (files.error) throw files.error;
      const paths = (files.data ?? []).map((row: {path: string}) => row.path);
      if (!paths.length) {
        const deleted = await admin.auth.admin.deleteUser(actor);
        if (deleted.error) throw deleted.error;
        await admin.rpc("kili_finish_deletion", job);
        return reply(200, { deleted: true });
      }
      const removed = await admin.storage.from("kili-media").remove(paths);
      if (removed.error) throw removed.error;
    }
    return reply(409, { message: "Deletion is in progress. Continue deletion to finish removing your media." });
  } catch {
    return reply(503, { message: "Deletion could not finish. Try again to continue." });
  }
});
