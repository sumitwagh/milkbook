# MilkBook for iPhone

Native SwiftUI version of MilkBook — track daily milk deliveries, bills and payments.

## Run it on your iPhone

1. Open `MilkBook.xcodeproj` in Xcode (16 or newer).
2. Click the **MilkBook** project → **Signing & Capabilities** → choose your **Team** (your Apple ID works — add it under Xcode › Settings › Accounts if needed).
3. Plug in your iPhone (or pick it over Wi-Fi), select it as the run destination, press **⌘R**.
4. First time only, on the iPhone: Settings › General › VPN & Device Management → trust your developer certificate. With iOS 16+, also turn on Settings › Privacy & Security › **Developer Mode**.

With a free Apple ID the app works for 7 days, then just press ⌘R again to re-install (your data stays). A paid Apple Developer account removes that limit.

## How it works

- Every delivery day counts as **delivered automatically** at your usual quantity. You only mark the days milk didn’t come (switch this off in Settings to mark each day yourself).
- **Home** — one tap “Milk not delivered”, live monthly bill, balance, charts.
- **Calendar** — one tap turns a day red / back; press and hold for details (quantity, price, notes).
- **Payments** — Cash / UPI / Bank Transfer, partial and advance payments, running balance.
- **Reports** — any month, export a PDF bill or a spreadsheet (opens in Excel / Numbers).
- **Reminder** — optional daily notification with a “Milk not delivered” button.
- **Siri / Shortcuts / Action button** — “Milk not delivered in MilkBook”.
- **Backup** — same file format as the MilkBook web app, so records move between them.

Requires iOS 17. Data is stored on the device with SwiftData.
