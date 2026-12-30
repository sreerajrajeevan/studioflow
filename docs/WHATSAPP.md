# WhatsApp messaging in StudioFlow

The 1.4.1 rollout build keeps this feature disabled with `WHATSAPP_ENABLED=false`.
Its customer choices, owner settings and receipt status are hidden, and sync
never attaches messaging permission. Enabling it requires a separate build
after the account setup and live checks below. See ROLLOUT.md.

Owners connect a separate WhatsApp Business Platform number for each studio in Settings → WhatsApp. Billing staff can capture the customer's permission while creating a bill. A synced invoice can produce one PDF receipt with a thank-you. Owners can preview and confirm campaigns containing an approved offer template and an optional JPEG or PNG poster.

Sending starts paused. This change does not provision a Meta business account, register a phone number, accept provider terms, attach a payment method, upgrade Firebase, deploy functions or send customer messages.

## Customer flow

1. Enter the customer's number in Customer Details. Indian mobile numbers receive the +91 country code. International numbers must include their country code with a leading +.
2. Select the receipt checkbox after the customer requests a WhatsApp bill. Select the separate offer preference only after asking about promotional messages. Existing customer numbers are never treated as promotional permission automatically.
3. Finalize the bill. Billing stays local and works offline. On its first Firebase upload, the saved draft permission travels with that invoice. A cloud trigger updates the customer's preference and queues a receipt when automatic receipts were enabled at upload time.
4. The server generates the PDF from the synced invoice, uploads it privately to Meta, and sends the approved receipt template. The invoice screen and owner messaging screen show status updates.

A receipt's five body fields are customer name, studio name, official invoice number, currency and total, and payment status, in that order. The PDF includes the bill lines, discount, tax and payment status. A pending payment stays pending in the receipt. The message includes the thank-you. PDF generation currently uses the standard Latin font. Custom Unicode fonts are needed for non-Latin customer or service text in the PDF.

## Owner campaigns

The owner selects customers who have opted in to offers, chooses a supported approved marketing template, supplies its text fields and optionally chooses a JPEG/PNG poster of up to 5 MB. A public HTTPS image link is also supported. Previewing creates a draft and may upload the poster to Meta. The confirmation dialog shows the exact eligible count and message text. Only confirmation queues messages.

Each campaign supports up to 100 selected customers. Customers are paginated in groups of 100. Staff cannot list customers or create campaigns. Receipts and campaigns always use the connected number for that studio. Changing the number pauses messaging and prevents old queued jobs from moving to the new sender. Cancelling a campaign suppresses its remaining unsent jobs. Messages already accepted by Meta cannot be recalled.

## Meta prerequisites

Use Meta's official WhatsApp Business Platform. Register the number with Meta and grant the StudioFlow Meta app access to the studio's WhatsApp Business account. The owner then enters the business number, phone number ID, WhatsApp Business account ID and system-user access token in StudioFlow's connection dialog. The server verifies the number against the account's phone-number list before saving it. A number cannot be claimed by two studios.

The access token needs `whatsapp_business_messaging` and `whatsapp_business_management` for the account. Configure the shared StudioFlow Meta app's webhook and subscribe each connected business account to that app. Serving unrelated businesses through one app may require Meta business verification, advanced access and App Review. This version provides manual connection using Meta-issued account details. Meta Embedded Signup is a future onboarding improvement.

For a number used in the WhatsApp Business phone app, check Meta's supported coexistence or migration path and eligibility first. Do not unlink or delete the existing phone app account as part of routine configuration. The number owner's approval and Meta's onboarding flow are required for any migration.

Create and obtain approval for the following receipt template before enabling automatic receipts.

| Component | Value |
| --- | --- |
| Name | `studio_receipt` or the studio's chosen name |
| Category | `UTILITY`, subject to Meta approval |
| Language | `en`, or the exact approved language code |
| Header | Document, with a sample PDF submitted for approval |
| Body | `Hi {{1}}, your bill from {{2}} is ready. Invoice {{3}}. Total {{4}}. {{5}}. Thank you for visiting.` |
| Variables | Customer, studio, invoice number, amount, payment status |

Marketing templates must be approved as `MARKETING`. Supported components include a body with sequential positional text parameters, an optional image or static text header, a footer and static URL/phone/quick-reply buttons. Add a STOP quick reply and include clear opt-out instructions. Dynamic URL buttons, named parameters and other media header types are excluded from the template picker.

## Deployment

Firebase project `studio-flow-ba1ca` currently uses Spark. Deploying Cloud Functions requires the Blaze plan and its billing setup. Meta charges depend on delivered message category and market. Confirm the billing setup with the owner before deployment or activation.

