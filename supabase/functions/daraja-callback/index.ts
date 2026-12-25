import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.121.0";

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
function same(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ ResultCode: 1, ResultDesc: "Method not allowed" }, 405);
  const expected = Deno.env.get("DARAJA_CALLBACK_TOKEN") || "";
  const supplied = new URL(req.url).searchParams.get("token") || "";
  if (!expected || !same(expected, supplied)) return json({ ResultCode: 1, ResultDesc: "Unauthorized callback" }, 401);

  let body: any;
  try { body = await req.json(); } catch { return json({ ResultCode: 1, ResultDesc: "Invalid callback body" }, 400); }
  const stk = body?.Body?.stkCallback;
  if (!stk?.CheckoutRequestID) return json({ ResultCode: 1, ResultDesc: "CheckoutRequestID missing" }, 400);
  const resultCode = Number(stk.ResultCode);
  const items = stk.CallbackMetadata?.Item || [];
  const val = (name: string) => items.find((x: any) => x.Name === name)?.Value;
  const amount = val("Amount") == null ? null : Number(val("Amount"));
  const receipt = val("MpesaReceiptNumber") == null ? null : String(val("MpesaReceiptNumber"));
  const phone = val("PhoneNumber") == null ? null : String(val("PhoneNumber"));
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  const { data: result, error } = await admin.rpc("complete_daraja_payment", {
    p_checkout_request_id: String(stk.CheckoutRequestID),
    p_result_code: resultCode,
    p_result_desc: String(stk.ResultDesc || ""),
    p_amount: amount,
    p_receipt: receipt,
    p_phone: phone,
  });
  if (error) {
    console.error("Daraja callback validation failed:", error.message);
    return json({ ResultCode: 0, ResultDesc: "Callback received; payment requires review" });
  }

  if (result?.ok && result.sale_id && !result.already_processed) {
    try {
      const { data: sale } = await admin.from("sales")
        .select("id,company_id,invoice_number,customer_id,customer_name,total,amount_paid,companies(name)")
        .eq("id", result.sale_id).maybeSingle();
      if (sale?.customer_id) {
        const { data: customer } = await admin.from("customers")
          .select("name,phone,email").eq("id", sale.customer_id).eq("company_id", sale.company_id).maybeSingle();
        if (customer && (customer.phone || customer.email)) {
          const paid = Number(sale.amount_paid || 0);
          const total = Number(sale.total || 0);
          const name = customer.name || sale.customer_name || "Customer";
          const message = "Dear " + name + ", thank you for shopping with " + (sale.companies?.name || "MABROUK TRADER'S") + "! Invoice: " + sale.invoice_number + ". Amount paid: KSh " + paid.toFixed(2) + ". Invoice total: KSh " + total.toFixed(2) + ". Balance: KSh " + Math.max(0, total - paid).toFixed(2) + ". We appreciate your business.";
          const rows: any[] = [];
          if (customer.phone) rows.push({ company_id: sale.company_id, sale_id: sale.id, invoice_number: sale.invoice_number, channel: "sms", recipient: customer.phone, customer_name: name, message });
          if (customer.email) rows.push({ company_id: sale.company_id, sale_id: sale.id, invoice_number: sale.invoice_number, channel: "email", recipient: customer.email, customer_name: name, message });
          const { error: queueError } = await admin.from("customer_message_outbox").upsert(rows, { onConflict: "sale_id,channel", ignoreDuplicates: true });
          if (!queueError) {
            const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
            const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
            await fetch(supabaseUrl + "/functions/v1/send-customer-messages", {
              method: "POST",
              headers: { Authorization: "Bearer " + serviceKey, apikey: serviceKey, "Content-Type": "application/json" },
              body: JSON.stringify({ sale_id: sale.id }),
            }).catch(() => null);
          }
        }
      }
    } catch (e) {
      console.error("Daraja customer receipt queue failed:", e);
    }
  }
  return json({ ResultCode: 0, ResultDesc: "Accepted" });
});