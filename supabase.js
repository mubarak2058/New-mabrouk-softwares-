// MABROUK TRADER'S — Supabase client. Publishable key only; never place secret/service-role keys here.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.121.0";
export const SUPABASE_URL = "https://tjbmhdyntlhynrymduta.supabase.co";
export const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_bv8clnyqVZ6Zj-qNRr2hlQ_znWwLcSE";
export const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
});