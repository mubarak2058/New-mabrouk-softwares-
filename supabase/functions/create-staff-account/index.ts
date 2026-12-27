import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.121.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: cors });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const secretKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY");
    if (!url || !anonKey || !secretKey) {
      return json({ error: "Staff setup is not configured: the Supabase server secret is missing from Edge Function secrets." }, 500);
    }

    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (!token) return json({ error: "Sign in first." }, 401);

    const caller = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: callerData, error: callerError } = await caller.auth.getUser(token);
    const callerUser = callerData?.user;
    if (callerError || !callerUser?.id) return json({ error: "Your session is not valid. Sign in again." }, 401);

    const body = await req.json();
    const companyId = String(body?.company_id || "");
    const email = String(body?.email || "").trim().toLowerCase();
    const fullName = String(body?.full_name || "").trim();
    const username = String(body?.username || "").trim();
    const role = String(body?.role || "cashier");
    const initialPassword = typeof body?.password === "string" ? body.password : "";

    if (!companyId || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return json({ error: "A valid company and email address are required." }, 400);
    }
    if (!/^[A-Za-z0-9][A-Za-z0-9._-]{2,29}$/.test(username)) {
      return json({ error: "Username must be 3–30 characters and use letters, numbers, dots, underscores or hyphens." }, 400);
    }
    if (!["admin", "manager", "cashier", "stock_controller", "accountant"].includes(role)) {
      return json({ error: "Select a valid staff role." }, 400);
    }
    if (initialPassword && (initialPassword.length < 8 || initialPassword.length > 128)) {
      return json({ error: "The initial password must be between 8 and 128 characters." }, 400);
    }

    const admin = createClient(url, secretKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: membership, error: membershipError } = await admin
      .from("company_memberships")
      .select("role,status")
      .eq("company_id", companyId)
      .eq("user_id", callerUser.id)
      .eq("status", "active")
      .maybeSingle();

    if (membershipError) throw membershipError;
    if (!membership || membership.role !== "owner") {
      return json({ error: "Only the active company Owner can create staff accounts." }, 403);
    }

    let staffUser: { id: string; email?: string } | null = null;
    let invited = false;
    let createdWithPassword = false;

    const { data: usersPage, error: listError } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
    if (listError) throw listError;
    const existing = (usersPage?.users || []).find((u) => (u.email || "").toLowerCase() === email);

    if (existing?.id) {
      staffUser = { id: existing.id, email: existing.email || email };
    } else if (initialPassword) {
      const { data: created, error: createError } = await admin.auth.admin.createUser({
        email,
        password: initialPassword,
        email_confirm: true,
        user_metadata: { full_name: fullName, username },
      });
      if (createError) throw createError;
      if (!created.user?.id) return json({ error: "Supabase did not return the new staff account ID." }, 502);
      staffUser = { id: created.user.id, email: created.user.email || email };
      createdWithPassword = true;
    } else {
      // Compatibility for an already-open older page during deployment.
      const origin = req.headers.get("origin");
      let redirectTo: string | undefined;
      if (body?.redirect_to && origin) {
        try {
          if (new URL(body.redirect_to).origin === new URL(origin).origin) redirectTo = body.redirect_to;
        } catch {
          return json({ error: "The invitation return link is invalid. Refresh the page and try again." }, 400);
        }
      }
      const { data: inviteData, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
        data: { full_name: fullName, username },
        ...(redirectTo ? { redirectTo } : {}),
      });
      if (inviteError) throw inviteError;
      const invitedId = inviteData?.user?.id;
      if (!invitedId) {
        return json({ error: "Supabase did not return a user ID for the invitation. No company membership was created. Check Authentication → Users before retrying." }, 502);
      }
      staffUser = { id: invitedId, email };
      invited = true;
    }

    if (!staffUser?.id) return json({ error: "Could not identify the staff account. No membership was created." }, 502);
    if (staffUser.id === callerUser.id) {
      return json({ error: "That email belongs to your owner account. Use a different email address for the staff member." }, 409);
    }

    const { data: existingMembership, error: existingMembershipError } = await admin
      .from("company_memberships")
      .select("id,role,status")
      .eq("company_id", companyId)
      .eq("user_id", staffUser.id)
      .maybeSingle();
    if (existingMembershipError) throw existingMembershipError;
    if (existingMembership) {
      return json({ error: "This account is already on this company team as " + existingMembership.role + " (" + existingMembership.status + "). No changes were made." }, 409);
    }

    const { data: companyMembers, error: companyMembersError } = await admin
      .from("company_memberships")
      .select("user_id")
      .eq("company_id", companyId);
    if (companyMembersError) throw companyMembersError;
    const existingIds = (companyMembers || []).map((item) => item.user_id).filter(Boolean);
    if (existingIds.length) {
      const { data: existingProfiles, error: existingProfilesError } = await admin
        .from("profiles")
        .select("username")
        .in("id", existingIds);
      if (existingProfilesError) throw existingProfilesError;
      if ((existingProfiles || []).some((profile) => String(profile.username || "").toLowerCase() === username.toLowerCase())) {
        if (createdWithPassword && staffUser?.id) await admin.auth.admin.deleteUser(staffUser.id);
        return json({ error: "That username is already used by another staff member in this company." }, 409);
      }
    }

    try {
      // Do not erase a previously saved profile name when an existing staff
      // account is added and the Owner leaves the optional name field blank.
      const profileRecord: { id: string; email: string; full_name?: string; username: string } = {
        id: staffUser.id,
        email: staffUser.email || email,
        username,
      };
      if (fullName) profileRecord.full_name = fullName;
      const { error: profileError } = await admin.from("profiles").upsert(
        profileRecord,
        { onConflict: "id" },
      );
      if (profileError) throw profileError;

      const { error: addError } = await admin.from("company_memberships").insert({
        company_id: companyId,
        user_id: staffUser.id,
        role,
        status: "active",
        permissions: {},
      });
      if (addError) throw addError;
    } catch (error) {
      if (createdWithPassword && staffUser?.id) {
        const { error: rollbackError } = await admin.auth.admin.deleteUser(staffUser.id);
        if (rollbackError) console.error("Could not roll back incomplete staff account:", rollbackError.message);
      }
      throw error;
    }

    return json({
      success: true,
      message: createdWithPassword
        ? "Staff account created. You set the initial password; share it directly and securely with the staff member."
        : invited
          ? "Staff invitation email sent. This older page did not submit an owner-set password."
          : "Existing Supabase account added to this company team. Its current password was not changed.",
      email,
      username,
      role,
      password_set_by_owner: createdWithPassword,
      invited,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error ?? "Unknown staff creation error.");
    console.error("create-staff-account failed:", message);
    return json({ error: message || "Staff creation failed. Please try again." }, 400);
  }
});
