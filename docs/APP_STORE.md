# MilkBook — App Store launch kit

Everything needed to submit MilkBook to the App Store. Work through **Part A** once, then copy the text in **Part B–D** into App Store Connect.

---

## Part A — Steps only you can do (in order)

| # | Step | Where | Notes |
|---|------|-------|-------|
| 1 | **Enroll in the Apple Developer Program** (US$99 / year) | Apple Developer app on iPhone (India enrolment is app-only) | Individual enrolment is fine. Takes 1–2 days to approve. |
| 2 | **Free a Supabase slot and create a dedicated project** (`milkbook`, region Mumbai `ap-south-1`) | supabase.com → pause or delete one unused project | Tell Claude when it’s ready — it will run `supabase/schema.sql`, move your data and switch the app + website to it. |
| 3 | **Set Site URL & redirect URLs** | Supabase → Authentication → URL Configuration | Site URL `https://milkbook-tau.vercel.app` · Redirect URLs: `https://milkbook-tau.vercel.app/**` |
| 4 | **Custom email sender (SMTP)** | Supabase → Authentication → Emails → SMTP | Supabase’s built-in email is for testing only (a few emails per hour). Free options: Resend, Brevo, Zoho. Sender e.g. `MilkBook <hello@sumitwagh.com>`. |
| 5 | **Turn on leaked-password protection** (Pro plan) and **minimum password length 8** | Supabase → Authentication → Policies / Passwords | The apps already ask for 8+ characters on sign-up. |
| 6 | **Sign in with Apple** (optional but recommended) | Xcode → Signing & Capabilities → **+ Sign in with Apple**; Supabase → Auth → Providers → Apple → Client IDs: `com.sumitwagh.MilkBook` | Then set `AppConfig.appleSignIn = true` (iOS) and `APPLE_SIGNIN = true` (web, also needs a Services ID). |
| 7 | **Create the app record** | App Store Connect → Apps → + | Name *MilkBook – Milk Delivery Log* (or another available name), bundle ID `com.sumitwagh.MilkBook`, SKU `milkbook-ios`, primary language English (U.K.) or (U.S.). |
| 8 | **Create a review demo account** | Sign up in the app with e.g. `review@sumitwagh.com`, add a milkman, a few missed days and one payment | Put its email + password in App Review Information. |
| 9 | **Archive & upload** | Xcode: choose *Any iOS Device* → Product → Archive → Distribute App → App Store Connect | Bump **Build** (CURRENT_PROJECT_VERSION) each upload. Version stays 1.0 for launch. |
| 10 | **Screenshots** | Simulator: iPhone 6.9″ (e.g. iPhone 18 Pro Max) and iPad 13″ | See Part E. |
| 11 | **Submit for review** | App Store Connect → the 1.0 version → Add for Review | Typical review: 24–48 h. |

Already done in the code: account deletion in-app (5.1.1(v)), privacy manifest, export-compliance key (`ITSAppUsesNonExemptEncryption = NO`), Privacy Policy / Terms / Support pages, offline use without an account, iPad layout.

---

## Part B — Listing text

**Name (30):** MilkBook – Milk Delivery Log
**Subtitle (30):** Daily milk tracker & bills

**Promotional text (170):**
Every delivery day counts automatically — just tap the days milk didn’t come. Your monthly bill, payments and balance work themselves out.

**Description:**
MilkBook keeps track of your daily milk delivery and works out the bill for you.

Most days the milk arrives, so MilkBook counts every delivery day automatically. You only tap the days it didn’t come — or change the quantity when you took extra. At the end of the month the bill is ready, down to the last rupee.

• One tap for “not delivered” — from the app, the daily reminder or Siri
• Calendar with delivered, missed and special days at a glance
• Price changes that start from a date you choose — old bills never change
• Away for a few days? Mark the whole range at once
• Record cash, UPI or bank payments, including part-payments and advances
• Running balance carried month to month
• Monthly reports, PDF bill and spreadsheet export
• Send the bill to your milkman on WhatsApp in one tap
• Share with your family: everyone sees and updates the same records
• Works offline and syncs when you’re back online
• Use it on iPhone, iPad, Mac and the web
• Any currency

Private by design: no ads, no tracking. You can use MilkBook without an account; if you create one to sync, you can delete it at any time from Settings.

**Keywords (100):** milk,dairy,doodh,milkman,delivery,tracker,bill,calendar,daily,ledger,household,payment,expense,hisab

**Support URL:** https://milkbook-tau.vercel.app/support
**Marketing URL:** https://milkbook-tau.vercel.app
**Privacy Policy URL:** https://milkbook-tau.vercel.app/privacy
**Category:** Finance (secondary: Lifestyle)
**Age rating:** 4+ (answer “None” to every content question)
**Price:** Free · **Availability:** All countries
**Copyright:** 2026 Sumit Wagh

---

## Part C — App Privacy answers (App Store Connect → App Privacy)

*Do you or your third-party partners collect data from this app?* **Yes**

| Data type | Collected | Linked to user | Used for tracking | Purpose |
|---|---|---|---|---|
| Contact Info → Email Address | Yes | Yes | No | App Functionality |
| User Content → Other User Content (deliveries, payments, notes, milkman name/phone) | Yes | Yes | No | App Functionality |
| Diagnostics → Other Diagnostic Data (sync error messages) | Yes | Yes | No | App Functionality |

Everything else: **Not collected**. No tracking. (Data is only collected when the user chooses to create an account.)

---

## Part D — App Review Information

**Sign-in required:** Yes (only for sync; the app works without an account)
**Demo account:** *(the account from step A8)*

**Notes for the reviewer:**
MilkBook tracks a household’s daily milk delivery. The app works fully without an account — tap “Skip” on the welcome screen. An account is optional and only used to sync with the MilkBook website and share records with family members (Settings → Household).

To try it: on Home, tap “Milk not delivered today”; open Calendar and tap any past day to mark it missed; Reports shows the monthly bill (Share → PDF bill).

Account deletion: Settings → Account → Delete account (type DELETE to confirm). Password reset: Sign in → Forgot password?

The app does not use encryption beyond standard HTTPS (ITSAppUsesNonExemptEncryption = NO).

---

## Part E — Screenshots

Required: **iPhone 6.9″** (1320 × 2868) and **iPad 13″** (2064 × 2752). Up to 10 each; 4–5 is plenty.

1. **Home** — “Every delivery counted. Tap only the days it didn’t come.”
2. **Calendar** with a couple of red days — “See the whole month at a glance.”
3. **Reports** — “Your bill, worked out to the last rupee.”
4. **Payments** with a part-payment — “Cash, UPI or bank. Part-payments and advances.”
5. **Settings → Household** — “Share with your family.”

Use a demo milkman name (e.g. *Shree Dairy*) and avoid real phone numbers.

---

## Part F — Before every release

- [ ] Bump build number; version for feature releases (1.1, 1.2…)
- [ ] Test sign-up, sign-in, forgot password, delete account on a real device
- [ ] Test offline: airplane mode → mark days → back online → website shows them
- [ ] Check the Supabase security advisor (only the intentional “security definer” notices should remain)
- [ ] Update “What’s New”
