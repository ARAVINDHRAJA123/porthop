# PortHop Pro: pricing, payments, licences and builds

Written 11 December 2026. Prices were looked up that day; most come from reviews and resellers rather than the
vendors' own checkouts, so check each vendor's page before quoting them anywhere.

## What is built

- **Licence keys:** `make_licence.py` signs keys offline with an Ed25519 key kept in `~/.porthop-release/licence-signing-key.pem`.
  - The apps check keys with the public half, `licence-key.pub`, so there is no activation server and nothing runs
    that could cost money or go down.
  - A key carries the edition, when its year of updates ends, and the first 32 hex characters of the SHA-256 of the
    buyer's email. It does not carry the address itself.
- **Edition check:** both apps share the same key format and the same tests (`Tests/golden/licence`).
- **Year of updates:** Pro stays on in every version built up to the key's "updates until" date. A newer build shows
  that the year has ended, and earlier versions keep Pro.
- **Two machines per key:** written in the Pro page's wording, not enforced.
- **Copy Diagnostics:** in the ⋯ menu and on the Pro page. It copies the app version, the system, the phone's model
  and the last problem, with no names, serial numbers or phone identifiers.
- **FAQ:** `docs/FAQ.md` covers the five commonest USB and Trust problems. Both apps link to it.
- **Mac disk image:** `make_release.py` now also writes `PortHop-<version>-mac.dmg` for first installs. Updates still
  use the signed zip.

## Free and Pro

| Free | Pro |
| :--- | :--- |
| Copying, albums and search | Vault (backing up into it) |
| Spyware check | Tune-up (switching apps off) |
| Phone report (battery and storage) | Saved hops that run by themselves on plug-in |
| Browsing, checking and restoring a vault | Chat export (Messages and WhatsApp as web pages and PDF) |
| Measuring a phone, and undoing a tune-up | Screen recording (the live view and screenshots stay free) |
| | Copy reports (the CSV written after a copy) |

Restoring files and undoing changes are never paywalled. Someone whose Pro year has ended, or who never paid, can
always get their photos out of a vault and put their phone back as it was.

## Competitors' prices (December 2026)

