import XCTest
@testable import OpenComputerUseKit

final class PermissionAuthorizationTests: XCTestCase {
    private let oldTeam = PermissionIdentity(
        identifier: "com.cherryai.cherrystudio.computer-use",
        teamIdentifier: "Q24M7JR2C4",
        designatedRequirement: "identifier \"com.cherryai.cherrystudio.computer-use\" and anchor apple generic and certificate leaf[subject.OU] = Q24M7JR2C4"
    )

    private let currentTeam = PermissionIdentity(
        identifier: "com.cherryai.cherrystudio.computer-use",
        teamIdentifier: "87242QY66T",
        designatedRequirement: "identifier \"com.cherryai.cherrystudio.computer-use\" and anchor apple generic and certificate leaf[subject.OU] = \"87242QY66T\""
    )

    func testRuntimeGrantIsAuthoritative() {
        XCTAssertEqual(
            permissionAuthorizationState(runtimeGranted: true, recordedIdentity: oldTeam, currentIdentity: currentTeam),
            .granted
        )
    }

    func testFirstRunWithoutRecordedIdentityIsMissing() {
        XCTAssertEqual(
            permissionAuthorizationState(runtimeGranted: false, recordedIdentity: nil, currentIdentity: currentTeam),
            .missing
        )
    }

    func testUnreadableSignatureFallsBackToMissing() {
        XCTAssertEqual(
            permissionAuthorizationState(runtimeGranted: false, recordedIdentity: currentTeam, currentIdentity: nil),
            .missing
        )
    }

    func testRevokedPermissionOnSameBuildIsMissing() {
        XCTAssertEqual(
            permissionAuthorizationState(runtimeGranted: false, recordedIdentity: currentTeam, currentIdentity: currentTeam),
            .missing
        )
    }

    func testDifferentTeamIdentifierReportsStaleSignature() {
        XCTAssertEqual(
            permissionAuthorizationState(runtimeGranted: false, recordedIdentity: oldTeam, currentIdentity: currentTeam),
            .staleSignature
        )
    }

    func testAdHocRebuildReportsStaleSignature() {
        let firstBuild = PermissionIdentity(
            identifier: "com.cherryai.cherrystudio.computer-use.dev",
            teamIdentifier: nil,
            designatedRequirement: "cdhash H\"aaaa\""
        )
        let secondBuild = PermissionIdentity(
            identifier: "com.cherryai.cherrystudio.computer-use.dev",
            teamIdentifier: nil,
            designatedRequirement: "cdhash H\"bbbb\""
        )

        XCTAssertEqual(
            permissionAuthorizationState(runtimeGranted: false, recordedIdentity: firstBuild, currentIdentity: secondBuild),
            .staleSignature
        )
    }

    func testIdentityWithoutDesignatedRequirementComparesTeamAndIdentifier() {
        let recorded = PermissionIdentity(identifier: "com.example.tool", teamIdentifier: "OLDTEAM", designatedRequirement: nil)
        let running = PermissionIdentity(identifier: "com.example.tool", teamIdentifier: "NEWTEAM", designatedRequirement: nil)
        let renamed = PermissionIdentity(identifier: "com.example.other", teamIdentifier: "NEWTEAM", designatedRequirement: nil)

        XCTAssertTrue(recorded.conflicts(with: running))
        XCTAssertTrue(recorded.conflicts(with: renamed))
        XCTAssertFalse(recorded.conflicts(with: recorded))
    }

    func testLedgerRoundTripAndClear() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("permission-ledger-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent(PermissionIdentityLedger.storageFileName)
        let ledger = PermissionIdentityLedger(fileURL: fileURL)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertNil(ledger.recordedIdentity(for: "client"))

        ledger.record(oldTeam, for: "client")
        XCTAssertEqual(ledger.recordedIdentity(for: "client"), oldTeam)

        ledger.clear(client: "client")
        XCTAssertNil(ledger.recordedIdentity(for: "client"))
    }

    func testDiagnosticsTextReportsStaleSignatureWithoutClaimingGrant() throws {
        let diagnostics = PermissionDiagnostics(
            accessibilityTrusted: true,
            screenCaptureGranted: true,
            accessibilityState: .staleSignature,
            screenCaptureState: .granted
        )

        XCTAssertFalse(diagnostics.accessibilityTrusted)
        XCTAssertTrue(diagnostics.hasStaleAuthorization)
        XCTAssertEqual(diagnostics.missingPermissions, [.accessibility])
        XCTAssertTrue(diagnostics.summary.contains("accessibility=stale-signature"))

        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(try diagnostics.jsonText().utf8)) as? [String: Any]
        )
        XCTAssertEqual(payload["accessibilityState"] as? String, "staleSignature")
        XCTAssertEqual(payload["screenCaptureState"] as? String, "granted")
        XCTAssertEqual(payload["staleSignature"] as? Bool, true)
        XCTAssertEqual(payload["allGranted"] as? Bool, false)
    }

    func testDeniedOrMissingRecordsKeepLegacySemantics() throws {
        let diagnostics = PermissionDiagnostics(accessibilityTrusted: false, screenCaptureGranted: true)
        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(try diagnostics.jsonText().utf8)) as? [String: Any]
        )

        XCTAssertEqual(payload["accessibilityState"] as? String, "missing")
        XCTAssertEqual(payload["screenCaptureState"] as? String, "granted")
        XCTAssertEqual(payload["staleSignature"] as? Bool, false)
    }

    func testRepairResetsBundleIdentifierClientsOnly() {
        // Path-keyed records cannot be reset through tccutil; the repair path must
        // not pretend otherwise.
        let clients = PermissionRepair.resettableClients()
        XCTAssertFalse(clients.isEmpty)
        XCTAssertTrue(clients.allSatisfy { !$0.hasPrefix("/") })
    }
}
