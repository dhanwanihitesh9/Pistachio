import Foundation

/// What one phone sends to another. It is the sender's whole ledger: household data is
/// small, and sending everything means a sync never misses a change no matter how many
/// phones or how long ago they last met.
struct SyncBundle: Codable {
    static let currentFormat = 1
    static let fileExtension = "hhsync"

    var format: Int = SyncBundle.currentFormat
    var app: String = "Pistachio"
    var householdID: HouseholdID
    var senderMemberID: MemberID
    var senderName: String
    var sentAt: Date
    var snapshot: LedgerSnapshot

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> SyncBundle {
        do {
            return try JSONDecoder().decode(SyncBundle.self, from: data)
        } catch {
            throw SyncError.unreadable
        }
    }
}

enum SyncError: LocalizedError, Equatable {
    case unreadable
    case wrongHousehold(expected: HouseholdID, got: HouseholdID)
    case newerFormat(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "This file isn't a household sync file, or it is damaged."
        case let .wrongHousehold(expected, got):
            return "This sync is for household \(got), but this phone belongs to \(expected). Only members of the same household can sync."
        case let .newerFormat(v):
            return "This sync was made by a newer version of the app (format \(v)). Update the app on this phone and try again."
        }
    }
}

struct ChangeCount: Equatable {
    var added = 0
    var updated = 0
    var deleted = 0
    var total: Int { added + updated + deleted }
}

struct SyncPreview {
    var bundle: SyncBundle
    var merged: LedgerSnapshot
    var expenses = ChangeCount()
    var settlements = ChangeCount()
    var budgets = ChangeCount()
    var insights = ChangeCount()
    var accounts = ChangeCount()
    var goals = ChangeCount()
    var newMembers: [Member] = []
    var householdSettingsChanged = false

    var totalChanges: Int {
        expenses.total + settlements.total + budgets.total + insights.total + accounts.total + goals.total + newMembers.count
            + (householdSettingsChanged ? 1 : 0)
    }
    var isEmpty: Bool { totalChanges == 0 }
}

enum SyncEngine {
    /// Validates an incoming bundle and computes the merged ledger without touching storage.
    /// The caller shows the preview and only persists `merged` once the user accepts.
    static func preview(local: LedgerSnapshot, incoming bundle: SyncBundle) throws -> SyncPreview {
        guard bundle.format <= SyncBundle.currentFormat else { throw SyncError.newerFormat(bundle.format) }
        guard bundle.householdID == local.household.id, bundle.snapshot.household.id == local.household.id else {
            throw SyncError.wrongHousehold(expected: local.household.id, got: bundle.householdID)
        }
        let remote = bundle.snapshot
        var preview = SyncPreview(bundle: bundle, merged: local)

        let (household, newMembers, settingsChanged) = mergeHousehold(local.household, remote.household)
        preview.merged.household = household
        preview.newMembers = newMembers
        preview.householdSettingsChanged = settingsChanged

        (preview.merged.expenses, preview.expenses) = merge(local.expenses, remote.expenses)
        (preview.merged.budgets, preview.budgets) = merge(local.budgets, remote.budgets)
        (preview.merged.insights, preview.insights) = merge(local.insights, remote.insights)
        (preview.merged.accounts, preview.accounts) = merge(local.accounts, remote.accounts)
        (preview.merged.goals, preview.goals) = merge(local.goals, remote.goals)
        (preview.merged.settlements, preview.settlements) = merge(local.settlements, remote.settlements) { winner, loser in
            // Confirmations are a grow-only set: a confirmation made on either phone is never lost,
            // even if the other phone edited the note or method afterwards.
            var w = winner
            for (member, date) in loser.confirmations where w.confirmations[member] == nil {
                w.confirmations[member] = date
            }
            return w
        }
        return preview
    }

    /// Last-writer-wins merge keyed by record id. Tombstones are ordinary records, so a delete
    /// beats an older edit and an edit made after a delete brings the record back.
    static func merge<T: SyncRecord & Equatable>(
        _ local: [T],
        _ remote: [T],
        combine: ((_ winner: T, _ loser: T) -> T)? = nil
    ) -> ([T], ChangeCount) {
        var byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.isNewer(than: b) ? a : b })
        var order = local.map(\.id)
        var count = ChangeCount()

        for incoming in remote {
            guard let existing = byID[incoming.id] else {
                byID[incoming.id] = incoming
                order.append(incoming.id)
                if !incoming.isDeleted { count.added += 1 }
                continue
            }
            let incomingWins = incoming.isNewer(than: existing)
            var result = incomingWins ? incoming : existing
            if let combine {
                result = incomingWins ? combine(incoming, existing) : combine(existing, incoming)
            }
            guard result != existing else { continue }
            byID[incoming.id] = result
            if result.isDeleted && !existing.isDeleted {
                count.deleted += 1
            } else if !result.isDeleted && existing.isDeleted {
                count.added += 1
            } else if !result.isDeleted {
                count.updated += 1
            }
        }
        var seen = Set<UUID>()
        let merged = order.compactMap { id -> T? in
            guard seen.insert(id).inserted else { return nil }
            return byID[id]
        }
        return (merged, count)
    }

    static func mergeHousehold(_ local: Household, _ remote: Household) -> (Household, [Member], Bool) {
        var result = local
        let remoteWins = remote.updatedAt != local.updatedAt
            ? remote.updatedAt > local.updatedAt
            : remote.updatedBy > local.updatedBy
        var settingsChanged = false
        if remoteWins {
            settingsChanged = remote.name != local.name || remote.currency != local.currency
                || remote.region != local.region || remote.defaultSplit != local.defaultSplit
            result.name = remote.name
            result.currency = remote.currency
            result.region = remote.region
            result.defaultSplit = remote.defaultSplit
            result.updatedAt = remote.updatedAt
            result.updatedBy = remote.updatedBy
        }

        var newMembers: [Member] = []
        for member in remote.members {
            if let i = result.members.firstIndex(where: { $0.id == member.id }) {
                if member.updatedAt > result.members[i].updatedAt { result.members[i] = member }
            } else {
                result.members.append(member)
                newMembers.append(member)
            }
        }
        result.members.sort { $0.joinedAt != $1.joinedAt ? $0.joinedAt < $1.joinedAt : $0.id < $1.id }
        return (result, newMembers, settingsChanged)
    }
}
