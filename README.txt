MABROUK TRADER'S POS PRO — INTEGRATION NOTES

M-Pesa manual verification is available in the POS and payment-verification screens.

Daraja STK Push and callback handling are deployed as Supabase Edge Functions:
- supabase/functions/daraja-stk-push/index.ts
- supabase/functions/daraja-callback/index.ts

The functions require server-side Daraja credentials and a callback token in Supabase Edge Function secrets. The default environment is sandbox. Live payments must not be enabled until credentials, callback validation, and end-to-end payment reconciliation have been tested.

Customer receipt SMS is handled by the send-customer-messages Supabase Edge Function and requires server-side Sozuri configuration plus an approved sender ID. Provider acceptance is not the same as handset delivery.

Never put consumer secrets, passkeys, callback tokens, Sozuri API keys, Supabase secret keys, or service-role keys in browser HTML/JavaScript or committed environment files.

Official Daraja portal: https://developer.safaricom.co.ke/
