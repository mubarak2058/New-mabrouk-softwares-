import { supabase } from "./supabase.js";
import { startStaffPresence, stopStaffPresence } from "./staff-presence.js";
const page=(location.pathname.split("/").pop()||"index.html").toLowerCase();
const isLogin=page==="login.html";
function redirectLogin(){ if(!isLogin) location.replace("./login.html"); }
let session=null,activeMembership=null;
try {
  const result=await supabase.auth.getSession();
  session=result.data?.session||null;
  if(result.error) console.warn("Session check:",result.error.message);
} catch(error) {
  console.error("Could not check Supabase session:",error);
}
/* Protect unfinished form work from accidental refresh, tab close or navigation. */
if(session&&!isLogin){
  let mtHasUnsavedChanges=false;
  const mtMarkUnsaved=event=>{
    const field=event.target;
    if(!(field instanceof HTMLElement))return;
    if(field.matches("input,select,textarea,[contenteditable='true']")&&!field.matches("[type=button],[type=submit],[type=reset],[readonly],[disabled]")){
      mtHasUnsavedChanges=true;
    }
  };
  document.addEventListener("input",mtMarkUnsaved,true);
  document.addEventListener("change",mtMarkUnsaved,true);
  document.addEventListener("submit",()=>{mtHasUnsavedChanges=false;},true);
  window.addEventListener("beforeunload",event=>{
    if(!mtHasUnsavedChanges)return;
    event.preventDefault();
    event.returnValue="";
  });
  window.__mtClearUnsavedChanges=()=>{mtHasUnsavedChanges=false;};
}

if(isLogin)document.documentElement.classList.add("mt-public-page");
const brandStyles=document.createElement("link");brandStyles.rel="stylesheet";brandStyles.href="./premium.css?v=2026-12-26-brand";document.head.append(brandStyles);
if(!session&&!isLogin) redirectLogin();

const pagePermission={
  "index.html":null,"dashboard.html":"reports.read","holidays.html":"reports.read","pos.html":"pos.open","inventory.html":"stock.read",
  "stock-adjustments.html":"stock.write","purchases.html":"purchases.read","customers.html":"customers.read",
  "sales.html":"sales.read","debts.html":"credit.read","expenses.html":"expenses.read","cash-management.html":"cash.read",
  "discounts.html":"discounts.read","payments.html":"payments.read","payment-verification.html":"pos.mpesa.verify","transaction-verification.html":"pos.mpesa.verify",
  "returns.html":"refunds.read","savings.html":"savings.read","reports.html":"reports.read",
  "users.html":"users.read","settings.html":"settings.read","control-room.html":"control_room.manage",
  "platform-control-room.html":"control_room.manage","messaging.html":"messaging.send","records-vault.html":"records.backup","sync-center.html":"control_room.manage"
};
let mtMembershipCheckFailed=false;
let mtCanOpen=href=>{const file=String(href||"").split("?")[0].split("#")[0].split("/").pop().toLowerCase();return ["index.html","login.html","welcome.html","404.html"].includes(file);};
if(session&&!isLogin){
  try{
    const{data,error}=await supabase.from("company_memberships").select("id,company_id,role,status,permissions").eq("user_id",session.user.id).eq("status","active");
    if(error)throw error;
    const savedCompany=localStorage.getItem("mt_supabase_company");
    window.__mtMemberships=data||[];
    activeMembership=(data||[]).find(m=>m.company_id===savedCompany)||(data||[])[0]||null;
    // No active company membership means this account is no longer authorised.
    // Do not allow even the Home dashboard to open for a removed or suspended user.
    if(!(data||[]).length){
      await supabase.auth.signOut({scope:"local"});
      location.replace("./login.html?access=revoked");
      throw new Error("No active company membership. Access revoked.");
    }
    const required=pagePermission[page];
    const publicPages=new Set(["login.html","welcome.html","404.html"]);
    const isOwner=String(activeMembership?.role||"").toLowerCase()==="owner";
    // Every staff role follows the exact permissions saved on its company membership.
    // Role names never silently remove a page that the Owner has explicitly allowed.
    const allowed=publicPages.has(page)||!!activeMembership&&page==="index.html"||!!activeMembership&&!!required&&(isOwner||(activeMembership?.permissions?.[required]===true&&activeMembership?.permissions?.["visibility."+required]===true));
    if(!allowed){document.documentElement.classList.add("mt-access-denied");location.replace("./login.html?access=denied");}
    // Apply the same permission check to every protected link and shortcut.
    mtCanOpen=href=>{const file=String(href||"").split("?")[0].split("#")[0].split("/").pop().toLowerCase();if(["login.html","welcome.html","404.html"].includes(file))return true;if(file==="index.html")return true;const permission=pagePermission[file];return !!activeMembership&&!!permission&&(isOwner||(activeMembership?.permissions?.[permission]===true&&activeMembership?.permissions?.["visibility."+permission]===true));};
    document.querySelectorAll("a[href]").forEach(link=>{if(!mtCanOpen(link.getAttribute("href"))){link.hidden=true;link.setAttribute("aria-hidden","true");link.tabIndex=-1;}});
    if(allowed)document.documentElement.classList.add("mt-access-granted");

  }catch(error){
    mtMembershipCheckFailed=true;
    console.warn("Access permission check failed; access is denied until permissions can be verified:",error);
    // Fail closed on every page: a lookup/network/RLS error must never grant access.
    document.documentElement.classList.add("mt-access-denied");
    document.documentElement.classList.remove("mt-access-granted");
    location.replace("./login.html?access=check-failed");
  }
}
if(session&&!isLogin&&activeMembership&&document.documentElement.classList.contains("mt-access-granted")){
  startStaffPresence(session,activeMembership);
  // Re-check active membership while the page is open. Deletion/suspension
  // removes access even if an old browser session or JWT is still cached.
  let mtAccessCheckBusy=false;
  const mtRecheckAccess=async()=>{
    if(mtAccessCheckBusy)return;
    mtAccessCheckBusy=true;
    try{
      const{data:{user:liveUser},error:authCheckError}=await supabase.auth.getUser();
      if(authCheckError||!liveUser){await supabase.auth.signOut({scope:"local"});location.replace("./login.html?access=revoked");return;}
      const{data:liveMemberships,error:membershipCheckError}=await supabase.from("company_memberships").select("id,company_id,status").eq("user_id",liveUser.id).eq("status","active");
      if(membershipCheckError)throw membershipCheckError;
      if(!Array.isArray(liveMemberships)||liveMemberships.length===0){
        await supabase.auth.signOut({scope:"local"});
        location.replace("./login.html?access=revoked");
      }
    }catch(error){
      // Fail closed: if access cannot be verified, do not leave the protected
      // workspace open on a potentially stale session.
      console.warn("Live access verification failed:",error);
      await supabase.auth.signOut({scope:"local"});
      location.replace("./login.html?access=check-failed");
    }finally{mtAccessCheckBusy=false;}
  };
  const mtAccessTimer=setInterval(mtRecheckAccess,20000);
  window.addEventListener("pagehide",()=>clearInterval(mtAccessTimer),{once:true});
}
supabase.auth.onAuthStateChange((event,next)=>{
  if(!next&&!isLogin) redirectLogin();
  // Only redirect on a real sign-in action, not INITIAL_SESSION restoration.
  if(event==="SIGNED_IN"&&next&&isLogin) location.replace("./index.html");
});

