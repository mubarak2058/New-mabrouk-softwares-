import { supabase } from "./supabase.js";

const pageLabels = {
  "index.html": "Home",
  "dashboard.html": "Dashboard",
  "pos.html": "POS",
  "inventory.html": "Inventory",
  "stock-adjustments.html": "Stock Adjustments",
  "purchases.html": "Purchases",
  "customers.html": "Customers",
  "sales.html": "Sales",
  "debts.html": "Customer Debts",
  "expenses.html": "Expenses",
  "discounts.html": "Discounts",
  "payments.html": "Payments",
  "transaction-verification.html": "Payment Verification",
  "returns.html": "Returns",
  "savings.html": "Savings",
  "reports.html": "Reports",
  "users.html": "Staff Management",
  "settings.html": "Settings",
  "control-room.html": "Control Room",
  "messaging.html": "Messaging",
  "records-vault.html": "Records Backup",
  "sync-center.html": "Sync Status"
};

function makeUuid() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, c => {
    const r = Math.random() * 16 | 0;
    return (c === "x" ? r : (r & 3 | 8)).toString(16);
  });
}

function deviceLabel() {
  const ua = navigator.userAgent || "";
  if (/ipad|tablet|sm-t\d/i.test(ua)) return "Tablet";
  if (/mobi|android|iphone|ipod/i.test(ua)) return "Phone";
  return "Computer";
}

export function startStaffPresence(session, membership) {
  if (!session?.user?.id || !membership?.company_id) return;
  const companyId = membership.company_id;
  const userId = session.user.id;
  const keyName = "mt_staff_presence_session_" + companyId + "_" + userId;
  const startedName = keyName + "_started";
  let sessionKey = sessionStorage.getItem(keyName);
  if (!sessionKey) {
    sessionKey = makeUuid();
    sessionStorage.setItem(keyName, sessionKey);
    sessionStorage.setItem(startedName, new Date().toISOString());
  }
  let sessionStartedAt = sessionStorage.getItem(startedName);
  if (!sessionStartedAt || Number.isNaN(Date.parse(sessionStartedAt))) {
    sessionStartedAt = new Date().toISOString();
    sessionStorage.setItem(startedName, sessionStartedAt);
  }

  const filename = (location.pathname.split("/").pop() || "index.html").toLowerCase();
  const activePage = pageLabels[filename] || "Other";
  const device = deviceLabel();
  let busy = false;
  let stopped = false;

  window.__mtPresenceContext = { companyId, userId, sessionKey };

  const heartbeat = async () => {
    if (busy || stopped || !navigator.onLine) return;
    busy = true;
    try {
      const { error } = await supabase.from("staff_presence").upsert({
        company_id: companyId,
        user_id: userId,
        session_key: sessionKey,
        session_started_at: sessionStartedAt,
        last_seen: new Date().toISOString(),
        active_page: activePage,
        device_label: device
      }, { onConflict: "company_id,user_id,session_key" });
      if (error) throw error;
    } catch (error) {
      console.warn("Staff online status could not be updated:", error?.message || error);
    } finally {
      busy = false;
    }
  };

  heartbeat();
  const timer = window.setInterval(heartbeat, 20000);
  return () => {
    stopped = true;
    window.clearInterval(timer);
  };
}

export async function stopStaffPresence() {
  const context = window.__mtPresenceContext;
  if (!context) return;
  try {
    const { error } = await supabase.from("staff_presence").delete()
      .eq("company_id", context.companyId)
      .eq("user_id", context.userId)
      .eq("session_key", context.sessionKey);
    if (error) throw error;
  } catch (error) {
    console.warn("Could not close staff presence session:", error?.message || error);
  }
  window.__mtPresenceContext = null;
}
