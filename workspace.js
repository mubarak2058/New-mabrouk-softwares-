import { supabase } from "./supabase.js";
export { supabase };
export const money = value => "KSh " + Number(value || 0).toLocaleString("en-KE", {minimumFractionDigits:2, maximumFractionDigits:2});
export const esc = value => String(value ?? "").replace(/[&<>"']/g, ch => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[ch]));
let workspacePromise=null;

// When an account has more than one company, keep the saved workspace if it
// already contains records. Otherwise prefer the active company with real
// operating data, so a newly-created empty workspace does not hide existing records.
async function companyActivityScore(companyId) {
  const tables = ["customers", "products", "sales", "purchases"];
  const counts = await Promise.all(tables.map(async table => {
    const { count, error } = await supabase
      .from(table)
      .select("id", { count: "exact", head: true })
      .eq("company_id", companyId);
    return error ? 0 : Number(count || 0);
  }));
  return counts.reduce((total, count) => total + count, 0);
}

export async function chooseWorkspaceCompany(companies, savedId) {
  const list = Array.isArray(companies) ? companies.filter(Boolean) : [];
  if (!list.length) return null;
  if (list.length === 1) return list[0];

  const ranked = await Promise.all(list.map(async company => ({
    company,
    score: await companyActivityScore(company.id)
  })));

  const saved = ranked.find(item => item.company.id === savedId);
  if (saved && saved.score > 0) return saved.company;

  const best = ranked.slice().sort((a, b) =>
    b.score - a.score ||
    String(a.company.name || "").localeCompare(String(b.company.name || ""))
  )[0];

  if (best && best.score > 0) return best.company;
  return saved?.company || list.slice().sort((a, b) =>
    String(a.name || "").localeCompare(String(b.name || ""))
  )[0];
}
export async function getWorkspace() {
  if(workspacePromise)return workspacePromise;
  workspacePromise=(async()=>{
    const {data:{session},error:sessionError}=await supabase.auth.getSession();
    const user=session?.user||null;
    if(sessionError||!user){location.replace("./login.html");throw new Error("Please sign in again.");}
    // auth.js already loads memberships for access control; reuse that result.
    let memberships=window.__mtMemberships;
    if(!Array.isArray(memberships)){
      const {data,error}=await supabase.from("company_memberships").select("id,company_id,role,status,permissions").eq("user_id",user.id).eq("status","active");
      if(error)throw error;
      memberships=data||[];
      window.__mtMemberships=memberships;
    }
    const ids=memberships.map(m=>m.company_id);
    if(!ids.length)return {user,memberships:[],companies:[],company:null,member:null};
    const {data:companies,error:companyError}=await supabase.from("companies")
      .select("id,name,currency,phone,email,country,timezone,status").in("id",ids).eq("status","active").order("name");
    if(companyError)throw companyError;
    const saved=localStorage.getItem("mt_supabase_company");
    const company=await chooseWorkspaceCompany(companies||[],saved);
    const member=company?memberships.find(m=>m.company_id===company.id):null;
    if(company)localStorage.setItem("mt_supabase_company",company.id);
    return {user,memberships,companies:companies||[],company,member};
  })();
  try{return await workspacePromise;}catch(error){workspacePromise=null;throw error;}
}
export function showStatus(id, message, good=false) {
  const el = document.getElementById(id);
  if (!el) return;
  el.textContent = message;
  el.style.color = good ? "#16733b" : "#a20c2c";
}
export function nav(active="") {
  const links = [["index.html","Home",null],["dashboard.html","Dashboard","reports.read"],["holidays.html","National Holidays","reports.read"],["pos.html","POS","pos.open"],["inventory.html","Inventory","stock.read"],["stock-adjustments.html","Stock Adjustments","stock.write"],["purchases.html","Purchases","purchases.read"],["customers.html","Customers","customers.read"],["sales.html","Sales","sales.read"],["debts.html","Debts","credit.read"],["expenses.html","Expenses","expenses.read"],["cash-management.html","Cash Management","cash.read"],["discounts.html","Discounts","discounts.read"],["payments.html","Payments","payments.read"],["transaction-verification.html","Verify M-Pesa","pos.mpesa.verify"],["returns.html","Returns","refunds.read"],["savings.html","Savings","savings.read"],["reports.html","Reports","reports.read"],["users.html","Users","users.read"],["settings.html","Settings","settings.read"],["control-room.html","Control Room","control_room.manage"],["messaging.html","Messaging","control_room.manage"],["records-vault.html","Records Backup","control_room.manage"],["sync-center.html","Sync Status","control_room.manage"]];
  const memberships=Array.isArray(window.__mtMemberships)?window.__mtMemberships:[];
  const selected=localStorage.getItem("mt_supabase_company");
  const member=memberships.find(m=>m.company_id===selected)||memberships[0]||null;
  const owner=["owner","admin"].includes(String(member?.role||"").toLowerCase());
  return links.filter(([href, ,permission])=>!permission||owner||(member?.permissions?.[permission]===true&&member?.permissions?.["visibility."+permission]===true))
    .map(([href,label]) => '<a '+(active===href?'aria-current="page" ':'')+'href="'+href+'">'+label+'</a>').join("");
}