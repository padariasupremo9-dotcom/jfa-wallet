# JFA WALLET

JFA WALLET is a responsive, installable web application for Chrome and Android, with a Supabase/PostgreSQL backend foundation. The interface is designed for a premium Mozambique-origin financial product. This repository is a starting product implementation, not a FlutterFlow project or a licensed financial service.

## Run locally

Serve the repository root with Python's standard-library HTTP server, for example:

```sh
python3 -m http.server 4173
```

Open `http://localhost:4173`. Install the app from Chrome's install control to use it as a PWA. Service-worker installation requires HTTPS or localhost.

## Deploy to GitHub Pages

The repository includes `.github/workflows/deploy-pages.yml`. In the GitHub repository settings, open **Pages** and select **GitHub Actions** as the build and deployment source. Pushes to `main` will publish the PWA.

## Configure Supabase

1. Create a Supabase project and apply `supabase/migrations/202612220001_initial_wallet.sql`.
2. In `config.js`, set `supabaseUrl` and the project's **publishable/anon key**. This key is intended for client use; never place a service-role key or provider credentials in this file.
3. Enable email and/or phone authentication in Supabase. Configure SMTP and an SMS provider, allowed redirect URLs, and email/phone confirmation policies before testing verification and recovery.
4. Serve the app over HTTPS in production. Configure database backups, monitoring, rate limits, and operational access controls in Supabase.

With no project configuration, the UI remains available but authentication and account data show a clear setup state. It never invents balances, exchange rates, transactions, bank details, or payment confirmations.

## Implemented foundation

- Responsive Home, Wallet, Payments, Shopping, and Profile navigation.
- Supabase Auth REST flows for email/phone password signup and login, OTP verification, password recovery, session refresh, and logout.
- User-scoped profile, wallet, and transaction reads through Supabase REST.
- PostgreSQL tables with row-level security, immutable ledger entries, an insert-only audit trail, and a server-side internal-transfer RPC with atomic double-entry posting and idempotency.
- PWA manifest and offline app shell. Offline mode does not permit financial actions.

## Not activated

The schema and interface do **not** activate M-Pesa, e-Mola, Movitel, bank, card, international payout, KYC, 2FA, biometric, merchant, or shopping providers. Each requires real provider credentials, commercial agreements, compliance review, and/or regulatory authorization. No payment success is simulated. The internal transfer RPC requires a funded wallet and a known recipient account and is not a substitute for production fraud, AML, limits, or dispute controls.

The requested FlutterFlow authoring project cannot be generated from this repository environment. This implementation is a PWA foundation; porting the interface into FlutterFlow and validating native Android behavior remain separate work.
