import { supabase } from "./supabase.js";
export { supabase };
export const money = value => "KSh " + Number(value || 0).toLocaleString("en-KE", {minimumFractionDigits:2, maximumFractionDigits:2});
export const esc = value => String(value ?? "").replace(/[&<>"']/g, ch => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[ch]));
let workspacePromise=null;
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
    const company=(companies||[]).find(c=>c.id===saved)||(companies||[])[0]||null;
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
  const links = [["index.html","Home"],["dashboard.html","Dashboard"],["holidays.html","National Holidays"],["pos.html","POS"],["inventory.html","Inventory"],["stock-adjustments.html","Stock Adjustments"],["purchases.html","Purchases"],["customers.html","Customers"],["sales.html","Sales"],["debts.html","Debts"],["expenses.html","Expenses"],["discounts.html","Discounts"],["payments.html","Payments"],["transaction-verification.html","Verify M-Pesa"],["returns.html","Returns"],["savings.html","Savings"],["reports.html","Reports"],["users.html","Users"],["settings.html","Settings"],["control-room.html","Control Room"],["messaging.html","Messaging"],["records-vault.html","Records Backup"],["sync-center.html","Sync Status"]];
  return links.map(([href,label]) => '<a '+(active===href?'aria-current="page" ':'')+'href="'+href+'">'+label+'</a>').join("");
}