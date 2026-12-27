# Deployment and live-acceptance checklist

The application is deployed through the GitHub Actions Cloudflare Worker workflow. Supabase schema and Edge Functions are managed separately from the website deployment.

## Access and company checks

1. Sign in with the intended owner account and confirm the correct company is selected.
2. Open Settings and verify the company name, phone, currency, timezone, and receipt header/footer.
3. Confirm the owner can open permitted modules.
4. Sign in with a cashier account and confirm it can access only Home and POS, including when a restricted URL is entered directly.
5. Invite a separate staff account, confirm its email invitation, set its initial password through the owner-managed staff flow, and test its assigned permissions.
6. Confirm online staff presence appears for signed-in users and that a removed/suspended member loses access.

## Transaction acceptance tests

1. Create a clearly marked test supplier and receive a small purchase. Confirm stock and average cost update correctly.
2. Create a test product and customer. Confirm search by product name, SKU and barcode works.
3. Make a cash sale. Confirm invoice, stock reduction, paid amount, change, salesperson and printed receipt are correct.
4. Test a permitted discount and split tender. Confirm payment lines add up exactly to the final invoice total.
5. Test a credit sale with a selected customer and credit limit. Confirm the remaining balance is correct.
6. Test a supplier payment, savings deposit/withdrawal, and a full refund using clearly marked test records.
7. For manual M-Pesa verification, leave a payment pending until the exact code is checked against the actual Safaricom confirmation or statement.
8. Test Daraja STK Push in sandbox with configured secrets. Confirm the callback updates only the matching pending payment and that a duplicate callback cannot post it twice.
9. Test customer SMS using a test customer and confirm the outbox status and provider response. Remember that provider acceptance is not handset delivery.
10. Open POS and Inventory on two devices in the same company. Confirm a stock change refreshes the other device and simultaneous checkout cannot make stock negative.

## Current limitations and safeguards

- Do not process sales while a device is offline; offline transaction sync and conflict resolution are not implemented.
- Company-level isolation is implemented; branch-level stock and tills are not.
- Records Vault export is manual. Configure and test Supabase backup/restore before relying on it for disaster recovery.
- The database migration source files should remain a one-to-one match with the 42 applied versions currently recorded in Supabase. Do not rename or replay applied production migrations.
- Keep Supabase secret/service-role keys, Daraja credentials, callback tokens and Sozuri API keys in server-side Supabase secrets only.
- Supabase Auth leaked-password protection is currently disabled and should be reviewed before wider production use.

Do not make this the only live till until owner/staff permissions, payment flows, receipts, two-device use, messaging, and recovery tests have passed with authenticated accounts.