/* Shared navigation and responsive workspace layout.
   POS keeps its own compact navigation and never receives the floating menu control. */
if(session&&!isLogin){
  // Apply the same Bizna-style red/white visual system to every authenticated module.
  // This is presentation-only; it does not change data, permissions, or module logic.
  if(!document.getElementById("mtPremiumStyles")){
    const premium=document.createElement("link");
    premium.id="mtPremiumStyles";
    premium.rel="stylesheet";
    premium.href="./premium.css?v=2026-12-27-system-wide";
    document.head.append(premium);
  }
  const isPOS=page==="pos.html";
  const links=[
    ["index.html","Home"],["dashboard.html","Dashboard"],["holidays.html","National Holidays"],["pos.html","POS"],
    ["inventory.html","Inventory"],["stock-adjustments.html","Stock Adjustments"],
    ["purchases.html","Purchases"],["customers.html","Customers"],["sales.html","Sales"],
    ["debts.html","Debts"],["expenses.html","Expenses"],["cash-management.html","Cash Management"],["discounts.html","Discounts"],
    ["payments.html","Payments"],["transaction-verification.html","Verify M-Pesa"],
    ["returns.html","Returns"],["savings.html","Savings"],["reports.html","Reports"],
    ["users.html","Staff Management"],["settings.html","Settings"],
    ["control-room.html","Control Room"],["messaging.html","Messaging"],
    ["records-vault.html","Records Backup"],["sync-center.html","Sync Status"]
  ];
  const css=document.createElement("style");
  css.id="mtSideMenuStyles";
  css.textContent=`
    :root{--mt-sidebar-width:260px}
    html,body{width:100%;max-width:100%;min-width:0;overflow-x:hidden}
    body{min-height:100vh;min-height:100dvh}
    *,*::before,*::after{box-sizing:border-box}
    img,video,canvas,svg{max-width:100%;height:auto}
    input,select,textarea,button{max-width:100%;min-width:0;touch-action:manipulation}
    main,.main,.page,.content,.wrap,.container,.layout,.work{min-width:0;max-width:100%}
    .table-wrap,.tableWrap,.tablewrap,.table-box,.table-container,[style*="overflow:auto"],[style*="overflow: auto"]{max-width:100%;overflow-x:auto!important;-webkit-overflow-scrolling:touch}
    .card,.panel,.stat,.mini,.form-box,.table-box,.modal,.modal-card,.modalCard{min-width:0;overflow-wrap:anywhere}
    .modal,.modal-card,.modalCard,.modal-content{max-width:calc(100vw - 16px);max-height:calc(100dvh - 16px);overflow:auto}
    #mtMenuToggle{position:fixed!important;left:8px!important;top:8px!important;right:auto!important;bottom:auto!important;z-index:2147483647!important;display:none!important;flex-direction:row!important;flex-wrap:nowrap!important;writing-mode:horizontal-tb!important;text-orientation:mixed!important;direction:ltr!important;align-items:center!important;justify-content:center!important;gap:6px!important;width:max-content!important;min-width:88px!important;min-height:46px!important;padding:9px 12px!important;margin:0!important;border:2px solid #c90024!important;border-radius:10px!important;background:#fff!important;color:#c90024!important;font-weight:900!important;font-size:13px!important;line-height:1.2!important;white-space:nowrap!important;word-break:normal!important;overflow:visible!important;cursor:pointer!important;touch-action:manipulation!important;-webkit-tap-highlight-color:transparent;box-shadow:3px 3px 14px rgba(0,0,0,.18)!important;transform:none!important}
    #mtMenuToggle span{display:inline!important;flex:0 0 auto!important;width:auto!important;writing-mode:horizontal-tb!important;text-orientation:mixed!important;direction:ltr!important;white-space:nowrap!important;word-break:normal!important;letter-spacing:.4px!important}
    html.mt-sidebar-collapsed #mtMenuToggle{left:8px!important;border-radius:10px!important}
    #mtExpandToggle{display:inline-flex;align-items:center;justify-content:center;min-height:38px;padding:7px 11px;margin:0 8px;border:1px solid #fff;border-radius:9px;background:#fff!important;color:#c90024!important;font-weight:800;cursor:pointer;white-space:nowrap}
    #mtMenuShade{pointer-events:none;position:fixed;inset:0;background:rgba(20,0,5,.48);z-index:12000;opacity:0;visibility:hidden;transition:opacity .2s}
    #mtMenuShade.mt-open{opacity:1;visibility:visible;pointer-events:auto}
    #mtSideMenu{pointer-events:auto;position:fixed;inset:0 auto 0 0;width:var(--mt-sidebar-width,260px);max-width:84vw;height:100vh;height:100dvh;background:#fff;z-index:12002;box-shadow:5px 0 24px rgba(30,0,8,.12);transform:translateX(-105%);transition:transform .22s ease;display:flex;flex-direction:column;padding:14px 12px max(14px,env(safe-area-inset-bottom));overflow-y:auto;overscroll-behavior:contain}
    #mtSideMenu.mt-open{transform:translateX(0)}
    #mtSideMenu .mt-menu-head{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px 5px 14px;border-bottom:1px solid #f0d5da;margin-bottom:10px}
    #mtSideMenu .mt-menu-title{font-weight:900;color:#c90024;font-size:15px}
    #mtSideMenu .mt-menu-notice{margin:10px 4px 12px;padding:11px 10px;border:1px solid #f0cbd2;border-radius:9px;background:#fff5f6;color:#7e1024;font-size:12px;line-height:1.5}
    #mtSideMenu .mt-menu-close{border:0;background:#ffe5e9;color:#780018;border-radius:8px;padding:8px 12px;font-size:20px;cursor:pointer}
    #mtSideMenu a{display:flex;align-items:center;min-height:40px;padding:10px 12px;margin:2px 0;border-radius:9px;color:#211719;text-decoration:none;font-size:13px;font-weight:700}
    #mtSideMenu a:hover,#mtSideMenu a[aria-current=page]{background:#c90024;color:#fff}
    #mtSideMenu .mt-menu-logout{margin-top:12px;border-top:1px solid #f0d5da;padding-top:14px;color:#c90024}
    html.mt-module-workspace body{padding-left:var(--mt-sidebar-width,260px)!important;transition:padding-left .2s}
    html.mt-module-workspace #mtSideMenu{transform:none;box-shadow:2px 0 14px rgba(30,0,8,.08)}
    html.mt-module-workspace .layout{display:block!important;grid-template-columns:minmax(0,1fr)!important}
    html.mt-module-workspace .layout>main{min-width:0;max-width:100%!important}
    html.mt-module-workspace.mt-sidebar-collapsed body{padding-left:0!important}
    html.mt-module-workspace.mt-sidebar-collapsed #mtSideMenu{transform:translateX(-105%)}
    html.mt-module-workspace.mt-sidebar-collapsed #mtSideMenu.mt-open{transform:translateX(0)}
    html.mt-module-workspace #mtSideMenu .mt-menu-close{display:none}
    html.mt-module-workspace.mt-sidebar-collapsed #mtSideMenu .mt-menu-close{display:block}
    html.mt-module-workspace nav#nav{display:none!important}
    html.mt-module-workspace .layout>aside:not(#mtSideMenu){display:none!important}
    html.mt-module-workspace.mt-expanded body{padding-left:0!important}
    html.mt-module-workspace.mt-expanded #mtSideMenu{transform:translateX(-105%)!important;visibility:hidden!important;pointer-events:none!important}
    html.mt-module-workspace.mt-expanded #mtExpandToggle{position:fixed!important;top:10px!important;right:12px!important;z-index:2147483646!important;box-shadow:0 3px 14px rgba(0,0,0,.2)!important}
    html.mt-module-workspace.mt-expanded #mtMenuToggle{display:none!important}
    html.mt-pos-workspace body{padding:0!important;width:100%!important;max-width:100%!important}
    html.mt-pos-workspace #mtMenuToggle,html.mt-pos-workspace #mtSideMenu,html.mt-pos-workspace #mtMenuShade,html.mt-pos-workspace #mtExpandToggle{display:none!important}
    @media(max-width:1100px){
      :root{--mt-sidebar-width:clamp(144px,38vw,240px)}
      html.mt-module-workspace body{padding-left:var(--mt-sidebar-width)!important}
      html.mt-module-workspace #mtSideMenu{width:var(--mt-sidebar-width)!important;max-width:var(--mt-sidebar-width)!important;transform:none!important}
      html.mt-module-workspace #mtSideMenu.mt-open{transform:none!important}
      html.mt-module-workspace #mtSideMenu .mt-menu-close{display:none!important}
      #mtMenuToggle{display:none!important}
    }
    @media(max-width:760px){
      header,.top,.topbar{max-width:100%;height:auto;min-height:54px;flex-wrap:wrap;gap:7px;padding:8px 10px!important}
      header>*,.top>*,.topbar>*{min-width:0;max-width:100%}
      main,.main,.page,.content,.wrap,.container{width:100%!important;max-width:100%!important;margin-left:0!important;padding:12px!important}
      .cards,.stats,.summaryStrip,.grid,.gridlinks,.form-grid,.formgrid,.permission-groups,.tiles,.launch-grid,.detailGrid{grid-template-columns:repeat(2,minmax(0,1fr))!important}
      .toolbar,.actions,.buttons{display:flex;flex-wrap:wrap;gap:7px}
      .toolbar>*,.actions>*{min-width:0;max-width:100%;flex:1 1 130px}
      .field,.field input,.field select,.field textarea{width:100%;min-width:0}
      #mtExpandToggle{font-size:12px;padding:7px 9px}
    }
    @media(max-width:480px){
      #mtExpandToggle{font-size:11px;padding:7px 8px;margin:0 4px}
      .cards,.stats,.summaryStrip,.grid,.gridlinks,.form-grid,.formgrid,.permission-groups,.tiles,.launch-grid,.detailGrid{grid-template-columns:minmax(0,1fr)!important}
      main,.main,.page,.content,.wrap,.container{padding:9px!important}
      h1{font-size:clamp(20px,6vw,28px)}
      h2{font-size:clamp(17px,5vw,22px)}
      button,.btn,input,select,textarea{min-height:40px}
      table{font-size:12px}
      th,td{padding:7px!important}
    }
    @media(orientation:landscape) and (max-height:520px){
      header,.top,.topbar{min-height:44px;padding-top:4px!important;padding-bottom:4px!important}
      #mtSideMenu{padding-top:7px;padding-bottom:7px}
      #mtSideMenu a{min-height:34px;padding:6px 10px}
    }
    @media(prefers-reduced-motion:reduce){*,*::before,*::after{scroll-behavior:auto!important;transition:none!important;animation:none!important}}
    @media print{html,body{overflow:visible!important;width:auto!important}#mtMenuToggle,#mtExpandToggle,#mtSideMenu,#mtMenuShade{display:none!important}html.mt-module-workspace body{padding:0!important}main,.main,.page,.content,.wrap{margin:0!important;padding:0!important;max-width:none!important}}
  `;
  document.head.append(css);

  // Remove any legacy/duplicate navigation controls before installing the one shared control.
  document.querySelectorAll(".mt-shared-sidebar,button.mt-menu-toggle,#mtMenuToggle,#mtSideMenu,#mtMenuShade,#mtExpandToggle").forEach(node=>node.remove());

  if(isPOS){
    document.documentElement.classList.add("mt-pos-workspace");
    document.documentElement.classList.remove("mt-module-workspace","mt-sidebar-collapsed","mt-expanded");
  }else{
    document.documentElement.classList.add("mt-module-workspace");
    const compactViewport=window.matchMedia("(max-width:1100px)");
    document.documentElement.classList.remove("mt-sidebar-collapsed","mt-expanded");

    const visibleLinks=links.filter(([href])=>mtCanOpen(href));
    const shade=document.createElement("div");shade.id="mtMenuShade";
    const drawer=document.createElement("aside");drawer.id="mtSideMenu";drawer.setAttribute("aria-label","Main navigation");
    drawer.innerHTML='<div class="mt-menu-head"><span class="mt-menu-title">MABROUK SOFTWARES</span><button class="mt-menu-close" type="button" aria-label="Close menu">×</button></div>'+
      visibleLinks.map(([href,label])=>'<a href="./'+href+'" '+(page===href?'aria-current="page"':'')+'>'+label+'</a>').join("")+
      '<a class="mt-menu-logout" href="./login.html" data-logout>⇥ Logout</a>';
    const hasModuleLinks=visibleLinks.some(([href])=>href!=="index.html");
    const menuNotice=mtMembershipCheckFailed?"Access could not be checked. Your protected modules remain hidden until the connection is restored. Refresh this page to retry.":!activeMembership?"No active company access is assigned to this login. Ask the Owner to activate your membership.":!hasModuleLinks?"No modules have been assigned to this account yet. Ask the Owner to grant access in Staff Management.":"";
    if(menuNotice){const note=document.createElement("p");note.className="mt-menu-notice";note.setAttribute("role","status");note.textContent=menuNotice;drawer.insertBefore(note,drawer.querySelector("[data-logout]"));}

    const toggle=document.createElement("button");toggle.id="mtMenuToggle";toggle.type="button";toggle.setAttribute("aria-expanded",String(!compactViewport.matches));toggle.setAttribute("aria-label",compactViewport.matches?"Open side navigation":"Close side navigation");toggle.setAttribute("aria-controls","mtSideMenu");toggle.title=toggle.getAttribute("aria-label");toggle.innerHTML='☰ <span>Menu</span>';
    const expand=document.createElement("button");expand.id="mtExpandToggle";expand.type="button";expand.textContent="⛶ Full screen";expand.setAttribute("aria-pressed","false");

    const header=document.querySelector("header,.topbar,.top");
    if(header)header.insertBefore(expand,header.firstChild);
    document.documentElement.append(toggle,shade,drawer);

    const closeDrawer=()=>{shade.classList.remove("mt-open");drawer.classList.remove("mt-open");};
    const updateToggle=()=>{
      const opened=compactViewport.matches?drawer.classList.contains("mt-open"):!document.documentElement.classList.contains("mt-sidebar-collapsed");
      const label=opened?"Close side navigation":"Open side navigation";
      toggle.setAttribute("aria-expanded",String(opened));
      toggle.setAttribute("aria-label",label);
      toggle.title=label;
    };
    toggle.addEventListener("click",event=>{
      event.preventDefault();event.stopPropagation();
      if(compactViewport.matches){
        const shouldOpen=!drawer.classList.contains("mt-open");
        drawer.classList.toggle("mt-open",shouldOpen);shade.classList.toggle("mt-open",shouldOpen);
      }else{
        document.documentElement.classList.toggle("mt-sidebar-collapsed");
      }
      updateToggle();
    });
    const close=()=>{closeDrawer();updateToggle();};
    shade.addEventListener("click",close);
    drawer.querySelector(".mt-menu-close").addEventListener("click",close);
    drawer.addEventListener("click",event=>{if(event.target.closest("a")){drawer.classList.add("mt-open");shade.classList.remove("mt-open");}});
    expand.addEventListener("click",()=>{
      const expanded=document.documentElement.classList.toggle("mt-expanded");
      expand.textContent=expanded?"⛶ Exit full screen":"⛶ Full screen";
      expand.setAttribute("aria-pressed",String(expanded));
      document.documentElement.classList.remove("mt-sidebar-collapsed");
      drawer.classList.add("mt-open");shade.classList.remove("mt-open");
      updateToggle();
    });
    compactViewport.addEventListener("change",()=>{
      document.documentElement.classList.remove("mt-sidebar-collapsed");
      drawer.classList.add("mt-open");shade.classList.remove("mt-open");
      updateToggle();
    });
    document.addEventListener("keydown",event=>{if(event.key==="Escape")close();});
  }
}

