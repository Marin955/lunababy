# Fiscalization (fiskalizacija računa u krajnjoj potrošnji)

Every paid order gets a fiscal receipt, sent to the Tax Administration's service (CIS) and emailed to the customer as a PDF.
Implemented against the CIS technical specification **v2.7** (July 2026) and the WSDL/XSD bundle v1.10.

## Flow

1. **Card / Stripe:** `OrderPayment.complete!` → `IssueFiscalReceiptJob`.
   **Cash on delivery:** admin marks the order *delivered* → `OrderPayment.cash_collected!` → the same job, payment code `G`.
2. `Fiscal::Issuer` numbers the receipt (`n/WEB1/1`, restarting at 1 every calendar year, Postgres advisory lock),
   computes the **ZKI** locally (RSA-SHA256 of the fields, then MD5) and stores the receipt **before** anything is sent.
3. `Fiscal::Fiscalizer.deliver!` sends the signed `RacunZahtjev` (`Fiscal::RequestBuilder` + `Fiscal::Signer`:
   enveloped XMLDSig, exclusive C14N, RSA-SHA256) through `Fiscal::Client` and stores the **JIR**.
4. `ReceiptMailer.receipt` emails the PDF (`Fiscal::ReceiptPdf`: seller, number, time, items, payment method,
   operator, non-VAT note, ZKI, JIR and the QR code `https://porezna.gov.hr/rn?jir=…&datv=YYYYMMDD_HHMM&izn=<cents>`).
5. **CIS down or rejecting:** the customer still gets the receipt with its ZKI (QR uses `zki=`).
   `RetryFiscalReceiptsJob` (every 10 min, `config/recurring.yml`) resends with `NakDost=true`, keeping the original
   time and ZKI, and emails the shop inbox once a receipt is 24 h old (legal limit: 2 working days).
6. **Storno:** admin order page → *Storniraj račun* → `StornoFiscalReceiptJob`: a new receipt with a new number and the
   negative total, emailed to the customer. The refund itself is done separately in Stripe.

Payment codes: `K` card (incl. Apple/Google Pay), `O` other Stripe methods (PayPal, Revolut Pay), `G` cash on delivery.

## Configuration (ENV)

Four variables: `FISCAL_ENABLED=true` (nothing is issued without it), `FISCAL_ENVIRONMENT`, `FISCAL_CERT_P12_BASE64`
(or `FISCAL_CERT_PATH` locally) and `FISCAL_CERT_PASSWORD`. The business's own details (OIB 46195104508, premises
`WEB1`, device `1`, seller name and address) are `Fiscal::Config::DEFAULTS`; the matching `FISCAL_*` variables
override them. See `Fiscal::Config` for the rest.
`FISCAL_ENVIRONMENT=test` talks to `cistest.apis-it.hr` and needs a **FINA DEMO** certificate; `production` talks to
`cis.porezna-uprava.hr` and every call creates a real receipt.

CIS's TLS certificates are issued by **Fina RDC 2020** (production) and **Fina Demo CA 2020** (test), which no system
trusts by default. `backend/config/fiscal/fina-ca.pem` (committed, public certificates) holds Fina Root CA, Fina RDC 2020,
Fina RDC 2025, Fina Demo Root CA and Fina Demo CA 2020, downloaded from the AIA URLs in the CIS server certificates and
in our own FINA certificate (rdc.fina.hr, demo-pki.fina.hr) on 2026-12-14; the earliest expiry is July 2030. The app
trusts the CAs, not one server certificate, so CIS renewing its certificate (next: 17 Dec 2026, about 05:00) needs no
change as long as the new one comes from one of these CAs. Point `FISCAL_CA_FILE` elsewhere to override. If CIS ever
switches issuer, re-run `openssl s_client -connect cis.porezna-uprava.hr:8449 -showcerts` and add the new CA.

FINA's fiscal certificates move to 3072-bit RSA keys (and later ECC) from 1 Jan 2027; existing 2048-bit certificates
stay valid until they expire (ours: March 2031). When renewing, check that `Fiscal::Certificate#oib` still reads the
OIB, since the new certificates change the `organizationIdentifier` format.

FINA `.p12` files use legacy encryption (RC2/3DES, SHA-1 MAC). The app loads OpenSSL's legacy provider to read them
(`openssl` gem ≥ 3.2), but production uses a copy re-exported with AES-256 and a SHA-256 MAC (same key and password), so
it does not depend on the server's OpenSSL shipping the legacy module.

## Checks

```bash
cd backend
bin/rails fiscal:verify   # offline: certificate, OIB match, ZKI, signature, XSD, QR link. Sends nothing.
bin/rails fiscal:echo     # CIS echo: TLS and availability only, no certificate, nothing recorded
bundle exec rspec spec/services/fiscal spec/requests/admin/fiscal_receipts_spec.rb
```

`ProvjeraZahtjev` (check-only request) exists **only** on the test service, so it needs the demo certificate.

## Going live

See [go-live.md](go-live.md): ePorezna premises registration, the Render variables and the first real purchase.
