# Architecture

## Layout

```
Pistachio/
  App/            App entry, root view, tab bar, app-wide sheets (AppRouter)
  Core/           Platform-independent logic. Foundation only, unit tested with `swift test`
    Models.swift            Household, Member, Expense, Settlement, Budget, InsightReport,
                            PaymentAccount, SavingsGoal, the 24 categories
    SavingsProgress.swift   "Saved" per goal: spend below the usual month, counted monthly
    SyncEngine.swift        SyncBundle and the merge
    BalanceCalculator.swift Who owes whom, debt simplification
    SplitMath.swift         Percent splits
    StatementParsing.swift  CSV reader, date/number parsing, duplicate detection, chunking
    AIClient.swift          OpenAI-compatible chat completions client
    AIPrompts.swift         Statement and insight prompts, lenient decoding, local insights
  Services/       iOS-specific services
    LedgerStore.swift            @Observable store, JSON persistence
    PeerSyncService.swift        MultipeerConnectivity nearby sync
    SyncFile.swift               .hhsync files for AirDrop / sharing
    StatementTextExtractor.swift PDFKit + Vision OCR
    AIService.swift              Runs the AI jobs with the configured endpoint
    KeychainStore.swift          API key storage
  Views/          SwiftUI screens and the design system
Config/Info.plist Local network, Bonjour, Bluetooth and the .hhsync document type
Tests/            Core unit tests
```

## Storage

Each phone stores its household in one JSON file, `Application Support/ledger.json`, written
atomically with complete file protection. The phone's own identity (`DeviceProfile`: member id,
name, emoji) and the AI settings live in `UserDefaults`; the AI key lives in the Keychain.
Nothing is uploaded anywhere except the statement text and spending summary sent to the AI
endpoint the user configures.

## Sync model

There is no server, so every phone holds a full copy and phones reconcile pairwise.

- **Every record has its own UUID**, `updatedAt` and `updatedBy`. Expenses, settlements,
  budgets and insight reports all follow this.
- **Deletes are tombstones.** Deleting sets `isDeleted = true` and bumps `updatedAt`, so the
  deletion reaches other phones. Lists filter tombstones out.
- **Last writer wins per record.** The newer `updatedAt` wins; ties break on `updatedBy` so both
  phones always choose the same winner. A delete beats an older edit; an edit made after a
  delete restores the record.
- **Settlement confirmations are a grow-only set.** When two versions of a settlement meet,
  the winner keeps every confirmation either side has, so a confirmation can't be lost to a
  concurrent note edit.
- **Household settings** (name, currency, region, default split) are one last-writer-wins
  register. **Members** are a union keyed by member id. A phone that joins by ID starts with a
  placeholder household stamped `distantPast`, so its first sync adopts the real settings.
- **A sync sends the whole ledger** (`SyncBundle`). Household data is small, and sending
  everything means any two phones converge no matter how long since they last met or which
  phones they synced with in between. The merge is idempotent and order-independent (see
  `SyncEngineTests`).
- **Nothing is applied without consent.** The receiver computes a `SyncPreview` (counts of
  new, updated and deleted records, new members, settings change) and persists the merged
  ledger only when the user taps *Accept*. Bundles for another household ID are rejected.

### Transports

- **Nearby**: MultipeerConnectivity (Bluetooth and peer-to-peer Wi-Fi), service `hh-ledger`,
  encryption required. Phones advertise their household id in discovery info; the browser only
  lists matching phones, and invitations carry the household id and are declined if it differs.
- **File**: a `.hhsync` JSON file (exported type `com.hitesh.pistachio.sync`) shared any way
  the user likes. Opening it in the app shows the same preview.

## Balances and settling

For a month, each member's net is `paid − share + settledOut − settledIn`, counting only
confirmed settlements. Nets are turned into the smallest set of transfers by matching the
largest debtor with the largest creditor. A settlement is proposed by one member (their
confirmation is recorded), confirmed by the other on their phone, and both phones count it
after the next sync. A month is *settled* when it has expenses, no open transfers and no pending
settlements.

## AI

`AIClient` talks to any OpenAI-compatible `/chat/completions` endpoint. Base URL, path, model,
auth header and prefix, extra headers and query items are configurable, which covers OpenAI,
Azure OpenAI, OpenRouter and local servers such as Ollama or LM Studio.

- **Statements**: text is split into ~12k-character chunks and each chunk is parsed into
  `{"transactions":[…]}`. Decoding is lenient: one malformed line is dropped instead of failing
  the whole statement, and amounts like `"AED 1,250.00"` or negative numbers are understood.
- **Insights**: only a `SpendingSummary` is sent (per-month totals by category, top merchants,
  repeating merchants, budgets, currency and region). The answer is stored as an
  `InsightReport` and syncs to other members like any other record.

## Design system

`Views/Components/DesignSystem.swift` holds the shared look:

- Liquid Glass only in the functional layer. The system tab bar, toolbars and sheets adopt it
  automatically on iOS 26; `glassSurface` and `glassButton` wrap the custom cases with
  `#available(iOS 26, *)` fallbacks and an opaque fallback under Reduce Transparency, and
  `glassGroup` wraps neighbours in a `GlassEffectContainer`.
- Brand colour lives in the content layer: an animated `MeshGradient` hero (paused under
  Reduce Motion) that the floating glass controls pick up.
- One prominent action per screen, rounded numerals with `numericText` transitions, category
  colours and icons, haptics through `sensoryFeedback`, 44 pt targets, and accessibility
  labels on charts and custom controls.