| Product | Model | Price | Notes |
| :--- | :--- | :--- | :--- |
| iMazing | Subscription only since June 2025 | US$29.99 a year, 1 device; $49.99 for 5 devices | Earlier one-time licences still work. |
| AnyTrans for iOS | One-time or yearly | US$59.99 lifetime, 1 computer; $39.99 a year | Often on sale for about $20 to $30. |
| Dr.Fone (Wondershare) | Per module, or the full toolkit | About US$115.95 lifetime for the full toolkit (list $162.95); $49.95 for single modules | Frequent promotions. |
| Syncios Data Transfer | One-time or yearly | US$39.95 lifetime, 1 PC; $29.95 a year | |
| MobiKin Assistant for iOS | One-time or yearly | US$39.95 lifetime, 1 computer (MobiKin's press release, September 2026); $29.95 a year | |

**Takeaway:** a one-time US$19 sits well below every competitor's lifetime price ($39.95 to $115.95) and below
iMazing's yearly fee. ₹999 is about US$11–12, which matches what Indian users pay for apps and stays clearly cheaper
than the alternatives' ₹3,000+.

None of these products combines iPhone and Android with a deduplicated, versioned vault and a measured, undoable
Android tune-up.

**Suggested test:** launch at ₹999 / US$19. If it sells, try US$24 for the rest of the world after 3 months.

Sources:
- [iMazing pricing 2026 (Chatcove)](https://chatcove.app/imazing-pricing/)
- [How much is iMazing (Textport)](https://textport.com/articles/imazing-pricing-licensing-faq-2026)
- [AnyTrans review 2026 (Ciroapp)](https://ciroapp.com/software/anytrans)
- [Dr.Fone Basic pricing (Wondershare)](https://drfone.wondershare.com/buy/drfone-basic.html)
- [Dr.Fone deals (Colormango)](https://www.colormango.com/product/wondershare-drfone_139551.html)
- [Buy Syncios Data Transfer (Syncios)](https://www.syncios.com/data-transfer/purchase.html)
- [MobiKin iOS Assistant update (Send2Press)](https://www.send2press.com/wire/mobikin-updates-ios-assistant-for-faster-data-migration-to-iphone-18/)

## Taking payments

| Provider | For | Fees | India payouts | Status |
| :--- | :--- | :--- | :--- | :--- |
| Razorpay | Buyers in India (UPI, cards, net banking) | About 2% + 18% GST on the fee; international cards up to 3% | INR to an Indian bank account | Already used in SpendPattern. One source reports a new 0.4% UPI charge above ₹2,000 from October 2026; check razorpay.com/pricing. |
| Paddle | Everyone else (merchant of record: handles VAT and sales tax) | 5% + 50¢ per sale | Monthly, US$100 minimum, by bank wire or Payoneer; up to US$15 wire fee; usually paid in USD | India isn't on Paddle's unsupported list. Confirm the payout fee with Paddle. |
| Lemon Squeezy | — | 5% + 50¢, plus 1% on non-US bank payouts | | **Don't use.** Sources say it stopped taking new stores in November 2026 and stops processing in March 2027. |

**Suggested set-up:**
- **Razorpay Payment Pages** for India: ₹999.
- **Paddle** for the rest of the world: US$19, with Paddle collecting and paying sales tax and VAT.
- **Fulfilment, both providers:** a webhook, or a daily manual step at first, runs `python3 make_licence.py <buyer email>`
  and emails the key. Keep the signing key off any server, or move it to a small serverless function later.
- **Store link:** the apps' "Buy PortHop Pro…" button opens the README's "PortHop Pro" section
  (`Licence.buyURL` / `licence.BUY_URL`). Point that section at the two checkout pages when they exist.

Sources:
- [Paddle fees and payouts (FounderPayouts)](https://founderpayouts.com/provider/paddle/)
- [Merchant-of-record fees 2026 (tiun)](https://tiun.io/blog/merchant-of-record-fees-2026)
- [Lemon Squeezy review 2026 (Dodo Payments)](https://dodopayments.com/blogs/lemonsqueezy-review)
- [Lemon Squeezy alternatives (Gaurav Tiwari)](https://gauravtiwari.org/lemon-squeezy-alternatives/)
- [Razorpay charges 2026 (SoftwareSuggest)](https://www.softwaresuggest.com/blog/razorpay-payment-gateway-charges/)
- [Razorpay integration and UPI rules (Amitra Labs)](https://amitralabs.com/blog/razorpay-ecommerce-payment-integration)

## Signed builds

- **Mac:** Developer ID signing and notarization need the Apple Developer Program: US$99 a year, about ₹8,700 in India.
  - In India, enrolment is only through the Apple Developer app, and many developers report payment failures there.
    Plan time for that.
  - Once enrolled, `distribution/sign_and_notarize.sh` signs and notarizes the app. Sign the new DMG
    (`codesign` + `notarytool submit` + `stapler staple`) in the same step.
- **Windows:** Azure Artifact Signing (formerly Trusted Signing) is open to individual developers only in the US and
  Canada, so it isn't an option from India.
  - An **OV code-signing certificate** from a certificate authority works worldwide. It costs about US$129 to $220 a
    year with cloud signing: SSL.com eSigner from $129, Sectigo and Comodo about $219, and DigiCert $549.
  - Count the key-storage fee too: some cloud key stores charge more than the certificate.
  - With OV, SmartScreen warnings fade as the signed app builds a reputation.

Sources:
- [Code-signing options for Windows (Microsoft)](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)
- [Set up Artifact Signing (Microsoft)](https://learn.microsoft.com/en-us/azure/artifact-signing/quickstart)
- [SSL.com OV code signing](https://www.ssl.com/products/software-integrity/code-signing/ov/)
- [SSL Dragon code-signing certificates](https://www.ssldragon.com/ssl-certificates/code-signing/)
- [Apple Developer Program enrolment](https://developer.apple.com/support/enrollment/)

## Risks

- **iOS updates can break libimobiledevice.** Keep a "Tested with iOS x.y" line in the README and on the website, and
  test each major iOS release on a real iPhone before saying it works.
- **Support load:** the FAQ and Copy Diagnostics are there to keep first replies short.
- **Trademarks:**
  - Say "works with iPhone" and never suggest Apple or Google endorse PortHop. The README and FAQ say so.
  - Don't use Apple's icons or product images in marketing.
- **Open source:** the code is MIT-licensed, so anyone can build PortHop with Pro switched on. The licence is the honest
  way to pay for signed builds, updates and support; it isn't copy protection.
- **Tune-up list:** start with items checked on your own Xiaomi phones. Every item is unticked until its `verified` is
  true in `profiles/xiaomi_hyperos.json`.

## Before the first sale

1. Back up `~/.porthop-release` (both signing keys).
2. Test the Vault and the Tune-up on real phones, and update the README's "Not tested yet" list.
3. Enrol in the Apple Developer Program, notarize the Mac app, and buy a Windows OV certificate.
4. Create the Razorpay Payment Page and the Paddle product, then point the README's PortHop Pro section at them.
5. Make a first key for yourself with `python3 make_licence.py you@example.com` and check it in both apps.
