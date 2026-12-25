# MABROUK TRADER'S POS Pro — Supabase Edition

This repository is the **new, separate Supabase edition** of MABROUK TRADER'S. It does not modify or connect to the original Goldbizna Firebase site.

## Backend
- Supabase project: MABROUK-TRADERS
- Project reference: `tjbmhdyntlhynrymduta`
- Region: `ap-south-1`
- Frontend client: `supabase.js` using the publishable key only
- Authentication: Supabase Auth (email and password)
- Database: PostgreSQL with company-level Row Level Security

## Supabase-powered screens
- Home dashboard and company workspace selection
- POS, product inventory and stock adjustments
- Suppliers and purchases with weighted-average cost updates
- Customer directory
- Sales history, receipt printing and full-sale refunds
- Customer debt collection and payment ledger
- Pending M-Pesa verification by transaction code
- Customer savings accounts and transaction ledger
- Reports and CSV export
- Staff invitations, roles and account suspension
- Company profile, receipt settings and Control Room

## Database workflows
Stock-affecting sales, purchases, stock adjustments, savings transactions and full refunds are performed through guarded database functions. Each function checks the signed-in user and company permission, writes related records and audit entries in one database transaction.

M-Pesa payments are initially marked **pending**. A staff member must verify the exact transaction code against the M-Pesa confirmation or statement before the sale balance is updated. Automated Safaricom Daraja STK Push and callback verification are not yet configured.

## Staff invitations
The `create-staff-account` Supabase Edge Function performs administrator-only invitations server-side. Never copy a Supabase secret/service-role key into this repository or any browser file. Configure the app's Site URL and allowed redirect URL in Supabase Auth settings so invitation and password-reset emails return to this site.

## Project separation and records
This is a fresh Supabase database. Existing Goldbizna Firebase users, inventory, sales, receipts and other records have **not** been copied here. The original Goldbizna project remains separate and untouched.

## Before live trading
The pages and database workflows have been committed, but a real sign-in/company test, real two-device concurrency test, print test and end-to-end checkout/refund/purchase test are still required. The project currently has no business records. Do not use it as the only live till until those acceptance tests pass.

The Supabase Database Linter reports warnings because authenticated users can execute restricted `SECURITY DEFINER` RPC functions. These are intentional transaction endpoints: each checks `auth.uid()` and company permissions, uses a fixed search path, and is granted to authenticated users only. Review the project Security Advisor before production use.
