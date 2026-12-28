import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (name) => fs.readFileSync(path.join(root, name), "utf8");

const control = read("control-room.html");
const platform = read("platform-control-room.html");
const auth = read("auth.js");
const workspace = read("workspace.js");
const index = read("index.html");
const customers = read("customers.html");
const pos = read("pos.html");
const staffPage = read("users.html");
const staffFunction = read("supabase/functions/create-staff-account/index.ts");
const recordsVault = read("records-vault.html");
const dashboard = read("dashboard.html");
const messageFunction = read("supabase/functions/send-customer-messages/index.ts");
const salesPage = read("sales.html");
const reportsPage = read("reports.html");
const realtimeMigration = read("supabase/migrations/20261227040000_publish_sale_items_and_refunds_realtime.sql");
const purchasesPage = read("purchases.html");
const purchaseRealtimeMigration = read("supabase/migrations/20261227040048_publish_purchase_items_and_suppliers_realtime.sql");
const debtsPage = read("debts.html");
const expensesPage = read("expenses.html");
const discountsPage = read("discounts.html");
const paymentsPage = read("payments.html");
const savingsPage = read("savings.html");
const returnsPage = read("returns.html");
const verificationPage = read("transaction-verification.html");
const usersPage = read("users.html");
const controlRoomPage = read("control-room.html");
const staffControlRealtimeMigration = read("supabase/migrations/20261227040629_publish_staff_and_control_room_realtime.sql");
const auditMigration = read("supabase/migrations/20261225182328_lock_audit_logs_to_server_writes.sql");

