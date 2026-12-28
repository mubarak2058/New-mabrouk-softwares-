import fs from "node:fs";
import assert from "node:assert/strict";

const read = (file) => fs.readFileSync(new URL("../" + file, import.meta.url), "utf8");
const migration = read("supabase/migrations/20261228023958_cash_till_sessions_and_mpesa_scope_fix.sql");
const hardening = read("supabase/migrations/20261228024225_harden_cash_session_owner_checks.sql");
const indexes = read("supabase/migrations/20261228024436_cash_till_owner_fk_indexes.sql");
const auth = read("auth.js");
const workspace = read("workspace.js");
const staff = read("users.html");
const page = read("cash-management.html");
const vault = read("records-vault.html");
const sync = read("sync-center.html");

assert.match(migration, /CREATE TABLE IF NOT EXISTS public\.cash_sessions/i);
assert.match(migration, /CREATE TABLE IF NOT EXISTS public\.cash_movements/i);
assert.match(migration, /ALTER TABLE public\.cash_sessions ENABLE ROW LEVEL SECURITY/i);
assert.match(migration, /ALTER TABLE public\.cash_movements ENABLE ROW LEVEL SECURITY/i);
assert.match(migration, /REVOKE ALL ON TABLE public\.cash_sessions FROM PUBLIC,anon,authenticated/i);
assert.match(migration, /GRANT SELECT ON TABLE public\.cash_sessions TO authenticated/i);
assert.match(migration, /public\.has_company_permission\(company_id,'cash\.read'\)/i);
assert.match(migration, /p\.company_id=p_company_id[\s\S]*?p\.method='mpesa'/i);
assert.match(migration, /CREATE OR REPLACE FUNCTION public\.open_cash_session/i);
assert.match(migration, /CREATE OR REPLACE FUNCTION public\.record_cash_movement/i);
assert.match(migration, /CREATE OR REPLACE FUNCTION public\.get_cash_session_summary/i);
assert.match(migration, /CREATE OR REPLACE FUNCTION public\.close_cash_session/i);
assert.match(migration, /pg_advisory_xact_lock/i);
assert.match(migration, /SET search_path=''/i);
assert.doesNotMatch(migration, /DROP TABLE|TRUNCATE TABLE|DELETE FROM public\.(sales|sale_items|payments|products|customers)/i);

assert.match(auth, /"cash-management\.html":"cash\.read"/);
assert.match(auth, /\["cash-management\.html","Cash Management"\]/);
assert.match(workspace, /\["cash-management\.html","Cash Management","cash\.read"\]/);
assert.match(staff, /\["cash\.read","View cash management"\]/);
assert.match(staff, /\["cash\.read","Cash Management"\]/);
assert.match(hardening, /opened_by IS DISTINCT FROM/i);
assert.match(indexes, /cash_sessions_opened_by_fk_idx/i);
assert.match(indexes, /cash_sessions_closed_by_fk_idx/i);
assert.match(indexes, /cash_movements_created_by_fk_idx/i);
assert.match(page, /open_cash_session/);
assert.match(page, /record_cash_movement/);
assert.match(page, /close_cash_session/);
assert.match(page, /get_cash_session_summary/);
assert.match(vault, /"cash_sessions","cash_movements"/);
assert.match(sync, /table:"cash_sessions"/);
assert.match(sync, /table:"cash_movements"/);

console.log("Cash management and company-scope checks passed.");
