# MilkBook

A simple milk delivery tracker and billing app for a daily milkman.

- Every scheduled delivery day is counted as delivered automatically — just mark the days milk didn't come.
- Monthly bill, payments (Cash / UPI / Bank Transfer, partial and advance), running balance.
- Calendar view, monthly reports, PDF and Excel export, backup and restore.
- Price, quantity and delivery-day changes take effect from a chosen date, so past bills never change.
- Away mode (mark a date range), share the bill on WhatsApp, any currency, household sharing.
- Works without an account; optional account for sync, with password reset, change email and in-app account deletion.

## Sync

The website and the iPhone/iPad/Mac app share one Supabase database (`supabase/schema.sql`), organised by household so family members can share records.

- **Real time** — the website and the app listen for changes over Supabase Realtime, so edits appear on other devices within a second or two. A full sync also runs whenever the app or page comes back to the foreground.
- **Offline** — every change is saved on the device first and queued. The website keeps its queue and a copy of the records in the browser (and the page itself works offline as an installable app). Queued changes are sent automatically when the connection returns.
- **Conflicts** — each change carries the version it was based on and the time it was made. If two devices changed the same entry, the most recent edit wins and the other is kept in `milkbook_conflicts`, so nothing disappears silently.
- **Integrity** — days are keyed by date and payments by a device-generated ID, so retries never create duplicates; deletions are synced as tombstones so nothing comes back by accident.
- **Status** — both show Synced / Syncing / Offline · N waiting / Sync failed; tap it for details and Sync now.
- **Security** — email sign-in; row-level security limits every read and write to the signed-in user's household.

## Project layout

- `index.html` — the web app, a single static page (no build step)
- `ios/` — native SwiftUI iPhone app (open `ios/MilkBook.xcodeproj` in Xcode)
- `privacy.html`, `terms.html`, `support.html` — legal and help pages (served at `/privacy`, `/terms`, `/support`)
- `admin.html` — privacy-first admin dashboard at `/admin` (totals and account metadata only; admins listed in `milkbook_admins`)
- `supabase/schema.sql` — the complete database: tables, security policies, sync, accounts and admin functions
- `docs/APP_STORE.md` — App Store launch kit: remaining steps, listing text, App Privacy answers, review notes
