import XCTest
@testable import PistachioCore

final class SyncEngineTests: XCTestCase {
    func testNewRecordsFromOtherPhoneAreAdded() throws {
        let local = LedgerSnapshot(household: Fixture.household(), expenses: [Fixture.expense(100)])
        let remote = LedgerSnapshot(household: Fixture.household(), expenses: [Fixture.expense(40, paidBy: Fixture.b, by: Fixture.b)])

        let preview = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote))

        XCTAssertEqual(preview.expenses.added, 1)
        XCTAssertEqual(preview.merged.expenses.count, 2)
    }

    func testNewerEditWins() throws {
        let id = UUID()
        let local = LedgerSnapshot(household: Fixture.household(), expenses: [Fixture.expense(100, id: id)])
        let remote = LedgerSnapshot(household: Fixture.household(), expenses: [
            Fixture.expense(120, updatedAt: Fixture.t0.addingTimeInterval(10), by: Fixture.b, id: id),
        ])

        let preview = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote))

        XCTAssertEqual(preview.expenses.updated, 1)
        XCTAssertEqual(preview.merged.expenses.first?.amount, 120)
    }

    func testOlderEditIsIgnored() throws {
        let id = UUID()
        let local = LedgerSnapshot(household: Fixture.household(), expenses: [
            Fixture.expense(150, updatedAt: Fixture.t0.addingTimeInterval(100), id: id),
        ])
        let remote = LedgerSnapshot(household: Fixture.household(), expenses: [
            Fixture.expense(120, updatedAt: Fixture.t0.addingTimeInterval(10), by: Fixture.b, id: id),
        ])

        let preview = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote))

        XCTAssertTrue(preview.isEmpty)
        XCTAssertEqual(preview.merged.expenses.first?.amount, 150)
    }

    func testDeletionTravelsAsTombstone() throws {
        let id = UUID()
        let local = LedgerSnapshot(household: Fixture.household(), expenses: [Fixture.expense(100, id: id)])
        let remote = LedgerSnapshot(household: Fixture.household(), expenses: [
            Fixture.expense(100, updatedAt: Fixture.t0.addingTimeInterval(5), by: Fixture.b, id: id, deleted: true),
        ])

        let preview = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote))

        XCTAssertEqual(preview.expenses.deleted, 1)
        XCTAssertEqual(preview.merged.expenses.first?.isDeleted, true)
    }

    func testSyncIsIdempotentAndSymmetric() throws {
        let shared = UUID()
        let a = LedgerSnapshot(household: Fixture.household(), expenses: [
            Fixture.expense(10, id: shared), Fixture.expense(20),
        ])
        let b = LedgerSnapshot(household: Fixture.household(), expenses: [
            Fixture.expense(11, updatedAt: Fixture.t0.addingTimeInterval(1), by: Fixture.b, id: shared),
            Fixture.expense(30, by: Fixture.b),
        ])

        let aAfter = try SyncEngine.preview(local: a, incoming: Fixture.bundle(b)).merged
        let bAfter = try SyncEngine.preview(local: b, incoming: Fixture.bundle(a, from: Fixture.a)).merged
        XCTAssertEqual(Set(aAfter.expenses), Set(bAfter.expenses))

        let again = try SyncEngine.preview(local: aAfter, incoming: Fixture.bundle(b))
        XCTAssertTrue(again.isEmpty)
    }

    func testSettlementConfirmationsAreNeverLost() throws {
        let id = UUID()
        // A created and confirmed, then later edited the note. B confirmed on their phone
        // from the original version.
        var aVersion = Fixture.settlement(from: Fixture.b, to: Fixture.a, amount: 50, month: "2026-05",
                                          confirmedBy: [Fixture.a], id: id, updatedAt: Fixture.t0.addingTimeInterval(20))
        aVersion.note = "edited"
        let bVersion = Fixture.settlement(from: Fixture.b, to: Fixture.a, amount: 50, month: "2026-05",
                                          confirmedBy: [Fixture.a, Fixture.b], id: id,
                                          updatedAt: Fixture.t0.addingTimeInterval(10), by: Fixture.b)
        let local = LedgerSnapshot(household: Fixture.household(), settlements: [aVersion])
        let remote = LedgerSnapshot(household: Fixture.household(), settlements: [bVersion])

        let merged = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote)).merged.settlements[0]

        XCTAssertEqual(merged.note, "edited")
        XCTAssertTrue(merged.isConfirmed)
    }

    func testRejectsOtherHousehold() {
        let local = LedgerSnapshot(household: Fixture.household())
        var otherHousehold = Fixture.household()
        otherHousehold.id = "HH-OTHER1"
        let bundle = SyncBundle(householdID: "HH-OTHER1", senderMemberID: Fixture.b, senderName: "X",
                                sentAt: Fixture.t0, snapshot: LedgerSnapshot(household: otherHousehold))

        XCTAssertThrowsError(try SyncEngine.preview(local: local, incoming: bundle)) { error in
            XCTAssertEqual(error as? SyncError, .wrongHousehold(expected: Fixture.householdID, got: "HH-OTHER1"))
        }
    }

    func testJoiningPhoneAdoptsHouseholdSettingsAndMembers() throws {
        // The joining phone only knows itself and has the oldest possible settings stamp.
        let joiner = Member(id: "member-c", name: "New", emoji: "⭐️", joinedAt: Fixture.t0.addingTimeInterval(500),
                            updatedAt: Fixture.t0.addingTimeInterval(500))
        let stub = Household(id: Fixture.householdID, name: "My household", currency: "USD", region: "",
                             members: [joiner], defaultSplit: [:], updatedAt: .distantPast, updatedBy: "")
        let preview = try SyncEngine.preview(local: LedgerSnapshot(household: stub),
                                             incoming: Fixture.bundle(LedgerSnapshot(household: Fixture.household())))

        XCTAssertEqual(preview.merged.household.name, "Home")
        XCTAssertEqual(preview.merged.household.currency, "AED")
        XCTAssertEqual(preview.merged.household.members.map(\.id), [Fixture.a, Fixture.b, "member-c"])
        XCTAssertEqual(preview.newMembers.count, 2)

        // And the existing phone learns about the new member on the way back.
        let back = try SyncEngine.preview(local: LedgerSnapshot(household: Fixture.household()),
                                          incoming: Fixture.bundle(LedgerSnapshot(household: stub), from: "member-c"))
        XCTAssertEqual(back.newMembers.map(\.id), ["member-c"])
        XCTAssertEqual(back.merged.household.name, "Home")
    }

    func testBundleRoundTripsThroughJSON() throws {
        let snap = LedgerSnapshot(household: Fixture.household(), expenses: [Fixture.expense(Decimal(string: "12.34")!)])
        let decoded = try SyncBundle.decode(try Fixture.bundle(snap).encoded())
        XCTAssertEqual(decoded.snapshot, snap)
    }
}
