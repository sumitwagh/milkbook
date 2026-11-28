# MilkBook

A simple milk delivery tracker and billing app for a daily milkman.

- Every scheduled delivery day is counted as delivered automatically — just mark the days milk didn't come.
- Monthly bill, payments (Cash / UPI / Bank Transfer, partial and advance), running balance.
- Calendar view, monthly reports, PDF and Excel export, backup and restore.

Single static page (`index.html`) — no build step. On Vercel, records are saved in the browser (localStorage); use Settings → Download backup to keep a copy.
