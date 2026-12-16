# Going live: real payments and real fiscal receipts

Production: frontend `www.lunababy.eu` (Vercel, deploys `main`), API `api.lunababy.eu` (Render, deploys `main`,
runs pending migrations on deploy), database on Supabase. Stripe Checkout is hosted, so **only the backend** holds
Stripe keys; the frontend needs nothing new.

## 1. Stripe live account (owner, in the Stripe dashboard)

The sandbox (`LunaBaby sandbox`) and the live account (`LunaBaby`, `acct_1UXrAUPOfTqHZ3xl`) are separate accounts with
separate keys, webhooks and payment-method settings.

1. **Activate payments** (Settings → Activate payments): business type *Samostalna djelatnost ili obrt*, OIB, the
   owner's identity, the IBAN for payouts, statement descriptor (e.g. `LUNABABY`), support email and phone,
   website `https://www.lunababy.eu`.
2. **Webhook** (Developers → Webhooks → Add endpoint, live mode):
   - URL: `https://api.lunababy.eu/api/v1/stripe/webhooks`
   - Events: `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `checkout.session.expired`,
     `checkout.session.async_payment_failed`
   - Copy its signing secret (`whsec_…`) for step 3.
3. **Secret key**: Developers → API keys → live *Secret key* (`sk_live_…`). A restricted key also works if it can
   write Checkout Sessions and Coupons, and read Payment Intents, Charges and Payment Method Configurations.
4. **Payment methods**: after the deploy, in the Render shell: `bin/rails stripe:configure_payment_methods`
   (cards, Apple Pay, Google Pay, Link, Revolut Pay; everything else, including PayPal, is switched off). Revolut Pay may need its own
   approval in live mode; Checkout simply hides it until approved.

## 2. Fiscalization (owner)

1. **Register the business premises** in ePorezna → Fiskalizacija → *Poslovni prostori*:
   oznaka `WEB1`, internet sales (no fixed address: the obrt's seat, Dankovečka ulica 116A, 10040 Zagreb),
   working hours 0–24. Do this **before** the first receipt.
2. The certificate for Render is already prepared (same key and password as FINA's file, re-encrypted with AES-256):
   `~/Downloads/lunababy-fiscal-cert-base64.txt`. Keep it private: it is the signing key.

## 3. Render environment (backend service)

| Variable | Value |
| --- | --- |
| `STRIPE_SECRET_KEY` | live secret key from step 1.3 (replaces the `sk_test_…` key) |
| `STRIPE_WEBHOOK_SECRET` | live webhook signing secret from step 1.2 |
| `FISCAL_ENABLED` | `true` |
| `FISCAL_ENVIRONMENT` | `production` |
| `FISCAL_CERT_P12_BASE64` | the whole contents of `lunababy-fiscal-cert-base64.txt` |
| `FISCAL_CERT_PASSWORD` | the certificate password |

OIB, premises, device, seller name and address come from `Fiscal::Config::DEFAULTS`. `FRONTEND_URL` must be
`https://www.lunababy.eu` (Stripe's return URLs). SMTP must already work: receipts go out by email.
Solid Queue runs inside Puma (`SOLID_QUEUE_IN_PUMA`); it sends receipts and runs the 10-minute retry.

## 3b. Pakirko (warehouse)

Set `PAKIRKO_ENABLED=true`, `PAKIRKO_BASE_URL=https://wms.pakirko.hr/api/merchant/v1`, `PAKIRKO_CLIENT_ID` and `PAKIRKO_CLIENT_SECRET` on Render, and
enter each box's Pakirko SKU in Admin → Paketi. Orders for boxes without a SKU wait (shown on the order page)
and go out automatically once the SKU is set. Details: [pakirko.md](pakirko.md).

## 4. Deploy and check (Render shell, after the deploy)

```bash
bin/rails fiscal:verify   # certificate opens, OIB matches, signature and XSD valid. Sends nothing.
bin/rails fiscal:echo     # production CIS answers. Creates no receipt.
bin/rails stripe:configure_payment_methods
```

## 5. First real purchase

1. Buy the cheapest box on `www.lunababy.eu` with a real card.
2. Expect: Stripe payment *Succeeded*, order *paid* in admin, an email with the receipt PDF, and in admin → order →
   *Fiskalni računi* receipt `1/WEB1/1` **with a JIR**. Scan the QR code: porezna.gov.hr should show the receipt.
3. No JIR after a minute: the error is on the receipt in admin (`last_error`). The customer already has a valid
   receipt with its ZKI; fix the cause and the retry job delivers it within 10 minutes.
4. Undo: refund the payment in Stripe, then *Storniraj račun* in admin, which issues `2/WEB1/1` with the negative
   total and emails it. Both receipts stay on record; that is how a cancelled sale is supposed to look.

## Rollback

`FISCAL_ENABLED=false` stops new receipts without touching the rest. Switching Stripe back to the `sk_test_` key and
the sandbox webhook secret returns checkout to test mode.
