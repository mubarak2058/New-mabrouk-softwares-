# MABROUK TRADER'S POS Pro — Supabase Edition

A separate rebuild of the MABROUK TRADER'S POS application using Supabase for authentication and PostgreSQL data storage.

## Connected backend
- Supabase project: `MABROUK-TRADERS`
- Project ref: `tjbmhdyntlhynrymduta`
- Region: `ap-south-1` (Mumbai)
- Client: `supabase.js` using the project's publishable key only.
- Authentication: Supabase Auth (email/password).
- Database: PostgreSQL with Row Level Security enabled on every application table.

## Database foundation created
- Profiles, companies and company memberships
- Products and stock movements
- Customers and suppliers
- Purchases and purchase items
- Sales and sale items
- Payments, savings, expenses, discounts and refunds
- Company settings and audit logs
- Company-scoped access policies and role-based module permissions

Company creation is performed through the authenticated `create_company` database function. New accounts must confirm their email if email confirmation is enabled in Supabase Auth.

## Important project separation
This repository uses the Supabase project above. It does not use or connect to the original Goldbizna Firebase project. Existing Goldbizna users and business records have not been copied or changed.

## Migration status
The Supabase client, sign-in/sign-up screen, session guard and initial dashboard have been switched to Supabase. The remaining copied feature pages and legacy Firebase Functions still need to be migrated and tested before the full POS can be used. Do not use this copy for live sales until POS, stock, purchases, refunds, permissions and reporting workflows have passed tests.

## Security notes
- Never put a Supabase service-role key in browser code or GitHub.
- The browser uses only the publishable key; database access is constrained by RLS.
- Staff account creation/invitations must be implemented through a trusted Edge Function, not by exposing admin credentials in the browser.
- Security Advisor currently reports intentional warnings for authenticated-only SECURITY DEFINER functions used by RLS and company creation. Review these during the production hardening pass.
