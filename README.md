# MABROUK TRADER'S POS Pro — Supabase Edition

This repository is the **new, separate Supabase edition** of MABROUK TRADER'S. It does not modify or connect to the original Goldbizna Firebase site.

## Backend
- Supabase project: MABROUK-TRADERS
- Project reference: `tjbmhdyntlhynrymduta`
- Region: `ap-south-1`
- Browser client in `supabase.js`: publishable key only
- Authentication: Supabase Auth (email/password, password reset and invitation links)
- Platform owner: the first account registered in this fresh project is assigned as platform owner by a database trigger; only this owner can create company workspaces and manage their status; no old Firebase UID is reused
- Database: PostgreSQL with Row Level Security on all 20 core tables

## Current screens
- Home dashboard and company selection
- POS with customer lookup, discounts, split tender, cash change, receipts and camera barcode scanner
- Inventory with product creation, search, archive, stock adjustments and movement history
- Suppliers, purchases, average-cost recalculation and supplier-balance settlement
- Customer directory, customer credit balances and later debt collection
- Sales history, invoice details, receipt printing and full-sale refunds
- Payment ledger and manual M-Pesa code verification for sales and supplier purchases
- Customer savings accounts and deposits/withdrawals
- Business expenses and discount-rule management
- Sales/profit/expense reports and CSV export
- Staff invitations, company roles and staff suspension
- Company profile, receipt header/footer, audit log and company-scoped Control Room
- Platform Control Room for the company registry, aggregate company/member/product/sales counts, and company activation/suspension
- Customer SMS/email compose screen (opens the device's SMS/email app)
- Manual company records JSON export and connection/sync diagnostics

## Transaction safety
Checkout, purchase receiving, stock adjustment, payment collection, M-Pesa verification, savings transactions and full refunds use guarded PostgreSQL functions. The functions check the signed-in user and company permissions, write related data and audit events in a database transaction, and prevent stock going negative.

Pending M-Pesa amounts are not counted as collected money. They reserve the corresponding outstanding balance until a staff member verifies the exact transaction code against the actual Safaricom confirmation or statement. Split tender supports completed payment types alongside an M-Pesa portion awaiting verification.

The POS includes manual sale discounts; the database checks the caller has discount permission. Credit sales require a selected customer. Pending M-Pesa amounts are separated from collectible debt balances to prevent duplicate collection.

## Integrations not yet configured
- Automated Safaricom Daraja STK Push and callback verification are not connected. Current M-Pesa handling is manual code verification. The included Node backend scaffold is sandbox-only and blocks production mode until durable callback validation is implemented. The included Node backend scaffold is sandbox-only and blocks production mode until durable callback validation is implemented.
- SMS/email are composed in the phone/email app. No automatic bulk messaging or delivery tracking provider is connected.
- Offline transaction queue and conflict-resolution sync are not implemented. Do not process sales while the device is offline.
- Branch-specific stock/till segregation is not implemented yet; workspaces and permissions are company-scoped.
- The records export is manual, not a scheduled backup or a tested restore system. Supabase Realtime publication is enabled for products, stock movements, sales, payments, purchases, customers, savings, expenses and discounts; POS and Inventory refresh from company-filtered product change events.

## Staff invitations and secrets
The `create-staff-account` Supabase Edge Function sends invitation emails server-side. Never put a Supabase secret/service-role key in GitHub or browser JavaScript. In Supabase Auth settings, configure the Site URL and allowed redirect URLs to include the final Cloudflare Pages domain so confirmation, invitation and password-reset links return to this website.

## Deployment
The GitHub repository remains private. Cloudflare Pages is the planned hosting route because GitHub Pages on the current account plan does not support this private-repository deployment path. Cloudflare connection and deployment are intentionally deferred until the Supabase application setup is complete. Do not make the repository public.

## Data separation
This is a fresh Supabase database. Existing Goldbizna Firebase users, products, sales, receipts and other history have **not** been copied here. The original Goldbizna project remains separate and untouched.

## Before live trading
The database currently has zero Auth users and zero company/business records. All 20 public tables have RLS enabled, anonymous table access is revoked, and the latest security scan has no critical findings. Signed-in end-to-end acceptance tests, two-device concurrency, printer testing, actual staff invitation and actual sale/purchase/refund runs remain necessary. Do not use this as the only live till until those tests pass.

The Supabase linter reports 17 warnings for authenticated access to protected `SECURITY DEFINER` RPC endpoints. Their search paths are fixed, each business function enforces authentication and company permissions, and execution is revoked from public/anonymous roles. The performance advisor currently reports no warnings after foreign-key indexing. Review the RPC warnings again during production security review.
