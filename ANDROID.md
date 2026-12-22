# Android delivery path

The current Android deliverable is the installable PWA served over HTTPS in Chrome. There is no native Flutter project or APK in this repository.

Once the production PWA is live:

1. Confirm the deployed app is HTTPS, installable, and uses the final app name, icons, and start URL.
2. For a Play Store wrapper, use the Android-maintained Trusted Web Activity (TWA) toolchain, such as Bubblewrap, against the deployed URL.
3. Build and sign the Android package with a production-owned signing key. Keep the keystore and passwords outside the repository and CI logs.
4. Host `/.well-known/assetlinks.json` on the app domain with the package name and the signing certificate SHA-256 fingerprint.
5. Validate navigation, offline behavior, authentication callbacks, file upload (when KYC is authorized), and payment-provider return URLs on physical Android devices.
6. Complete Play Console policy, privacy, financial-services eligibility, and regulatory reviews before distribution.

A TWA remains a web app inside Chrome. Native biometrics, device attestation, secure native storage, and full native Flutter behavior require a separately implemented native app and security review.
