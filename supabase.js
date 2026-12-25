// MABROUK TRADER'S — Supabase client (public publishable key only).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
export const SUPABASE_URL = "https://tjbmhdyntlhynrymduta.supabase.co";
export const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_bv8clnyqVZ6Zj-qNRr2hlQ_znWwLcSE";
export const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
});
