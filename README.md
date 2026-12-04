# Pistachio

> Our developer likes to save money and spend it on pistachio tres leches. Hence the name.
> So the first thing Pistachio asks you is: what will you do with your saved money?

A native iOS app for shared household expenses. Two or more people link their phones into a
household, add expenses on their own, and sync with each other directly over Bluetooth / Wi-Fi
or by AirDrop. There is no server, no account and no sign-in: each phone keeps its own copy.

## Features

- **Household setup without accounts.** Start a household on one phone and get an ID such as
  `HH-7K2Q9M`. The other members choose *Join household*, type the ID, and sync once.
- **Savings goals.** Onboarding asks what you'll do with the money you save (pistachio tres
  leches, a holiday, an emergency fund, or anything you type), with an optional target. Each
  finished month, spending below your usual (the average of the three months before) counts as
  saved. Home shows the progress, and goals sync so the household can see each other's.
- **Dashboard.** Total spend with the change against last month, who owes whom, top category,
  your share, a donut of the 24 categories (same list and colours as the earlier web app) (tap a slice to see those expenses), a six-month
  comparison, top 5 merchants, recurring charges, spend by card, budgets and recent expenses.
- **Cards and accounts.** A synced list managed in Settings. Pick one on each expense, or once
  for a whole statement import.
- **Statement import.** PDF (including password-protected and scanned), CSV or a photo. Text is
  read on the phone (PDFKit and Vision OCR), then the AI endpoint you configure picks out the
  transactions. CSV files are read without AI when possible. You review each line, set who paid
  and the split, and save. Likely duplicates (for example the same joint-card statement uploaded
  by both partners) are flagged and unticked.
- **Manual expenses** with a per-expense split that defaults to the household ratio.
- **Activity.** Month-by-month transactions grouped by day, with type, category, card and
  payer filters, search, each member's split amounts and a filtered total. A search tab looks
  across every month. Everything is grouped by transaction date.
- **Settle up.** Mark a payment as settled; the other member confirms on their phone after a
  sync, and then the month is shown as settled.
- **Insights.** A savings coach that suggests ways to cut spending, cards that fit your
  categories, cheaper platforms and habits to review. It sends only category totals, top
  merchants and budgets, never individual transactions, notes or names. Repeating charges and
  month-over-month changes are worked out on the phone with no AI at all.
- **Sync.** Nearby (MultipeerConnectivity, encrypted, only phones with the same household ID are
  shown or accepted) or by sharing a `.hhsync` file through AirDrop, WhatsApp, email or Files.
  The receiving phone always shows a preview ("12 new, 3 updated, 1 deleted") and applies it only
  on *Accept*. *Accept and send mine* does a two-way sync in one tap.
- **AI configuration.** Base URL, path, model, key (Keychain), auth header and prefix, extra
  headers, query parameters, JSON mode, temperature and timeout. Presets for OpenAI, Azure
  OpenAI, OpenRouter and a local Ollama server.
- **Monthly PDF report** with categories, member shares, cards, who owes whom, AI advice and
  every transaction.
- **Budgets** with suggestions from the last 6 months and notifications at 80% and 100%.
- **CSV export and backup.**

## Design

The UI follows Apple's Human Interface Guidelines and adopts Liquid Glass on iOS 26 and later:
the system tab bar (with a separate search tab that minimises on scroll), toolbars and sheets
get the material automatically, and the only custom glass is the quick-action row floating over
the dashboard's animated brand gradient. Older systems fall back to materials and bordered
buttons, and Reduce Transparency / Reduce Motion are respected. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#design-system).

## Building

Requirements: Xcode 26 or later (for the iOS 26 SDK). The app runs on iOS 18 and later.

1. Open `Pistachio.xcodeproj`.
2. Select your team under *Signing & Capabilities* (the bundle id is `com.hitesh.pistachio`;
   change it if it's taken).
3. Run on two devices to try nearby sync. The simulator can't do Bluetooth sync, but file sync
   works there.

Run the core unit tests (models, sync merge, balances, statement parsing) with:

```sh
swift test
```

They also run on Linux in CI, alongside a simulator build of the app.

## Docs

- [Architecture, data model and sync](docs/ARCHITECTURE.md)
- [Feature ideas for later](docs/FEATURE_IDEAS.md)