/* Friendly welcome greeting whenever a signed-in team member opens a page. */
if(session&&!isLogin){
  const hour=Number(new Intl.DateTimeFormat("en-GB",{hour:"2-digit",hourCycle:"h23",timeZone:"Africa/Nairobi"}).format(new Date()));
  const salutation=hour<12?"Good morning":hour<17?"Good afternoon":"Good evening";
  (async()=>{
  let profileName="";
  try{
    const {data:staffProfile,error:profileError}=await supabase.from("profiles").select("full_name").eq("id",session.user.id).maybeSingle();
    if(profileError)throw profileError;
    profileName=String(staffProfile?.full_name||"").trim();
  }catch(profileError){
    console.warn("Personal greeting could not load the staff profile name:",profileError.message);
  }
  const metadataName=session.user.user_metadata?.full_name||session.user.user_metadata?.name||"";
  const emailName=(session.user.email||"").split("@")[0].replace(/[._-]+/g," ").trim();
  const displayName=(profileName||metadataName||emailName||"there").replace(/\\b\\w/g,ch=>ch.toUpperCase());
  const greeting=document.createElement("div");
  greeting.id="mtWelcomeGreeting";
  greeting.setAttribute("role","status");
  greeting.setAttribute("aria-live","polite");
  const safeName=String(displayName).replace(/[&<>"']/g,ch=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[ch]));
  greeting.innerHTML='<span class="mt-welcome-mark" aria-hidden="true">✦</span><span class="mt-welcome-copy"><strong>'+salutation+', '+safeName+'!</strong><small>Welcome to MABROUK TRADER’S. Wishing you a smooth and successful day.</small></span><button type="button" aria-label="Dismiss welcome message">×</button>';
  const greetingStyle=document.createElement("style");
  greetingStyle.textContent="#mtWelcomeGreeting{position:fixed;pointer-events:none;z-index:11980;top:12px;left:12px;right:12px;max-width:620px;margin:auto;display:flex;align-items:center;gap:12px;padding:13px 15px;background:#fff;color:#28191d;border:1px solid #f0c5ce;border-left:5px solid #c90024;border-radius:13px;box-shadow:0 9px 32px rgba(65,0,15,.16);font:14px Arial,sans-serif;animation:mtWelcomeIn .28s ease-out}#mtWelcomeGreeting .mt-welcome-mark{display:grid;place-items:center;flex:0 0 34px;height:34px;border-radius:10px;background:#fff0f2;color:#c90024;font-size:21px}#mtWelcomeGreeting .mt-welcome-copy{flex:1;line-height:1.4}#mtWelcomeGreeting strong{display:block;color:#c90024;font-size:15px}#mtWelcomeGreeting small{display:block;color:#716469;margin-top:3px;font-size:12px}#mtWelcomeGreeting button{pointer-events:auto;border:0;background:#fff0f2;color:#9e0020;border-radius:8px;padding:4px 10px;font-size:21px;cursor:pointer}@keyframes mtWelcomeIn{from{opacity:0;transform:translateY(-8px)}to{opacity:1;transform:translateY(0)}}@media(max-width:480px){#mtWelcomeGreeting{top:7px;left:7px;right:7px;padding:10px 11px}#mtWelcomeGreeting small{font-size:11px}}@media(prefers-reduced-motion:reduce){#mtWelcomeGreeting{animation:none}}";
  document.head.append(greetingStyle);
  const mountGreeting=()=>{if(!document.body.contains(greeting))document.body.append(greeting);};
  if(document.body)mountGreeting();else document.addEventListener("DOMContentLoaded",mountGreeting,{once:true});
  greeting.querySelector("button").addEventListener("click",()=>greeting.remove());
  window.setTimeout(()=>greeting.remove(),6500);
  })();
}

/* Automatic company-country holiday notice on every authenticated page. */
if(session&&!isLogin&&activeMembership){
  (async()=>{
    try{
      const cacheKey="mt_holiday_notice_"+activeMembership.company_id;
      const cached=JSON.parse(localStorage.getItem(cacheKey)||"null");
      const fresh=cached&&cached.savedAt>Date.now()-6*60*60*1000&&cached.day===new Date().toISOString().slice(0,10);
      let holidayData=fresh?cached:null;
      if(!holidayData){
        const {data:company,error}=await supabase.from("companies").select("name,country,timezone").eq("id",activeMembership.company_id).maybeSingle();
        if(error)throw error;
        if(!company?.country)return;
        const countries=await fetch("https://date.nager.at/api/v3/AvailableCountries").then(r=>{if(!r.ok)throw Error("Calendar unavailable");return r.json()});
        const countryName=String(company.country).trim();
        const country=countries.find(x=>x.countryCode.toLowerCase()===countryName.toLowerCase())||countries.find(x=>x.name.toLowerCase()===countryName.toLowerCase());
        if(!country)return;
        const year=new Date().getFullYear();
        const dates=await fetch("https://date.nager.at/api/v3/PublicHolidays/"+year+"/"+country.countryCode).then(r=>{if(!r.ok)throw Error("Holiday dates unavailable");return r.json()});
        holidayData={savedAt:Date.now(),day:new Date().toISOString().slice(0,10),country:country.name,timezone:company.timezone||"UTC",dates};
        localStorage.setItem(cacheKey,JSON.stringify(holidayData));
      }
      const now=new Date();
      const today=new Intl.DateTimeFormat("en-CA",{timeZone:holidayData.timezone}).format(now);
      const upcoming=(holidayData.dates||[]).filter(h=>h.date>=today).sort((a,b)=>a.date.localeCompare(b.date));
      if(!upcoming.length)return;
      const next=upcoming[0],isToday=next.date===today;
      const dateText=new Intl.DateTimeFormat(undefined,{timeZone:holidayData.timezone,weekday:"long",day:"numeric",month:"long"}).format(new Date(next.date+"T12:00:00Z"));
      const notice=document.createElement("aside");
      notice.id="mtHolidayNotice";
      notice.setAttribute("role","status");
      notice.innerHTML='<span class="mth-icon">★</span><span class="mth-copy"><strong>'+(isToday?"Today is a public holiday: ":"Upcoming public holiday: ")+'</strong>'+String(next.localName||next.name).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]))+' · '+dateText+' <small>'+holidayData.country+'</small></span><button type="button" aria-label="Dismiss holiday notice">×</button>';
      const style=document.createElement("style");style.textContent="#mtHolidayNotice{position:fixed;z-index:11990;left:12px;right:12px;bottom:12px;max-width:720px;margin:auto;display:flex;align-items:center;gap:11px;padding:12px 14px;background:#c90024;color:#fff;border-radius:12px;box-shadow:0 8px 30px #30001240;font:14px Arial,sans-serif}#mtHolidayNotice .mth-icon{font-size:21px}#mtHolidayNotice .mth-copy{flex:1;line-height:1.45}#mtHolidayNotice small{display:block;opacity:.85}#mtHolidayNotice button{border:0;background:#fff2;color:#fff;border-radius:7px;font-size:22px;padding:2px 9px;cursor:pointer}@media(max-width:480px){#mtHolidayNotice{left:7px;right:7px;bottom:7px;font-size:12px;padding:10px}}";
      document.head.append(style);document.body.append(notice);
      notice.querySelector("button").addEventListener("click",()=>notice.remove());
    }catch(error){console.warn("Holiday notice could not load:",error);}
  })();
}

