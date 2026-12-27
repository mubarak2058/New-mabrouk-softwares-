import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.121.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function constantTimeEquals(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function normalizeKenyanPhone(value: unknown): string {
  let phone = String(value ?? "").replace(/[^0-9+]/g, "");
  if (phone.startsWith("+")) phone = phone.slice(1);
  if (phone.startsWith("0")) phone = "254" + phone.slice(1);
  if (phone.startsWith("7") || phone.startsWith("1")) phone = "254" + phone;
  if (!/^254[17][0-9]{8}$/.test(phone)) {
    throw new Error("Customer phone must be a valid Kenyan mobile number.");
  }
  return phone;
}

function money(value: number): string {
  return value.toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

function canSendMessages(membership: { role?: string; permissions?: Record<string, unknown> } | null): boolean {
  return Boolean(membership && (
    membership.role === "owner" || membership.permissions?.["messaging.send"] === true
  ));
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL") || "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const authHeader = req.headers.get("Authorization") || "";

  if (!url || !serviceKey) {
    return json({ error: "Supabase function configuration is incomplete." }, 500);
  }

  // POS/staff calls use the signed-in user's JWT. The Daraja callback uses
  // the server-only service-role JWT; never expose that key to the browser.
  const internalCall = Boolean(serviceKey) &&
    constantTimeEquals(authHeader, "Bearer " + serviceKey);
  let userId: string | null = null;

  if (!internalCall) {
    if (!anonKey || !authHeader.startsWith("Bearer ")) {
      return json({ error: "Sign in required." }, 401);
    }
    const userClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) return json({ error: "Your login session is invalid. Sign in again." }, 401);
    userId = userData.user.id;
  }

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let body: { sale_id?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid request body." }, 400);
  }

  const action = String((body as { action?: string }).action || "");
  if (action === "check_config") {
    if (!userId) return json({ error: "Sign in as a company user to check SMS settings." }, 401);
    const companyId = String((body as { company_id?: string }).company_id || "").trim();
    if (!companyId) return json({ error: "company_id is required for this check." }, 400);
    const { data: membership, error: membershipError } = await admin
      .from("company_memberships")
      .select("id,role,permissions")
      .eq("company_id", companyId)
      .eq("user_id", userId)
      .eq("status", "active")
      .maybeSingle();
    if (membershipError) return json({ error: "Could not verify company permissions." }, 500);
    if (!canSendMessages(membership)) return json({ error: "You do not have permission to check messaging settings." }, 403);

    const apiKey = (Deno.env.get("SOZURI_API_KEY") || "").trim().replace(/^Bearer\s+/i, "");
    const project = (
      Deno.env.get("SOZURI_PROJECT") ||
      Deno.env.get("SOZURI_PROJECT_NAME") ||
      ""
    ).trim();
    const senderRaw = (
      Deno.env.get("SOZURI_SENDER_ID") ||
      Deno.env.get("SOZURI_FROM") ||
      ""
    ).trim();
    const sender = senderRaw || "Sozuri";
    const messageType = (Deno.env.get("SOZURI_MESSAGE_TYPE") || "transactional").trim().toLowerCase();
    const missing: string[] = [];
    if (!apiKey) missing.push("SOZURI_API_KEY");
    if (!project) missing.push("SOZURI_PROJECT (exact Sozuri project name, not the ID)");
    if (!senderRaw) missing.push("SOZURI_SENDER_ID");
    if (!["transactional", "promotional"].includes(messageType)) {
      return json({ configured: false, credentials_valid: false, error: "SOZURI_MESSAGE_TYPE must be transactional or promotional." }, 500);
    }
    if (missing.length) {
      return json({ configured: false, credentials_valid: false, missing, sender_id_configured: Boolean(senderRaw), message_type: messageType }, 200);
    }

    try {
      const authTestUrl = new URL("https://sozuri.net/api/v1/messaging/authtest");
      authTestUrl.searchParams.set("project", project);
      const check = await fetch(authTestUrl.toString(), {
        method: "GET",
        headers: {
          "Authorization": "Bearer " + apiKey,
          "Accept": "application/json",
        },
        signal: AbortSignal.timeout(15000),
      });
      const result = await check.json().catch(() => ({}));
      const providerMessage = String(
        result?.messageData?.message || result?.message || result?.error || ""
      ).trim();
      const valid = check.ok && /success\.\s*project found/i.test(providerMessage);
      if (!valid) {
        return json({
          configured: true,
          credentials_valid: false,
          sender_id_configured: true,
          message_type: messageType,
          error: providerMessage || ("Sozuri authentication check returned HTTP " + check.status),
          provider_http_status: check.status,
          provider_error_code: result?.error_code || null,
        }, 200);
      }
      return json({
        configured: true,
        credentials_valid: true,
        sender_id_configured: true,
        message_type: messageType,
        sender_id: sender,
        note: "Sozuri API key and project are valid. This check sends no SMS and does not test sender approval or handset delivery.",
      });
    } catch (error) {
      return json({
        configured: true,
        credentials_valid: false,
        sender_id_configured: true,
        message_type: messageType,
        error: error instanceof Error ? error.message : "Could not reach Sozuri authentication check.",
      }, 502);
    }
  }

  const saleId = String(body.sale_id || "").trim();
  if (!saleId) return json({ error: "sale_id is required." }, 400);

  const { data: sale, error: saleError } = await admin
    .from("sales")
    .select("id,company_id,invoice_number,customer_id,customer_name,total,amount_paid,sale_status,companies(name)")
    .eq("id", saleId)
    .maybeSingle();

  if (saleError || !sale) return json({ error: "Sale not found." }, 404);
  if (sale.sale_status !== "completed") {
    return json({ sent: 0, skipped: true, reason: "Only completed sales can receive an automatic receipt SMS." }, 409);
  }

  if (userId) {
    const { data: membership, error: membershipError } = await admin
      .from("company_memberships")
      .select("id,role,permissions")
      .eq("company_id", sale.company_id)
      .eq("user_id", userId)
      .eq("status", "active")
      .maybeSingle();
    if (membershipError) return json({ error: "Could not verify company permissions." }, 500);
    if (!canSendMessages(membership)) return json({ error: "You do not have permission to send customer messages." }, 403);
  }

  const paid = Number(sale.amount_paid || 0);
  const total = Number(sale.total || 0);
  if (!Number.isFinite(paid) || paid <= 0) {
    return json({ sent: 0, skipped: true, reason: "No confirmed payment is recorded yet. SMS will be available after payment verification." }, 200);
  }

  const { data: existing, error: existingError } = await admin
    .from("customer_message_outbox")
    .select("id,status,recipient,message,customer_name,attempts,provider_message_id")
    .eq("sale_id", saleId)
    .eq("channel", "sms")
    .maybeSingle();

  if (existingError) return json({ error: "Could not read the SMS queue: " + existingError.message }, 500);

  // Do not send a second paid receipt for the same sale.
  if (existing?.status === "sent") {
    return json({
      sent: 1,
      already_sent: true,
      provider: "Sozuri",
      delivery_status: "accepted",
      provider_message_id: existing.provider_message_id || null,
    });
  }

  let customer: { name?: string | null; phone?: string | null } | null = null;
  if (sale.customer_id) {
    const { data, error } = await admin
      .from("customers")
      .select("name,phone")
      .eq("id", sale.customer_id)
      .eq("company_id", sale.company_id)
      .maybeSingle();
    if (error) return json({ error: "Could not load the customer phone number." }, 500);
    customer = data;
  }

  const rawPhone = customer?.phone || existing?.recipient || "";
  if (!rawPhone) {
    if (existing?.id) {
      await admin.from("customer_message_outbox")
        .update({ status: "skipped", error_message: "No customer phone number is saved." })
        .eq("id", existing.id);
    }
    return json({ sent: 0, skipped: true, reason: "No customer phone number is saved for this sale." }, 200);
  }

  let recipient: string;
  try {
    recipient = normalizeKenyanPhone(rawPhone);
  } catch (error) {
    const reason = error instanceof Error ? error.message : "Invalid customer phone number.";
    if (existing?.id) {
      await admin.from("customer_message_outbox")
        .update({ status: "failed", error_message: reason, attempts: (existing.attempts || 0) + 1 })
        .eq("id", existing.id);
    }
    return json({ sent: 0, failed: 1, error: reason }, 422);
  }

  const customerName = customer?.name || existing?.customer_name || sale.customer_name || "Customer";
  const companyName = (sale.companies as { name?: string } | null)?.name || "MABROUK TRADER'S";
  const balance = Math.max(0, total - paid);
  const message = existing?.message?.trim() ||
    "Dear " + customerName + ", thank you for shopping with " + companyName +
    "! Invoice: " + sale.invoice_number + ". Amount paid: KSh " + money(paid) +
    ". Invoice total: KSh " + money(total) + ". Balance: KSh " + money(balance) +
    ". We appreciate your business. Karibu tena!";

  const apiKey = (Deno.env.get("SOZURI_API_KEY") || "").trim().replace(/^Bearer\s+/i, "");
  const project = (
    Deno.env.get("SOZURI_PROJECT") ||
    Deno.env.get("SOZURI_PROJECT_NAME") ||
    ""
  ).trim();
  const sender = (
    Deno.env.get("SOZURI_SENDER_ID") ||
    Deno.env.get("SOZURI_FROM") ||
    "Sozuri"
  ).trim();
  const messageType = (Deno.env.get("SOZURI_MESSAGE_TYPE") || "transactional").trim().toLowerCase();

  const missing: string[] = [];
  if (!apiKey) missing.push("SOZURI_API_KEY");
  if (!project) missing.push("SOZURI_PROJECT (the exact Sozuri project name, not its ID)");
  if (!sender) missing.push("SOZURI_SENDER_ID");
  if (!["transactional", "promotional"].includes(messageType)) {
    return json({ sent: 0, failed: 1, error: "SOZURI_MESSAGE_TYPE must be transactional or promotional." }, 500);
  }

  const queuePayload = {
    company_id: sale.company_id,
    sale_id: sale.id,
    invoice_number: sale.invoice_number,
    channel: "sms",
    recipient,
    customer_name: customerName,
    message,
    status: "queued",
    attempts: existing?.attempts || 0,
    error_message: null,
  };

  const { data: queued, error: queueError } = await admin
    .from("customer_message_outbox")
    .upsert(queuePayload, { onConflict: "sale_id,channel" })
    .select("id,attempts,status")
    .single();

  if (queueError || !queued) {
    return json({ error: "Could not save the SMS queue: " + (queueError?.message || "unknown database error") }, 500);
  }

  if (missing.length) {
    return json({ sent: 0, setup_required: true, missing, queued: true }, 202);
  }

  try {
    const response = await fetch("https://sozuri.net/api/v1/messaging", {
      method: "POST",
      headers: {
        "Authorization": "Bearer " + apiKey,
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
      body: JSON.stringify({
        project,
        from: sender,
        to: recipient,
        message,
        type: messageType,
        campaign: "MABROUK-TRADERS-RECEIPTS",
      }),
      signal: AbortSignal.timeout(20000),
    });

    const result = await response.json().catch(() => ({}));
    const providerMessage = String(
      result?.messageData?.message || result?.message || result?.error || ""
    );

    if (!response.ok || providerMessage.trim().toLowerCase().startsWith("error.")) {
      throw new Error(providerMessage || result?.error_code || ("Sozuri HTTP " + response.status));
    }

    const recipients = Array.isArray(result?.recipients) ? result.recipients : [];
    const recipientResult = recipients.find((item: any) => String(item?.to || "") === recipient) || recipients[0];
    if (!recipientResult) {
      throw new Error(providerMessage || "Sozuri did not return an accepted recipient. Check project, sender ID, trial balance and opt-out status.");
    }

    const providerStatus = String(recipientResult.status || "").toLowerCase();
    if (!["sent", "accepted", "queued"].includes(providerStatus)) {
      let reason = providerStatus || "Sozuri refused the recipient.";
      if (providerStatus === "sender_not_registered") {
        reason = "The sender ID is not approved for " + messageType + " SMS on this recipient's network. For a transactional receipt, use an approved transactional sender ID.";
      } else if (providerStatus === "unsupported_number") {
        reason = "Sozuri could not read this as a Kenyan mobile number.";
      }
      throw new Error(reason);
    }

    const providerId = recipientResult.messageId || recipientResult.bulkId || null;
    const { error: updateError } = await admin
      .from("customer_message_outbox")
      .update({
        status: "sent",
        sent_at: new Date().toISOString(),
        attempts: (queued.attempts || 0) + 1,
        provider_message_id: providerId,
        error_message: null,
        recipient,
        message,
      })
      .eq("id", queued.id);

    if (updateError) {
      console.error("SMS accepted by Sozuri but outbox status update failed:", updateError.message);
      return json({
        sent: 1,
        provider: "Sozuri",
        delivery_status: "accepted",
        warning: "Sozuri accepted the SMS, but the local status could not be updated.",
        provider_message_id: providerId,
      });
    }

    return json({
      sent: 1,
      provider: "Sozuri",
      delivery_status: "accepted",
      note: "Accepted by Sozuri for delivery; this is not yet a handset delivery confirmation.",
      provider_message_id: providerId,
    });
  } catch (error) {
    const reason = error instanceof Error ? error.message : "Sozuri SMS request failed.";
    await admin.from("customer_message_outbox")
      .update({
        status: "failed",
        attempts: (queued.attempts || 0) + 1,
        error_message: reason.slice(0, 1000),
      })
      .eq("id", queued.id);
    return json({ sent: 0, failed: 1, error: reason }, 502);
  }
});