The functions use Node 22, the Mumbai region and Firebase Admin. Configure the following server values using Secret Manager for secrets and a local, ignored `.env.<projectId>` file for the app ID. Do not commit any secret value.

| Value | Storage | Purpose |
| --- | --- | --- |
| `WHATSAPP_TOKEN_KEY` | Secret Manager | Base64-encoded random 32-byte key for AES-256-GCM token encryption |
| `WHATSAPP_APP_SECRET` | Secret Manager | Shared StudioFlow Meta app secret for verifying webhook signatures |
| `WHATSAPP_VERIFY_TOKEN` | Secret Manager | Random webhook verification token |
| `WHATSAPP_APP_ID` | Functions environment | StudioFlow Meta app ID, used to verify each account's webhook subscription |
| `WHATSAPP_GRAPH_VERSION` | Functions environment | Defaults to `v27.0` |

Deploy the `whatsapp` functions codebase using the existing Firebase project after billing and secrets are configured. Use the deployed `whatsappWebhook` URL as Meta's callback and subscribe to the `messages` field. Its GET challenge uses the configured verification token. Its POST handler verifies `X-Hub-Signature-256` over the original raw bytes before processing messages or statuses.

The Flutter client calls `https://asia-south1-<FIREBASE_PROJECT_ID>.cloudfunctions.net/whatsappAdmin` using its Firebase ID token. An optional `WHATSAPP_API_URL` build define can override that endpoint. Existing Firebase build defines remain required. No Meta access token or encryption key belongs in a build define, APK, local SQLite row or shared studio profile.

Provider tokens are encrypted in `/whatsappConnections/{studioUid}` using a random 96-bit IV, a 128-bit authentication tag and the studio UID as authenticated context. The key stays in Secret Manager. `/whatsappPhoneRoutes/{phoneNumberId}` routes authenticated webhook events to the correct studio. Both collections, and the per-studio WhatsApp collections, remain denied to client Firestore SDKs by the existing default-deny rules. Owner operations go through authenticated server functions. No rule expansion is needed.

Keep the token encryption key available. Replacing it without re-encrypting existing connections makes their stored tokens unusable. Rotate individual Meta tokens through the owner's connection dialog. Account-level provider permissions and secret access remain controlled by Firebase IAM and Meta.

## Delivery guarantees

The first receipt job uses a deterministic invoice ID. Campaign confirmation is transactional and creates one deterministic job per campaign and phone. Each send job is claimed once in a Firestore transaction. Replayed triggers cannot send it again.

The sender checks permission, studio sending state, campaign cancellation, connected number and invoice status immediately before calling Meta. A STOP reply blocks future offers and receipts. A later explicit request for a particular receipt may authorize that receipt. It does not re-subscribe the customer to offers. Late offline consent cannot override a more recent opt-out.

`accepted` means Meta accepted the request. `delivered` and `read` come from signed status webhooks. Status updates are monotonic. A timeout after submission is marked `unknown`. A crash after claiming can leave `sending`. Neither state is automatically retried because Meta may have already accepted the message. Check delivery with the provider before manually sending another message. There is no exactly-once guarantee across Firestore and an external messaging API.

This version sends the original receipt once. Later payment confirmations and voids do not automatically send a replacement invoice. The recipient receives the receipt snapshot at sending time. Use the existing PDF share action for a corrected document when appropriate. Campaign counts show queued recipients and individual delivery states. They are not billed-message totals.

## Validation

Run `npm ci --ignore-scripts`, `npm run check` and `npm test` inside `functions`. The WhatsApp workflow also runs server integration tests against an empty Firestore emulator, with all Meta requests replaced by a test provider. Those tests cover tenant isolation, number ownership, encrypted token storage, staff revocation, trigger replay, concurrent sends, campaign confirmation, STOP handling, status order, unknown delivery outcomes and sender changes. No real customer or Meta credentials are used.

Run Flutter analysis and `flutter test`. The added app tests cover number normalization, persisted consent, unchanged consent timestamps, phone edits, historical invoices, Firebase bill payloads, owner/staff controls and receipt status rendering.

Production activation still needs an end-to-end test with the studio owner's approved test recipient and verified business number. No production message should be described as tested based only on these automated tests.

## Official references

- [WhatsApp Business Messaging Policy](https://business.whatsapp.com/policy)
- [WhatsApp Business Platform pricing](https://business.whatsapp.com/products/platform-pricing)
- [WhatsApp webhook documentation](https://developers.facebook.com/documentation/business-messaging/whatsapp/webhooks/overview)
- [Meta phone number account API](https://developers.facebook.com/docs/graph-api/reference/whats-app-business-account/phone_numbers)
- [Firebase Functions deployment prerequisites](https://firebase.google.com/docs/functions/get-started)
