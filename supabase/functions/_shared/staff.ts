import { createClient, SupabaseClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

/** An answer for the person, with the HTTP status it goes out with. */
export class Refusal extends Error {
  constructor(message: string, readonly status = 400) {
    super(message);
  }
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

/** Runs [job] with the request's JSON and turns a Refusal into its answer. */
export function serveStaff(
  // deno-lint-ignore no-explicit-any
  job: (admin: SupabaseClient, req: Request, body: any) => Promise<unknown>,
) {
  Deno.serve(async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    try {
      const admin = createClient(
        Deno.env.get("SUPABASE_URL")!,
        Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
        { auth: { autoRefreshToken: false, persistSession: false } },
      );
      return json(await job(admin, req, await req.json()));
    } catch (e) {
      if (e instanceof Refusal) return json({ error: e.message }, e.status);
      console.error(e);
      return json({ error: (e as Error).message }, 500);
    }
  });
}

/**
 * The staff member an Owner wants to change. Refuses unless the caller is an
 * active Owner of the same shop, and the target is neither themselves nor
 * another Owner.
 */
export async function staffToManage(admin: SupabaseClient, req: Request, userId: unknown) {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data: { user } } = await admin.auth.getUser(token);
  if (!user) throw new Refusal("Not signed in", 401);

  const { data: caller, error: callerError } = await admin.from("profiles")
    .select("tenant_id, role, status").eq("user_id", user.id).maybeSingle();
  if (callerError) throw callerError;
  if (caller?.role !== "Owner" || caller.status !== "active") {
    throw new Refusal("Only an Owner can manage staff", 403);
  }

  if (typeof userId !== "string" || !userId) throw new Refusal("Choose a staff member");
  if (userId === user.id) throw new Refusal("You can't change yourself here", 403);

  const { data: target, error: targetError } = await admin.from("profiles")
    .select("id, user_id, tenant_id, role").eq("user_id", userId)
    .eq("tenant_id", caller.tenant_id).maybeSingle();
  if (targetError) throw targetError;
  if (!target) throw new Refusal("This person is not in your shop", 403);
  if (target.role === "Owner") throw new Refusal("An Owner can't be changed here", 403);
  return target;
}
