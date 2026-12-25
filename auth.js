import { supabase } from "./supabase.js";
const page=(location.pathname.split("/").pop()||"index.html").toLowerCase();
const isLogin=page==="login.html";let idleTimer,lastActivity=Date.now();const IDLE_MS=30*60*1000;
function redirectLogin(){if(!isLogin)location.replace("./login.html")}
const {data:{session}}=await supabase.auth.getSession();
if(!session&&!isLogin)redirectLogin();
if(session&&isLogin)location.replace("./index.html");
if(session&&!isLogin){const touch=()=>{lastActivity=Date.now();clearTimeout(idleTimer);idleTimer=setTimeout(async()=>{if(Date.now()-lastActivity>=IDLE_MS){await supabase.auth.signOut();location.replace("./login.html?reason=idle")}},IDLE_MS+100)};["pointerdown","keydown","touchstart","scroll"].forEach(t=>document.addEventListener(t,touch,{passive:true}));touch()}
document.documentElement.classList.add("mt-auth-ready");
supabase.auth.onAuthStateChange((_event,next)=>{if(!next&&!isLogin)redirectLogin()});
document.addEventListener("click",async e=>{const a=e.target.closest("[data-logout]");if(!a)return;e.preventDefault();await supabase.auth.signOut();location.replace("./login.html")});