/* Manager alarm: alert active managers when a duplicate M-Pesa code is reported. */
if(session&&!isLogin&&activeMembership&&["owner","manager","admin"].includes(activeMembership.role)){
  let duplicateAlertCursor=new Date().toISOString();
  let duplicateAlertBusy=false;
  const shownDuplicateAlertIds=new Set();
  const escapeAlert=value=>String(value??"").replace(/[&<>"']/g,ch=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[ch]));
  let duplicateAlarmAudio=null;
  const unlockDuplicateAlarmAudio=()=>{
    try{const AudioContextClass=window.AudioContext||window.webkitAudioContext;if(AudioContextClass){duplicateAlarmAudio=duplicateAlarmAudio||new AudioContextClass();duplicateAlarmAudio.resume().catch(()=>{});}}catch(_){}
    document.removeEventListener("pointerdown",unlockDuplicateAlarmAudio);
    document.removeEventListener("keydown",unlockDuplicateAlarmAudio);
  };
  document.addEventListener("pointerdown",unlockDuplicateAlarmAudio,{once:true});
  document.addEventListener("keydown",unlockDuplicateAlarmAudio,{once:true});
  const alarmSound=()=>{
    try{
      const AudioContextClass=window.AudioContext||window.webkitAudioContext;
      if(AudioContextClass){duplicateAlarmAudio=duplicateAlarmAudio||new AudioContextClass();duplicateAlarmAudio.resume().then(()=>{const osc=duplicateAlarmAudio.createOscillator(),gain=duplicateAlarmAudio.createGain();osc.type="sine";osc.frequency.value=880;gain.gain.value=.12;osc.connect(gain);gain.connect(duplicateAlarmAudio.destination);osc.start();setTimeout(()=>{try{osc.stop();}catch(_){}},420);}).catch(()=>{});}
    }catch(_){}
    try{navigator.vibrate?.([180,90,180]);}catch(_){}
  };
  const showManagerDuplicateAlarm=(alert,ring=true)=>{
    if(shownDuplicateAlertIds.has(alert.id))return;
    shownDuplicateAlertIds.add(alert.id);
    let panel=document.getElementById("mtDuplicateMpesaAlarm");
    if(!panel){
      panel=document.createElement("aside");panel.id="mtDuplicateMpesaAlarm";panel.setAttribute("role","alert");panel.setAttribute("aria-live","assertive");
      const style=document.createElement("style");
      style.textContent="#mtDuplicateMpesaAlarm{position:fixed;z-index:13000;right:14px;bottom:14px;width:min(390px,calc(100vw - 28px));background:#fff;border:2px solid #c90024;border-left:8px solid #c90024;border-radius:12px;box-shadow:0 10px 34px #30001240;padding:14px;color:#241619;font:14px Arial,sans-serif}#mtDuplicateMpesaAlarm strong{display:block;color:#b00020;font-size:15px;margin-bottom:6px}#mtDuplicateMpesaAlarm p{margin:5px 0;line-height:1.4}#mtDuplicateMpesaAlarm button{margin:8px 6px 0 0;border:0;border-radius:7px;background:#c90024;color:white;padding:8px 12px;font-weight:800;cursor:pointer}";
      document.head.append(style);document.body.append(panel);
    }
    panel.innerHTML="<strong>⚠ DUPLICATE M-PESA CODE ALERT</strong><p>Code <b>"+escapeAlert(alert.transaction_code)+"</b> was attempted again.</p><p>Another payment already uses this code. The new sale/payment was blocked.</p><p><small>"+new Date(alert.created_at).toLocaleString()+" · "+escapeAlert(alert.source||"POS")+"</small></p><button type='button' data-ack> Acknowledge </button><button type='button' data-dismiss>Dismiss</button>";
    panel.querySelector("[data-dismiss]").onclick=()=>panel.remove();
    panel.querySelector("[data-ack]").onclick=async()=>{
      const button=panel.querySelector("[data-ack]");button.disabled=true;
      const {error}=await supabase.from("mpesa_duplicate_alerts").update({acknowledged_at:new Date().toISOString(),acknowledged_by:session.user.id}).eq("id",alert.id);
      if(error){button.disabled=false;button.textContent="Could not acknowledge";console.warn("Could not acknowledge M-Pesa alert:",error.message);return;}
      panel.remove();
    };
    if(ring)alarmSound();
  };
  const checkManagerDuplicateAlerts=async()=>{
    if(duplicateAlertBusy||!document.body)return;
    duplicateAlertBusy=true;
    const cursor=duplicateAlertCursor;duplicateAlertCursor=new Date().toISOString();
    try{
      const {data,error}=await supabase.from("mpesa_duplicate_alerts")
        .select("id,transaction_code,source,created_at,acknowledged_at")
        .eq("company_id",activeMembership.company_id).is("acknowledged_at",null)
        .gt("created_at",cursor).order("created_at",{ascending:true}).limit(10);
      if(error)throw error;
      (data||[]).forEach(alert=>showManagerDuplicateAlarm(alert,true));
    }catch(error){console.warn("Manager M-Pesa alerts unavailable:",error.message);}
    finally{duplicateAlertBusy=false;}
  };
  const loadUnacknowledgedDuplicateAlerts=async()=>{
    try{
      const {data,error}=await supabase.from("mpesa_duplicate_alerts")
        .select("id,transaction_code,source,created_at,acknowledged_at")
        .eq("company_id",activeMembership.company_id).is("acknowledged_at",null)
        .order("created_at",{ascending:false}).limit(5);
      if(error)throw error;
      if(data?.length)showManagerDuplicateAlarm(data[0],false);
    }catch(error){console.warn("Unacknowledged M-Pesa alerts unavailable:",error.message);}
  };
  loadUnacknowledgedDuplicateAlerts();
  setTimeout(checkManagerDuplicateAlerts,3000);
  setInterval(checkManagerDuplicateAlerts,10000);
}

/* Keep infrastructure details out of ordinary staff screens.
   Owner diagnostics remain available; data loading and permission checks still run normally. */
if(session&&!isLogin&&activeMembership?.role!=="owner"){
  const cleanStatusText=()=>{
    const candidates=document.querySelectorAll('[role="status"],[aria-live],.status,.status-text,.connection-status,.supabase-status,.loading-status,[id*="status" i],[class*="status" i],[id*="connect" i],[class*="connect" i],[id*="load" i],[class*="load" i]');
    candidates.forEach(el=>{
      if(el.children.length) return;
      const value=(el.textContent||"").trim();
      if(!value)return;
      if(/supabase|communicat(?:e|ing|ion)|checking\s+(?:network|connection)|connect(?:ing|ed)?\s+(?:to\s+)?(?:database|server|supabase)|database\s+connection|loading\.{0,3}/i.test(value)){
        el.textContent="Please wait…";
        el.setAttribute("aria-label","Please wait");
      }
    });
  };
  cleanStatusText();
  const statusObserver=new MutationObserver(cleanStatusText);
  statusObserver.observe(document.documentElement,{childList:true,subtree:true,characterData:true});
}
document.addEventListener("click",async event=>{
  const link=event.target.closest("[data-logout]");
  if(!link)return;
  event.preventDefault();
  if(link.dataset.loggingOut==="true")return;
  link.dataset.loggingOut="true";
  const originalText=link.textContent;
  link.textContent="Signing out…";
  try{
    try{await stopStaffPresence();}catch(presenceError){console.warn("Presence close failed during logout:",presenceError);}
    const {error}=await supabase.auth.signOut({scope:"local"});
    if(error)throw error;
    const {data,error:sessionError}=await supabase.auth.getSession();
    if(sessionError)throw sessionError;
    if(data?.session)throw new Error("Your session is still active. Please try signing out again.");
    location.replace("./login.html?loggedout=1");
  }catch(error){
    console.error("Secure logout failed:",error);
    link.dataset.loggingOut="false";
    link.textContent=originalText;
    alert("Logout could not be confirmed. Your account is still protected. Check your internet connection and try again. "+(error?.message||""));
  }
});