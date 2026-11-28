# MilkBook

A simple milk delivery tracker and billing app for a daily milkman.

- Every scheduled delivery day is counted as delivered automatically — just mark the days milk didn't come.
- Monthly bill, payments (Cash / UPI / Bank Transfer, partial and advance), running balance.
- Calendar view, monthly reports, PDF and Excel export, backup and restore.

## Sync

The website (`index.html`, deployed on Vercel) and the iPhone app (`ios/`) share one Supabase database (`supabase/schema.sql`). Sign in with the same email on both and every change syncs — the website updates live, the app syncs on open, every 30 seconds, and on pull-to-refresh. Row-level security keeps each account's records private.

## Project layout

- `index.html` — the web app, a single static page (no build step)
- `ios/` — native SwiftUI iPhone app (open `ios/MilkBook.xcodeproj` in Xcode)
- `supabase/schema.sql` — database tables and security policies
