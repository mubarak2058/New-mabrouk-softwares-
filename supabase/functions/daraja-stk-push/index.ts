import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.121.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

function normalizePhone(value: unknown): string {
  let phone = String(value ?? "").replace(/[^0-9]/g, "");
  if (phone.startsWith("0")) phone = "254" + phone.slice(1);
  if (phone.startsWith("7") || phone.startsWith("1")) phone = "254" + phone;
  if (!/^254[17][0-9]{8}$/.test(phone)) throw new Error("Enter a valid Kenyan Safaricom number, e.g. 07XXXXXXXX or 2547XXXXXXXX.");
  return phone;
}
function darajaTimestamp(): string {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Nairobi", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date());
  const v = Object.fromEntries(parts.map(p => [p.type, p.value]));
  return v.year + v.month + v.day + v.hour + v.minute + v.second;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "Sign in required" }, 401);
  const url = Deno.env.get("SUPABASE_URL") || "";
  const anon = Deno.env.get("SUPABASE_ANON_KEY") || "";
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const userClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: auth, error: authError } = await userClient.auth.getUser();
  if (authError || !auth.user) return json({ error: "Invalid session" }, 401);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON body" }, 400); }
  const paymentId = String(body.payment_id || "");
  if (!paymentId) return json({ error: "payment_id is required" }, 400);

  let phone: string;
  try { phone = normalizePhone(body.phone); } catch (e) { return json({ error: e instanceof Error ? e.message : "Invalid phone" }, 400); }

  const { data: permission, error: permissionError } = await userClient.rpc("has_company_permission", {
    p_company_id: body.company_id, p_permission: "pos.payment.mpesa",
  });
  if (permissionError || permission !== true) return json({ error: "M-Pesa payment permission is required" }, 403);

  const admin = createClient(url, service);
  const { data: payment, error: paymentError } = await admin.from("payments")
    .select("id,company_id,sale_id,amount,status,method,daraja_checkout_request_id")
    .eq("id", paymentId).eq("company_id", body.company_id).eq("method", "mpesa").maybeSingle();
  if (paymentError || !payment) return json({ error: "Pending M-Pesa payment was not found" }, 404);
  if (payment.status !== "pending") return json({ error: "This payment is not pending" }, 409);
  if (payment.daraja_checkout_request_id) return json({ error: "An STK Push has already been submitted for this payment", checkout_request_id: payment.daraja_checkout_request_id }, 409);
  const { data: membership } = await admin.from("company_memberships").select("id")
    .eq("company_id", payment.company_id).eq("user_id", auth.user.id).eq("status", "active").maybeSingle();
  if (!membership) return json({ error: "Company access denied" }, 403);
  const { data: sale, error: saleError } = await admin.from("sales")
    .select("id,invoice_number,total,amount_paid,sale_status")
    .eq("id", payment.sale_id).eq("company_id", payment.company_id).maybeSingle();
  if (saleError || !sale || sale.sale_status !== "completed") return json({ error: "Linked sale was not found" }, 404);
  if (Number(payment.amount) > Number(sale.total) - Number(sale.amount_paid)) return json({ error: "Payment exceeds the remaining invoice balance" }, 400);

  const env = (Deno.env.get("DARAJA_ENV") || "sandbox").toLowerCase();
  const base = env === "production" ? "https://api.safaricom.co.ke" : "https://sandbox.safaricom.co.ke";
  const consumerKey = Deno.env.get("DARAJA_CONSUMER_KEY");
  const consumerSecret = Deno.env.get("DARAJA_CONSUMER_SECRET");
  const shortcode = Deno.env.get("DARAJA_SHORTCODE");
  const passkey = Deno.env.get("DARAJA_PASSKEY");
  const callbackToken = Deno.env.get("DARAJA_CALLBACK_TOKEN");
  if (!consumerKey || !consumerSecret || !shortcode || !passkey || !callbackToken) {
    return json({ error: "Daraja is not configured yet. Add the Daraja credentials and callback token in Supabase Edge Function secrets." }, 503);
  }

  try {
    const basic = btoa(consumerKey + ":" + consumerSecret);
    const tokenRes = await fetch(base + "/oauth/v1/generate?grant_type=client_credentials", {
      headers: { Authorization: "Basic " + basic },
    });
    const tokenData = await tokenRes.json();
    if (!tokenRes.ok || !tokenData.access_token) throw new Error("Daraja OAuth failed: " + (tokenData.errorMessage || tokenRes.status));

    const timestamp = darajaTimestamp();
    const password = btoa(shortcode + passkey + timestamp);
    const callback = url + "/functions/v1/daraja-callback?token=" + encodeURIComponent(callbackToken);
    const payload = {
      BusinessShortCode: shortcode,
      Password: password,
      Timestamp: timestamp,
      TransactionType: "CustomerPayBillOnline",
      Amount: Math.round(Number(payment.amount)),
      PartyA: phone,
      PartyB: shortcode,
      PhoneNumber: phone,
      CallBackURL: callback,
      AccountReference: String(sale.invoice_number).slice(0, 12),
      TransactionDesc: ("Payment " + sale.invoice_number).slice(0, 13),
    };
    if (Number(payment.amount) < 1) throw new Error("M-Pesa STK Push amount must be at least KSh 1.");
    const stkRes = await fetch(base + "/mpesa/stkpush/v1/processrequest", {
      method: "POST",
      headers: { Authorization: "Bearer " + tokenData.access_token, "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    const stkData = await stkRes.json();
    if (!stkRes.ok || String(stkData.ResponseCode) !== "0" || !stkData.CheckoutRequestID) {
      throw new Error(stkData.errorMessage || stkData.ResponseDescription || "Daraja did not accept the STK Push request.");
    }
    const { error: updateError } = await admin.from("payments").update({
      daraja_checkout_request_id: stkData.CheckoutRequestID,
      daraja_merchant_request_id: stkData.MerchantRequestID || null,
      daraja_phone: phone,
      daraja_result_desc: stkData.ResponseDescription || "STK Push sent",
    }).eq("id", payment.id).eq("status", "pending").is("daraja_checkout_request_id", null);
    if (updateError) throw new Error("STK Push was sent but the request could not be saved. Contact the administrator before retrying.");
    return json({ ok: true, message: "M-Pesa payment request sent to " + phone + ". Ask the customer to enter their M-Pesa PIN.", checkout_request_id: stkData.CheckoutRequestID, customer_message: stkData.CustomerMessage || null });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : "Daraja request failed" }, 502);
  }
});