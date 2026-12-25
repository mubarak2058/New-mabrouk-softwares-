# MABROUK TRADER'S — New POS System

This is a separate code copy of the MABROUK TRADER'S application from Goldbizna.

## Important separation
- This repository does not connect to the original Goldbizna Firebase project.
- `firebase.js` contains placeholders. Create a NEW Firebase project and replace them before testing or deployment.
- Live Firebase records, user accounts, passwords, authentication users, secrets and billing settings are not copied.
- The original `.firebaserc` and workflows that deploy to `goldbizna` were intentionally excluded to prevent accidental changes to the existing system.

## Included modules
POS, inventory, purchases, customers, sales, payment verification, debts, savings, reports, dashboard, users, settings, master control room, returns, sync center, supporting Firebase functions and scripts.

The copied source has not yet been tested against a new Firebase project. Configure the new backend and then run the application checks before using it for real sales.
