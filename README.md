# JFA WALLET

JFA WALLET is a responsive, installable web application for Chrome and Android, with a Supabase/PostgreSQL backend foundation. The interface is designed for a premium Mozambique-origin financial product. This repository is a starting product implementation, not a FlutterFlow project or a licensed financial service.

## Run locally

Serve the repository root with Python's standard-library HTTP server, for example:

```sh
python3 -m http.server 4173
```

Open `http://localhost:4173`. Install the app from Chrome's install control to use it as a PWA. Service-worker installation requires HTTPS or localhost.

## Deploy to GitHub Pages

The repository includes `.github/workflows/deploy-pages.yml`. It builds a minimal static artifact, runs JavaScript and PostgreSQL tests, enables Pages through the workflow, and deploys on pushes to `main`.

Optional repository Actions variables can configure the public Supabase client: `SUPABASE_URL` and `SUPABASE_ANON_KEY`. Set both or neither in **Settings → Secrets and variables → Actions → Variables**. The publishable/anon key is not a service credential. Never configure a service-role or payment-provider secret as a frontend variable.

## Configure Supabase

1. Create a Supabase project and apply `supabase/migrations/202612220001_initial_wallet.sql` followed by `supabase/migrations/202612220002_support_business_admin.sql` in the SQL editor or through the Supabase CLI.
2. Add the `SUPABASE_URL` and `SUPABASE_ANON_KEY` repository Actions variables to publish a configured browser client. For local builds, set both environment variables when running `node scripts/build.mjs`. The anon key is intended for client use; never place a service-role key or provider credentials in the frontend.
3. Enable email authentication in Supabase. Configure SMTP, allowed redirect URLs (including the final Pages URL), and email confirmation/recovery policies. Phone login additionally needs a configured SMS provider and sufficient provider quota.
4. Use the Supabase SQL editor to provision named company staff with the minimum required `staff_roles` role. Do not grant staff roles to customers.
5. Complete backup, monitoring, rate-limit, privacy, AML, and regulatory configuration with the relevant providers and Mozambique authorities before handling real money.

With no project configuration, the UI remains available but authentication and account data show a clear setup state. It never invents balances, exchange rates, transactions, bank details, or payment confirmations.

## Implemented foundation

- Responsive Home, Wallet, Payments, Shopping, and Profile navigation.
- Supabase Auth REST flows for email/phone password signup and login, OTP verification, password recovery, session refresh, and logout.
- User-scoped profile, wallet, and transaction reads through Supabase REST.
- PostgreSQL tables with row-level security, immutable ledger entries, an append-only audit trail, staff-role policies, support tickets, notification records, business applications, review-case structures, and service availability.
- Server-side internal transfers with row locking, double-entry posting, balance checks, and idempotency.
- User-owned multi-currency wallet opening, support requests, business applications, KYC review requests, notifications, receipts, and role-gated company administration.
- PWA manifest and offline app shell. Offline mode does not permit financial actions.

Pending balances currently remain zero; payment holds and external deposit/withdrawal posting are not implemented.

## Tests

Run `./tests/database/run.sh` to create an isolated PostgreSQL 17 container, apply both migrations against a minimal Supabase Auth schema, and exercise RLS, role separation, double-entry transfers, insufficient-funds rejection, idempotent retry, notifications, and user-owned records. This validates the SQL in a local PostgreSQL environment; it does not apply changes to a hosted Supabase project.

Run `node --check app.js` and `node scripts/build.mjs` to validate/build the static web app. No npm dependencies are required.

## Staff access and activation

Staff roles are **never self-service**. A project owner provisions approved company staff from the Supabase SQL editor by inserting their authenticated user ID and the least-privileged role into `public.staff_roles` (`support`, `compliance`, `risk`, or `operations`). Access to transactions, KYC, risk cases, user profiles, support tickets, and audit events is separately enforced by database policies. Staff roles cannot write wallet balances or ledger entries.

Integration status is informational. Only trusted server-side configuration can activate a provider; operations staff can pause active services. KYC requests record a status only and do not collect identity documents.

## Not activated

The schema and interface do **not** activate M-Pesa, e-Mola, Movitel, bank, card, international payout, KYC-document, 2FA, biometric, merchant, or shopping providers. Each requires official provider credentials, commercial agreements, compliance review, and/or regulatory authorization. No payment success is simulated. The internal transfer RPC requires a ledger-funded wallet and a known recipient account; no customer deposit flow is enabled. It is not a substitute for production fraud, AML, limits, reconciliation, or dispute controls.

There is no FlutterFlow source project or native Android APK here. Chrome on Android can install the PWA; see [ANDROID.md](ANDROID.md) for the optional Trusted Web Activity release path. Native biometrics, card issuance, banking, payment rails, rates, KYC document collection, fraud monitoring, and shopping still require backend implementations, approved counterparties, credentials, and regulatory review.
