import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
    status, headers: { ...cors, "Content-Type": "application/json" },
  });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Sign in first." }, 401);

    const callerClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
    const { data: { user: caller }, error: authError } = await callerClient.auth.getUser();
    if (authError || !caller) return json({ error: "Your session is invalid. Sign in again." }, 401);

    const { company_id, member_id } = await req.json();
    if (!company_id || !member_id) return json({ error: "Company and staff member are required." }, 400);
    if (member_id === caller.id) return json({ error: "You cannot delete your own account." }, 403);

    const admin = createClient(url, service, { auth: { autoRefreshToken: false, persistSession: false } });
    const { data: ownerMembership, error: ownerError } = await admin
      .from("company_memberships").select("id")
      .eq("company_id", company_id).eq("user_id", caller.id)
      .eq("role", "owner").eq("status", "active").maybeSingle();
    if (ownerError || !ownerMembership) return json({ error: "Only an active company Owner can permanently delete staff accounts." }, 403);

    const { data: target, error: targetError } = await admin
      .from("company_memberships").select("id,user_id,role")
      .eq("company_id", company_id).eq("id", member_id).maybeSingle();
    if (targetError || !target) return json({ error: "Staff membership was not found." }, 404);
    if (target.role === "owner") return json({ error: "Owner accounts are protected. Transfer ownership first." }, 403);

    // Deleting a Supabase Auth user deletes that login across every company.
    // A company Owner must never be able to remove another company's access.
    const { data: otherMembership, error: otherMembershipError } = await admin
      .from("company_memberships")
      .select("company_id,status")
      .eq("user_id", target.user_id)
      .neq("company_id", company_id)
      .limit(1)
      .maybeSingle();
    if (otherMembershipError) return json({ error: "Could not verify the staff account's other company links. No account was deleted." }, 500);
    if (otherMembership) {
      return json({
        error: "This login is linked to another company. Remove it from this company only; a single-company staff screen cannot delete a shared login.",
      }, 409);
    }

    const { error: deleteError } = await admin.auth.admin.deleteUser(target.user_id);
    if (deleteError) return json({ error: deleteError.message }, 400);
    return json({ success: true, message: "Account permanently deleted. Historical business records were retained." });
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Unexpected server error." }, 500);
  }
});