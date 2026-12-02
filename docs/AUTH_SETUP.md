# MilkBook — sign-in, Sign in with Apple and admin setup

## How sign-in works

| | iPhone / iPad / Mac app | Website |
|---|---|---|
| First launch | Welcome pages (4) → sign-in screen → milkman details | `/signin` page |
| Sign in with Apple | Apple’s native button (shown once switched on in Supabase) | “Continue with Apple” (shown once switched on) |
| Email | Sign in / Create account (8+ characters) / Forgot password | Same |
| No account | “Continue without an account” — records stay on the device | “Use MilkBook without an account” — records stay in the browser |
| Account settings | Settings → Account: change email/password (email accounts), sign out, delete | Same |

Both use the same Supabase accounts, so you can sign in with Apple on the iPhone and with the same Apple ID on the website and see the same household.

The Apple button appears on its own once the Apple provider is turned on in Supabase. The apps check `/auth/v1/settings` on every launch.

Following Apple’s rules:
- Apple’s own button, at least as prominent as the other options (guideline 4.8 and the Human Interface Guidelines).
- Only the email is requested, and a hashed nonce protects the sign-in.
- If someone stops using their Apple ID with MilkBook (iPhone Settings → Apple ID → Sign in with Apple), the app signs them out the next time it opens.
- Deleting an account first revokes the Apple tokens. This is required since June 2022, and it’s handled by the `milkbook-apple-revoke` Edge Function.

---

## 1. Admin dashboard (works today)

- **URL:** https://milkbook-tau.vercel.app/admin
- **Login:** your normal MilkBook account, **sumitmwagh@gmail.com**, with the same password you use in the app. You can also use “Forgot password?” there.
- **Shortcut:** when you’re signed in to the website as an admin, Settings → About shows an **Admin dashboard** button.
- **Add or remove admins:** use the *Admins* card on the dashboard. The person needs a MilkBook account first. You can’t remove the last admin.
- **In a new Supabase project,** make the first admin with SQL (Supabase → SQL editor), after signing up in the app:
  ```sql
  insert into public.milkbook_admins (user_id)
  select id from auth.users where email = 'sumitmwagh@gmail.com';
  ```
- **What admins can see:** totals, sign-ups, errors, and account details (email, dates, record counts). They can’t see anyone’s deliveries, notes or payments. Security is enforced in the database: every admin function checks `milkbook_is_admin()`, and the admin table can’t be read directly.

---

## 2. Supabase settings (dashboard → your project)

1. **Authentication → URL Configuration**
   - Site URL: `https://milkbook-tau.vercel.app`
   - Redirect URLs: add `https://milkbook-tau.vercel.app/**`
   - *Without this, password-reset and confirmation links open the wrong site.*
2. **Authentication → Emails → SMTP:** use your own sender, e.g. Resend or Brevo. The built-in sender only allows a few emails an hour.
3. **Authentication → Providers → Apple.** Do this **last**, after Part 3:
   - Enable **Sign in with Apple**.
   - **Client IDs:** `com.sumitwagh.MilkBook.web,com.sumitwagh.MilkBook` — **the website Services ID must come first** (Supabase uses the first ID for website sign-in), then the app’s bundle ID.
   - **Secret Key (for OAuth):** only needed for the website. Generate it from your `.p8` key with the tool on the Supabase Apple provider page. **It expires every 6 months**, so set a reminder to make a new one.
4. **Edge Functions → Secrets** (for revoking Apple tokens on account deletion):

   | Name | Value |
   |---|---|
   | `APPLE_TEAM_ID` | your 10-character Team ID (Apple Developer → Membership) |
   | `APPLE_KEY_ID` | the Key ID of the Sign in with Apple key |
   | `APPLE_PRIVATE_KEY` | the whole contents of the `.p8` file |
   | `APPLE_CLIENT_IDS` | `com.sumitwagh.MilkBook,com.sumitwagh.MilkBook.web` |

The database needs no changes: the admin functions and the `milkbook-apple-revoke` function are already deployed. For a new project, run `supabase/schema.sql` and deploy `supabase/functions/milkbook-apple-revoke`.

---

## 3. Apple Developer account (needs the paid program, US$99/year)

1. **Xcode → MilkBook target → Signing & Capabilities → + Capability → Sign in with Apple.**
   This creates `MilkBook.entitlements` and turns the capability on for the App ID `com.sumitwagh.MilkBook`.
   *Do this before step 2.3 above. The app’s button only appears when the server says Apple is on, and it needs this capability to work.*
2. **Certificates, IDs & Profiles → Identifiers → + → Services IDs** (for the website):
   - Identifier `com.sumitwagh.MilkBook.web`, description “MilkBook Web”.
   - Turn on **Sign in with Apple → Configure**:
     - Primary App ID: `com.sumitwagh.MilkBook`
     - Domains: `fibzdavatlvqdtzwhlhx.supabase.co`
     - Return URL: `https://fibzdavatlvqdtzwhlhx.supabase.co/auth/v1/callback`
3. **Keys → +** → name it “MilkBook Sign in with Apple” → tick **Sign in with Apple** → Configure → Primary App ID `com.sumitwagh.MilkBook` → **Download the `.p8` once** (Apple won’t show it again) and note the **Key ID**.
4. **Services → Sign in with Apple for Email Communication** → register your sending domain or address (e.g. `sumitwagh.com` / `hello@sumitwagh.com`) and set up SPF. Without this, confirmation and reset emails won’t reach people who chose *Hide My Email*.

When you move to a dedicated Supabase project, change the domain and return URL in step 3.2 to the new project’s address.

---

## 4. Quick test checklist

- [ ] Fresh install (delete the app first): the welcome pages show, then the sign-in screen
- [ ] Continue without an account → milkman details → Home
- [ ] Create an email account → confirmation email arrives → sign in → same records on the website
- [ ] Forgot password → the email link opens the website → set a new password
- [ ] Sign in with Apple on iPhone and on the website (same Apple ID gives the same account)
- [ ] Settings → Account → Delete account as an Apple user: Apple asks to confirm, then the account is gone
- [ ] `/admin` with your account: you see the dashboard. With a non-admin account: “Not an admin”
