import ApplicationServices
import Foundation

/// Repairs an authorization that TCC still holds for a different signing
/// identity. Toggling the switch in System Settings cannot fix that state, so
/// the stale record has to be removed before the current build can be
/// authorized again.
public enum PermissionRepair {
    public struct Failure: Error, CustomStringConvertible, Sendable {
        public let message: String

        public init(message: String) {
            self.message = message
        }

        public var description: String { message }
    }

    /// TCC service names accepted by `tccutil reset`.
    static func serviceName(for permission: SystemPermissionKind) -> String {
        switch permission {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "ScreenCapture"
        }
    }

    /// Bundle identifiers to reset for this build: `tccutil` resolves clients by
    /// bundle identifier, so path-keyed records (dev overlay copies) are out of
    /// reach here and are reported back for the caller to surface.
    public static func resettableClients() -> [String] {
        var seen = Set<String>()
        return PermissionSupport.currentPermissionClients()
            .filter { $0.type == 0 }
            .map(\.identifier)
            .filter { seen.insert($0).inserted }
    }

    /// Resets the stale authorization for every client of this build, clears
    /// the recorded identity, and returns the clients that were reset.
    @discardableResult
    public static func resetStaleAuthorization(
        for permission: SystemPermissionKind,
        ledger: PermissionIdentityLedger = .standard(),
        client: String = PermissionSupport.currentClientKey()
    ) throws -> [String] {
        let clients = resettableClients()
        guard !clients.isEmpty else {
            throw Failure(message: "This build has no bundle identifier to reset")
        }

        var resetClients: [String] = []

        for identifier in clients {
            try resetAuthorization(permission: permission, client: identifier)
            resetClients.append(identifier)
        }

        ledger.clear(client: client)
        return resetClients
    }

    /// Asks the system for a fresh prompt so the current build is registered
    /// with its own signing identity.
    public static func requestSystemPrompt(for permission: SystemPermissionKind) {
        switch permission {
        case .accessibility:
            PermissionSupport.requestAccessibilityPrompt()
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
    }

    static func resetAuthorization(permission: SystemPermissionKind, client: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", serviceName(for: permission), client]

        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            throw Failure(message: "Could not run tccutil: \(error.localizedDescription)")
        }

        process.waitUntilExit()

        let data = output.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)

        guard process.terminationStatus == 0 else {
            throw Failure(message: text.isEmpty
                ? "tccutil reset \(serviceName(for: permission)) \(client) failed with status \(process.terminationStatus)"
                : text)
        }
    }
}
