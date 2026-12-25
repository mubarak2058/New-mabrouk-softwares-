import { supabase } from "./supabase.js";
const page=(location.pathname.split("/").pop()||"index.html").toLowerCase();
const isLogin=page==="login.html";
let idleTimer,lastActivity=Date.now();
const IDLE_MS=30*60*1000;
function redirectLogin(){ if(!isLogin) location.replace("./login.html"); }
let session=null;
try {
  const result=await supabase.auth.getSession();
  session=result.data?.session||null;
  if(result.error) console.warn("Session check:",result.error.message);
} catch(error) {
  console.error("Could not check Supabase session:",error);
}
document.documentElement.classList.add("mt-auth-ready");
if(!session&&!isLogin) redirectLogin();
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
document.addEventListener("click",async event=>{
  const link=event.target.closest("[data-logout]");
  if(!link)return;
  event.preventDefault();
  await supabase.auth.signOut();
  location.replace("./login.html");
});