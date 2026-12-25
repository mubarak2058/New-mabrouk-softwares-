# First-run and acceptance checklist

Use this checklist before relying on the new Supabase site for real transactions.

## One-time publishing and sign-in setup
1. Open the repository's **Settings → Pages**.
2. Under **Build and deployment**, set **Source** to **GitHub Actions**.
3. In the Supabase dashboard for project `tjbmhdyntlhynrymduta`, open **Authentication → URL Configuration**.
4. After GitHub Pages deploys, set the Site URL to the deployed website address and add that address (including the `/**` path) to the Redirect URLs allowlist.
5. Confirm the Auth email provider is enabled and the sender email configuration is suitable for invitations/password reset.

## Initial owner setup
1. Open the deployed site and register/sign in with the intended owner email.
2. Confirm the email address if Supabase requests it.
3. On Home, create the first company. It will create the owner membership automatically.
4. Open Settings and check the business name, phone and receipt header/footer.
5. Open Inventory and create one clearly marked test product with a small opening quantity.

## Transaction acceptance tests
1. Create a test supplier and receive a small purchase. Confirm product stock rises and the weighted-average cost changes as expected.
2. Sell one unit in POS using cash. Confirm a sale appears in Sales, stock falls by one and the printed receipt shows the correct total and change.
3. Create a customer with a credit limit. Verify the selected customer appears in POS and the credit/debt pages before using credit sales.
4. Test a sale discount with an owner/manager account and confirm the sale total and printed receipt match.
5. Test split tender with cash and card. Confirm the two payment lines add up exactly to the discounted total.
6. Test an M-Pesa payment only with an actual confirmation. Keep it pending until the exact transaction code is checked and entered in Verify M-Pesa.
7. Test a supplier credit balance and later settlement; verify an M-Pesa supplier instalment remains pending until the code is checked.
8. Test a savings deposit and withdrawal; check the resulting account balance and ledger.
9. Test a full refund on a clearly marked test sale. Confirm the sale changes to refunded and stock is restored.
10. Invite a separate staff email, accept the invitation and test that the staff role can only open permitted actions.
11. Open the POS and Inventory on two devices signed into the same company. Change stock on one and confirm the other screen refreshes. Attempt simultaneous checkout of the last available unit and confirm stock cannot go negative.

## Important current limitations
- Do not process sales while offline. An offline write queue and conflict-resolution workflow are not implemented.
- M-Pesa is manual transaction-code verification only. Automated Daraja STK Push/callbacks are not configured.
- SMS and email pages open the phone's own composer; automated sends and delivery tracking are not configured.
- Branch-level tills and branch-specific stock are not implemented yet; current isolation is by company.
- The Records Vault export is manual. Configure Supabase's own backup/restore strategy before relying on it for disaster recovery.
- The current Supabase database started empty. No Goldbizna Firebase records or users have been imported.

Do not replace an established live till with this edition until the tests above pass with real authenticated users.
