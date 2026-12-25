import { supabase } from "./supabase.js";
const page=(location.pathname.split("/").pop()||"index.html").toLowerCase();
const isLogin=page==="login.html";
let idleTimer,lastActivity=Date.now();
const IDLE_MS=30*60*1000;
function redirectLogin(){ if(!isLogin) location.replace("./login.html"); }
let session=null,activeMembership=null;
try {
  const result=await supabase.auth.getSession();
  session=result.data?.session||null;
  if(result.error) console.warn("Session check:",result.error.message);
} catch(error) {
  console.error("Could not check Supabase session:",error);
}
document.documentElement.classList.add("mt-auth-ready");
if(!session&&!isLogin) redirectLogin();

const pagePermission={
  "dashboard.html":"reports.read","pos.html":"pos.open","inventory.html":"products.read",
  "stock-adjustments.html":"stock.write","purchases.html":"purchases.read","customers.html":"customers.read",
  "sales.html":"sales.read","debts.html":"credit.read","expenses.html":"expenses.read",
  "discounts.html":"discounts.read","payments.html":"payments.read","transaction-verification.html":"pos.mpesa.verify",
  "returns.html":"refunds.read","savings.html":"savings.read","reports.html":"reports.read",
  "users.html":"users.read","settings.html":"settings.read","control-room.html":"control_room.manage",
  "messaging.html":"messaging.send","records-vault.html":"records.backup","sync-center.html":"settings.read"
};
if(session&&!isLogin){
  try{
    const{data,error}=await supabase.from("company_memberships").select("company_id,role,permissions").eq("user_id",session.user.id).eq("status","active");
    if(error)throw error;
    const savedCompany=localStorage.getItem("mt_supabase_company");
    activeMembership=(data||[]).find(m=>m.company_id===savedCompany)||(data||[])[0]||null;
    const required=pagePermission[page];
    const allowed=!required||activeMembership?.role==="owner"||activeMembership?.permissions?.[required]===true;
    if(!allowed)location.replace("./index.html?access=denied");
  }catch(error){
    console.warn("Access permission check failed:",error);
    if(page!=="index.html")location.replace("./login.html");
  }
}
// Keep the login form stable while Supabase restores an existing session.
// The login page itself redirects after a successful sign-in.
if(session&&!isLogin){
  const touch=()=>{
    lastActivity=Date.now();
    clearTimeout(idleTimer);
    idleTimer=setTimeout(async()=>{
      if(Date.now()-lastActivity>=IDLE_MS){
        await supabase.auth.signOut();
        location.replace("./login.html?reason=idle");
      }
    },IDLE_MS+100);
  };
  ["pointerdown","keydown","touchstart","scroll"].forEach(type=>document.addEventListener(type,touch,{passive:true}));
  touch();
}
supabase.auth.onAuthStateChange((event,next)=>{
  if(!next&&!isLogin) redirectLogin();
  // Only redirect on a real sign-in action, not INITIAL_SESSION restoration.
  if(event==="SIGNED_IN"&&next&&isLogin) location.replace("./index.html");
});

