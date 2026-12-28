# MABROUK TRADER'S POS Pro

## System layout

- Static application pages are served by the Cloudflare Worker configured in `wrangler.jsonc`.
- GitHub Actions runs website quality checks and deploys the Worker on pushes to `main`.
- `.assetsignore` keeps source-only folders, Supabase functions, migrations, documentation, scripts, and server files out of the public static asset bundle.
- `auth.js` handles Supabase session checks, company membership permissions, and the shared navigation drawer.
- `workspace.js` provides the active company workspace; `staff-presence.js` records online staff sessions.
- `supabase.js` contains only the browser-safe Supabase URL and publishable key. Never put a Supabase secret/service-role key or Daraja/Sozuri credential in browser code.

## Live backend inventory

- Supabase project: `MABROUK-TRADERS` (`tjbmhdyntlhynrymduta`), region `ap-south-1`.
- Database: 25 public tables; Row Level Security is enabled on all 25.
- Database migration history: all 50 applied migrations are tracked under `supabase/migrations/` using their original versions and names.
- Deployed Edge Functions: `create-staff-account`, `delete-staff-account`, `send-customer-messages`, `daraja-stk-push`, and `daraja-callback`. Their source files are stored under `supabase/functions/<function-name>/index.ts`.
- Company data remains company-scoped through membership permissions and database policies. Do not disable RLS or run destructive database resets against this project.

## Application areas

Home dashboard and company selection; POS and receipts; inventory, purchases and suppliers; customers and credit; sales history and refunds; payments and M-Pesa verification; savings; expenses, cash till sessions and discounts; reports; staff management; company settings; company Control Room; platform Control Room; customer messaging; records export; and synchronization diagnostics.

## Cash till controls\n\n- Cashiers can open one company-scoped till session at a time, record cash top-ups, cash drops and cash refunds, and close with a physical cash count.\n- Expected cash is calculated from the opening float, completed cash sales received by that cashier, completed cash supplier payments, cash expenses entered in Expenses, and manual till movements. Pending M-Pesa is excluded.\n- Cash refunds must be recorded as a cash-out movement because the refund ledger does not specify the refund payment channel. Do not enter the same cash expense both in Expenses and as a manual till movement.\n- Cash-payment and cash-expense writes are serialized against closing so transactions committed before the close are included in the reconciliation. Till sessions are cashier-scoped; separate branch tills are not yet implemented.\n\n## Transaction controls

Checkout, purchasing, stock adjustments, payment collection, M-Pesa verification, savings transactions and refunds use guarded PostgreSQL functions. They validate the signed-in user's company permissions and update related records transactionally. Pending M-Pesa payments remain separate from collected amounts until verified.

Cashier access is restricted to Home and POS at the page gate; database Row Level Security and guarded functions remain the actual data-access boundary. Do not rely on hidden navigation links as a security control.

## Integrations and their prerequisites

- **M-Pesa manual verification:** available in the application. A staff member must compare the exact transaction code against the actual Safaricom confirmation or statement.
- **Daraja STK Push and callback:** the two Supabase Edge Functions are deployed. They require the Daraja environment secrets in Supabase, including the callback token. The deployed functions default to sandbox unless `DARAJA_ENV=production` is deliberately configured. Credentials and real payment end-to-end delivery have not been verified by the repository audit.
- **Customer SMS:** `send-customer-messages` queues receipt messages and can send through Sozuri when its server-side secrets and approved sender are configured. Provider acceptance is not proof of handset delivery. Do not put Sozuri credentials in GitHub or browser JavaScript.
- **Email:** account invitations and password resets use Supabase Auth email configuration. The customer compose flow may open the device's email application; this is separate from automated SMS.
- **Offline operation:** an offline transaction queue and conflict-resolution workflow are not implemented. Do not process sales while offline.
- **Branches:** separate branch-level stock and branch-level company reporting are not implemented. Cash till sessions are cashier-specific within a company.
- **Backups:** Records Vault export is manual. Configure and test Supabase backups and restoration separately before relying on this system for disaster recovery.

The Node `server.js` file is a sandbox-only M-Pesa scaffold; it is not the live Daraja runtime. The deployed Daraja integration lives in the Supabase Edge Functions.

## Deployment and verification

- Pushes to `main` trigger the Cloudflare Worker deployment and the website quality-check workflow.
- Run `npm test` locally to execute the POS/shared-module syntax checks, Control Room and permission safety checks, and HTML local-reference integrity checks.
- Supabase Edge Function deployment is managed separately from the Cloudflare static-site workflow. Keep each function's source in its matching `supabase/functions/<name>/` folder.
- Keep the 50 migration files in sync with the Supabase migration history. Do not rename applied migrations or create new files using timestamps that do not match the database migration ledger.

## Security review notes

The latest database inspection found all 23 public tables protected by RLS and all 24 public SECURITY DEFINER functions using a fixed search path. Supabase's advisor still reports warnings for authenticated execution of guarded SECURITY DEFINER RPCs, and leaked-password protection is disabled in Auth. Review these warnings before broad production use; do not remove RPC grants without checking the application flows that depend on them.

## Before live trading

Run authenticated end-to-end acceptance tests with an owner and at least one restricted staff account. Test staff invitations and removal, two-device stock updates, concurrent checkout of the last unit, cash change, receipts, discounts, supplier balances, refunds, M-Pesa verification, Daraja sandbox callbacks, and a test SMS. Also test the receipt printer and a backup restore. Do not use the system as the only live till until those tests pass.