const checks = [
  ["Company Control Room uses the signed-in Supabase workspace", control.includes('getWorkspace()') && control.includes('w.company.id')],
  ["Company Control Room scopes its records and audit log by company", control.includes('.eq("company_id",c)') && control.includes('from("audit_logs")')],
  ["Platform Control Room checks platform-owner status on the server", platform.includes('rpc("is_platform_admin")') && platform.includes('rpc("platform_company_overview")')],
  ["Company activation and suspension use the guarded database function", platform.includes('rpc("set_company_status"')],
  ["Page access is checked against active company membership permissions", auth.includes('from("company_memberships")') && auth.includes('activeMembership?.permissions?.[required]===true')],
  ["Shared navigation keeps a persistent side menu and a separate POS layout", auth.includes("mtMenuToggle") && auth.includes("mtExpandToggle") && auth.includes("mtSideMenu") && auth.includes("if(isPOS){")],
  ["Optional full-screen mode hides the side menu and restores full content width", auth.includes('mt-expanded body{padding-left:0!important}') && auth.includes('mt-expanded #mtSideMenu{transform:translateX(-105%)!important;visibility:hidden!important') && auth.includes('mt-expanded #mtExpandToggle{position:fixed!important') && auth.includes('⛶ Exit full screen')],
  ["Side navigation remains open on every non-POS page and does not close on navigation", auth.includes('if(isPOS){') && auth.includes('document.documentElement.classList.remove("mt-sidebar-collapsed","mt-expanded")') && auth.includes('html.mt-module-workspace #mtSideMenu{transform:none;') && auth.includes('drawer.classList.add("mt-open");shade.classList.remove("mt-open");')],
  ["POS does not receive the shared side-menu button or full-screen control", auth.includes('html.mt-pos-workspace #mtMenuToggle') && auth.includes('html.mt-pos-workspace #mtExpandToggle') && auth.includes('if(isPOS){')],
  ["Responsive navigation stays pinned beside the page on smaller screens", auth.includes('window.matchMedia("(max-width:1100px)")') && auth.includes(':root{--mt-sidebar-width:clamp(144px,38vw,240px)}') && auth.includes('html.mt-module-workspace #mtSideMenu{width:var(--mt-sidebar-width)!important;max-width:var(--mt-sidebar-width)!important;transform:none!important}')],
  ["Workspace selection is restricted to the signed-in user's memberships", workspace.includes('eq("user_id",user.id)') && workspace.includes('eq("status","active")')],
  ["Changing companies reloads Home so navigation and permission context match the selected company", index.includes('if(saved!==currentCompany){location.replace("./index.html");return}') && index.includes('window.__mtClearUnsavedChanges?.();location.reload()')],
  ["Customers and Home select a populated workspace when the saved one is empty", workspace.includes("chooseWorkspaceCompany") && workspace.includes("companyActivityScore") && index.includes("chooseWorkspaceCompany(companies,saved)") && customers.includes("getWorkspace()")],
  ["Customers displays an accurate Supabase connection state", customers.includes("☁ Supabase connected") && customers.includes("☁ Connection needs attention")],
  ["POS checkout uses the guarded atomic sale function", pos.includes('rpc("complete_pos_sale"')],
  ["POS product lookup supports name, SKU and barcode search", pos.includes('id="search"') && pos.includes('p.sku') && pos.includes('p.barcode')],
  ["Cart is displayed directly below product search", pos.indexOf('id="cart"') > pos.indexOf('id="search"') && pos.indexOf('id="cart"') < pos.indexOf('id="products"')],
  ["Duplicate M-Pesa attempts are sent to the manager alert function", pos.includes('rpc("report_duplicate_mpesa_attempt"')],
  ["Customer invoice messages are queued and sent through the protected Edge Function", pos.includes('customer_message_outbox') && pos.includes('functions.invoke("send-customer-messages"')],
  ["Audit log writes are restricted to guarded server-side functions", auditMigration.includes("revoke insert, update, delete") && auditMigration.includes("grant select on table public.audit_logs to authenticated")],
  ["Every staff role can use a module only when its permission and visibility are both enabled, with no hidden role-based override", auth.includes("Every staff role follows the exact permissions saved on its company membership.") && auth.includes('activeMembership?.permissions?.[required]===true&&activeMembership?.permissions?.["visibility."+required]===true') && auth.includes('activeMembership?.permissions?.[permission]===true&&activeMembership?.permissions?.["visibility."+permission]===true') && !auth.includes("cashierAllowedPages")],
  ["Navigation explains missing membership or unassigned module access without exposing protected links", auth.includes("No active company access is assigned to this login.") && auth.includes("No modules have been assigned to this account yet.") && auth.includes("Access could not be checked.")],
  ["Module workspace removes the unused legacy sidebar grid column", auth.includes("html.mt-module-workspace .layout{display:block!important;grid-template-columns:minmax(0,1fr)!important}")],
  ["Cashiers cannot see owner dashboard figures or the unfiltered legacy sidebar", !read("index.html").includes('src="./app-nav.js"') && read("index.html").includes('panels.forEach((panel,index)=>{panel.hidden=index!==1;})')],
  ["All signed-in staff receive a greeting using their profile name when available", auth.includes('from("profiles").select("full_name")') && auth.includes("Welcome to MABROUK")],
  ["POS keeps a manual Print Receipt button and automatic printing after a completed sale", pos.includes('id="printReceipt"') && pos.includes("autoPrintWindow.print()") && !/Print Last Receipt/i.test(pos)],
  ["Staff roles and individual permissions remain editable by the Owner", read("users.html").includes("data-role-save") && read("users.html").includes('rpc("update_company_member"')],
  ["Messaging and Records Backup use their own owner-controlled permissions and visibility switches", auth.includes('"messaging.html":"messaging.send"') && auth.includes('"records-vault.html":"records.backup"') && read("users.html").includes('["messaging.send","Messaging"]') && read("users.html").includes('["records.backup","Records Backup"]')],
  ["The Owner sets and confirms the initial staff password", staffPage.includes('id="password"') && staffPage.includes('id="passwordConfirm"') && staffPage.includes('password!==passwordConfirm')],
  ["New staff passwords are created through Supabase Auth and are not stored in business rows", staffFunction.includes("admin.auth.admin.createUser") && staffFunction.includes("password: initialPassword") && staffFunction.includes("email_confirm: true")],
  ["Staff login deletion refuses to remove accounts that belong to other companies", read("supabase/functions/delete-staff-account/index.ts").includes('.neq("company_id", company_id)') && read("supabase/functions/delete-staff-account/index.ts").includes("single-company staff screen cannot delete a shared login")],
  ["SMS configuration checks and user-triggered sends require messaging.send permission", messageFunction.includes("function canSendMessages") && messageFunction.includes('membership.permissions?.["messaging.send"] === true') && messageFunction.includes("You do not have permission to send customer messages.") && messageFunction.includes("You do not have permission to check messaging settings.")],
  ["Staff reports deduplicate historical name-only sales against active cashier profiles", reportsPage.includes("normalizeStaffName") && reportsPage.includes("nameToId") && reportsPage.includes("function salesForStaff(who)") && reportsPage.includes("s.salesperson_id===who||(!s.salesperson_id&&!!key&&normalizeStaffName(s.salesperson_name)===key)")],
  ["Adding an existing staff login preserves its saved full name when the name field is blank", staffFunction.includes("if (fullName) profileRecord.full_name = fullName") && staffFunction.includes("profileRecord")],
  ["Records Vault backup includes company message history, duplicate M-Pesa alerts and cash till sessions", recordsVault.includes("\"customer_message_outbox\"") && recordsVault.includes("\"mpesa_duplicate_alerts\"") && recordsVault.includes("\"cash_sessions\"") && recordsVault.includes("\"cash_movements\"") && recordsVault.includes("backup_format_version:3")],
  ["Records Vault clearly states that its manual export is not an automatic backup or restore tool", recordsVault.includes("not an automatic scheduled backup or a restore tool")],
  ["Dashboard listens for live sales line-item changes", dashboard.includes('table:"sale_items"') && dashboard.includes("postgres_changes")],
  ["Sales History listens for live refund changes", salesPage.includes('"refunds"') && salesPage.includes("postgres_changes")],
  ["Realtime publication contains the sale-line and refund tables used by live screens", realtimeMigration.includes("ADD TABLE public.sale_items, public.refunds")],
  ["Purchases refresh when another authorized user changes suppliers, purchases, items or payments", purchasesPage.includes("function subscribeLive()") && purchasesPage.includes('["products","suppliers","purchases","purchase_items","payments"]')],
  ["Realtime publication contains the tables used by live Purchases", purchaseRealtimeMigration.includes("ADD TABLE public.purchase_items, public.suppliers")],
  ["Debts refreshes live sales and payment changes", debtsPage.includes('subscribeLive(["sales","payments"]')],
  ["Expenses refreshes live expense changes", expensesPage.includes('subscribeLive(["expenses"]')],
  ["Discounts refreshes live discount changes", discountsPage.includes('subscribeLive(["discounts"]')],
  ["Payments refreshes live payment changes", paymentsPage.includes('subscribeLive(["payments"]')],
  ["Savings refreshes live account and ledger changes", savingsPage.includes('subscribeLive(["savings_accounts","savings_transactions"]')],
  ["Returns refreshes live sales, refund and stock changes", returnsPage.includes('subscribeLive(["sales","refunds","sale_items","stock_movements"]')],
  ["M-Pesa verification refreshes live payment and sale changes", verificationPage.includes('subscribeLive(["payments","sales"]')],
  ["Staff Management receives live updates for the company's online sessions", usersPage.includes('table:"staff_presence"') && usersPage.includes("subscribePresenceRealtime()")],
  ["Control Room refreshes its company status, audit and SMS queue from Realtime", controlRoomPage.includes("subscribeControlRoomRealtime()") && controlRoomPage.includes('"customer_message_outbox"')],
  ["Realtime publication includes staff presence, audit, memberships and message outbox", staffControlRealtimeMigration.includes("ADD TABLE public.staff_presence, public.audit_logs, public.company_memberships, public.customer_message_outbox")]
];

let failed = 0;
for (const [label, passed] of checks) {
  console.log(`${passed ? "PASS" : "FAIL"} · ${label}`);
  if (!passed) failed++;
}
console.log(`\nMABROUK Supabase safety checks: ${checks.length - failed}/${checks.length} passed.`);
if (failed) process.exit(1);