/* Shared navigation and workspace sizing across authenticated modules. */
if(session && !isLogin && !document.getElementById("mtSideMenu")){
  const isPOS=page==="pos.html";
  const links=[
    ["index.html","Home"],["dashboard.html","Dashboard"],["pos.html","POS"],
    ["inventory.html","Inventory"],["stock-adjustments.html","Stock Adjustments"],
    ["purchases.html","Purchases"],["customers.html","Customers"],["sales.html","Sales"],
    ["debts.html","Debts"],["expenses.html","Expenses"],["discounts.html","Discounts"],
    ["payments.html","Payments"],["transaction-verification.html","Verify M-Pesa"],
    ["returns.html","Returns"],["savings.html","Savings"],["reports.html","Reports"],
    ["users.html","Staff Management"],["settings.html","Settings"],
    ["control-room.html","Control Room"],["messaging.html","Messaging"],
    ["records-vault.html","Records Backup"],["sync-center.html","Sync Status"]
  ];
  document.documentElement.classList.add(isPOS?"mt-pos-workspace":"mt-module-workspace");
  const css=document.createElement("style");css.id="mtSideMenuStyles";css.textContent="#mtMenuToggle{display:inline-flex!important;align-items:center;justify-content:center;gap:7px;min-height:38px;padding:8px 12px;margin:0 8px 0 0;border:1px solid #c90024;border-radius:9px;background:#fff!important;color:#c90024!important;font-weight:800;font-size:14px;cursor:pointer;z-index:12001}\n#mtExpandToggle{display:inline-flex;align-items:center;justify-content:center;min-height:36px;padding:7px 11px;margin:0 8px;border:1px solid #fff;border-radius:9px;background:#fff!important;color:#c90024!important;font-weight:800;cursor:pointer}\n#mtMenuShade{position:fixed;inset:0;background:rgba(20,0,5,.48);z-index:12000;opacity:0;visibility:hidden;transition:opacity .2s}\n#mtMenuShade.mt-open{opacity:1;visibility:visible}\n#mtSideMenu{position:fixed;inset:0 auto 0 0;width:260px;height:100dvh;background:#fff;z-index:12002;box-shadow:5px 0 24px rgba(30,0,8,.12);transform:translateX(-105%);transition:transform .22s ease;display:flex;flex-direction:column;padding:14px 12px;overflow-y:auto}\n#mtSideMenu.mt-open{transform:translateX(0)}\n#mtSideMenu .mt-menu-head{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px 5px 14px;border-bottom:1px solid #f0d5da;margin-bottom:10px}\n#mtSideMenu .mt-menu-title{font-weight:900;color:#c90024;font-size:15px}\n#mtSideMenu .mt-menu-close{border:0;background:#ffe5e9;color:#780018;border-radius:8px;padding:8px 12px;font-size:20px}\n#mtSideMenu a{display:flex;align-items:center;padding:10px 12px;margin:2px 0;border-radius:9px;color:#211719;text-decoration:none;font-size:13px;font-weight:700}\n#mtSideMenu a:hover,#mtSideMenu a[aria-current=page]{background:#c90024;color:#fff}\n#mtSideMenu .mt-menu-logout{margin-top:12px;border-top:1px solid #f0d5da;padding-top:14px;color:#c90024}\nhtml.mt-module-workspace body{padding-left:260px;transition:padding-left .2s}\nhtml.mt-module-workspace.mt-expanded body{padding-left:0}\nhtml.mt-module-workspace #mtSideMenu{transform:none;box-shadow:2px 0 14px rgba(30,0,8,.08)}\nhtml.mt-module-workspace.mt-expanded #mtSideMenu{transform:translateX(-105%)}\nhtml.mt-module-workspace #mtSideMenu .mt-menu-close{display:none}\nhtml.mt-module-workspace.mt-expanded #mtSideMenu .mt-menu-close{display:block}\nhtml.mt-module-workspace nav#nav{display:none!important}\nhtml.mt-module-workspace .layout>aside:not(#mtSideMenu){display:none!important}\nhtml.mt-pos-workspace body{padding-left:0!important}\nhtml.mt-pos-workspace #mtSideMenu{transform:translateX(-105%)}\nhtml.mt-pos-workspace #mtSideMenu.mt-open{transform:translateX(0)}\n@media(max-width:760px){html.mt-module-workspace body{padding-left:0}html.mt-module-workspace #mtSideMenu{transform:translateX(-105%)}html.mt-module-workspace #mtSideMenu.mt-open{transform:translateX(0)}html.mt-module-workspace #mtSideMenu .mt-menu-close{display:block}#mtExpandToggle{font-size:12px;padding:7px 9px}}\n@media print{#mtMenuToggle,#mtExpandToggle,#mtSideMenu,#mtMenuShade{display:none!important}html.mt-module-workspace body{padding-left:0!important}}";
  document.head.append(css);
  const toggle=document.createElement("button");toggle.id="mtMenuToggle";toggle.type="button";toggle.setAttribute("aria-expanded","false");toggle.setAttribute("aria-controls","mtSideMenu");toggle.innerHTML="☰ <span>Menu</span>";
  const expand=document.createElement("button");expand.id="mtExpandToggle";expand.type="button";expand.textContent="⛶ Full screen";expand.setAttribute("aria-pressed","false");
  const header=document.querySelector("header");
  if(header){header.insertBefore(toggle,header.firstChild);if(!isPOS)header.insertBefore(expand,toggle.nextSibling);}
  else{document.body.insertBefore(toggle,document.body.firstChild);if(!isPOS)document.body.insertBefore(expand,toggle.nextSibling);}
  const visibleLinks=links.filter(([href])=>!pagePermission[href]||activeMembership?.role==="owner"||activeMembership?.permissions?.[pagePermission[href]]===true);
  const shade=document.createElement("div");shade.id="mtMenuShade";
  const drawer=document.createElement("aside");drawer.id="mtSideMenu";drawer.setAttribute("aria-label","Main navigation");
  drawer.innerHTML='<div class="mt-menu-head"><span class="mt-menu-title">MABROUK SOFTWARES</span><button class="mt-menu-close" type="button" aria-label="Close menu">×</button></div>'+
    visibleLinks.map(([href,label])=>'<a href="./'+href+'" '+(page===href?'aria-current="page"':'')+'>'+label+'</a>').join("")+
    '<a class="mt-menu-logout" href="./login.html" data-logout>⇥ Logout</a>';
  document.body.append(shade,drawer);
  const close=()=>{shade.classList.remove("mt-open");drawer.classList.remove("mt-open");toggle.setAttribute("aria-expanded","false");};
  const open=()=>{shade.classList.add("mt-open");drawer.classList.add("mt-open");toggle.setAttribute("aria-expanded","true");};
  toggle.addEventListener("click",()=>drawer.classList.contains("mt-open")?close():open());
  shade.addEventListener("click",close);drawer.querySelector(".mt-menu-close").addEventListener("click",close);
  drawer.addEventListener("click",e=>{if(e.target.closest("a")&&!e.target.closest("[data-logout]"))close();});
  if(!isPOS)expand.addEventListener("click",()=>{
    const expanded=document.documentElement.classList.toggle("mt-expanded");
    expand.textContent=expanded?"⛶ Exit full screen":"⛶ Full screen";
    expand.setAttribute("aria-pressed",String(expanded));close();
  });
  document.addEventListener("keydown",e=>{if(e.key==="Escape")close();});
}
document.addEventListener("click",async event=>{
  const link=event.target.closest("[data-logout]");
  if(!link)return;
  event.preventDefault();
  await supabase.auth.signOut();
  location.replace("./login.html");
});