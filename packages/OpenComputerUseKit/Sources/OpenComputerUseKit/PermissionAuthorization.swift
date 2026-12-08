import Foundation
import Security

/// Why a permission cannot be used right now, phrased so the caller can tell
/// "never authorized" apart from "authorized, but for a different build".
public enum PermissionAuthorizationState: String, Sendable, Equatable {
    /// The running process can use the permission right now.
    case granted
    /// No usable authorization is registered; the user has to authorize this build.
    case missing
    /// TCC still holds an authorization, but it was written for a different
    /// signing identity than the one this build runs under: a changed Team ID,
    /// a re-signed or ad-hoc rebuild, or an update shipped by a different
    /// signer. The switch stays on in System Settings and the request still
    /// fails, so toggling it or relaunching cannot help. The stale record has
    /// to be reset and the current build authorized again.
    case staleSignature
}

/// The parts of a code signature that decide whether an existing TCC
/// authorization still applies to this binary.
public struct PermissionIdentity: Sendable, Equatable, Codable {
    public let identifier: String
    public let teamIdentifier: String?
    /// Text form of the designated requirement. This is what tccd stores with
    /// an authorization, and it is the value that stops matching when the
    /// signing identity changes.
    public let designatedRequirement: String?

    public init(identifier: String, teamIdentifier: String?, designatedRequirement: String?) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.designatedRequirement = designatedRequirement
    }

    /// Reads the signing identity of the running executable. Returns nil for
    /// binaries without readable signing information, so callers fall back to
    /// the plain runtime check instead of guessing.
    public static func current() -> PermissionIdentity? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return nil
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }

        var signingInformation: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInformation) == errSecSuccess,
              let information = signingInformation as? [String: Any]
        else {
            return nil
        }

        guard let identifier = information[kSecCodeInfoIdentifier as String] as? String else {
            return nil
        }

        let teamIdentifier = information[kSecCodeInfoTeamIdentifier as String] as? String

        var designatedRequirement: SecRequirement?
        let requirementText = SecCodeCopyDesignatedRequirement(staticCode, [], &designatedRequirement) == errSecSuccess
            ? designatedRequirement.flatMap(designatedRequirementText)
            : nil

        return PermissionIdentity(
            identifier: identifier,
            teamIdentifier: teamIdentifier,
            designatedRequirement: requirementText
        )
    }

    /// Compares the two fields that make an existing authorization stop
    /// applying. The designated requirement wins when both sides carry one,
    /// because it already encodes identifier, anchor and Team ID.
    public func conflicts(with other: PermissionIdentity) -> Bool {
        if let designatedRequirement, let otherRequirement = other.designatedRequirement {
            return designatedRequirement != otherRequirement
        }

        return identifier != other.identifier || teamIdentifier != other.teamIdentifier
    }

    private static func designatedRequirementText(_ requirement: SecRequirement) -> String? {
        var text: CFString?
        guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else {
            return nil
        }

        return text as String
    }
}

/// Records the signing identity that was last observed with a working
/// authorization, so a later run can tell a revoked permission (same build)
/// from an authorization that no longer matches the build (different signing
/// identity). It is a plain JSON file next to the app's other state; nothing
/// here reads or writes the TCC database.
public struct PermissionIdentityLedger: Sendable {
    public static let storageDirectoryName = "CherryComputerUse"
    public static let storageFileName = "permission-identities.json"

    private let fileURL: URL?

    public init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    public static func standard() -> PermissionIdentityLedger {
        PermissionIdentityLedger(fileURL: standardFileURL())
    }

    public static func standardFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }

        return base
            .appendingPathComponent(storageDirectoryName, isDirectory: true)
            .appendingPathComponent(storageFileName, isDirectory: false)
    }

    /// The identity recorded while this client last had a working authorization.
    public func recordedIdentity(for client: String) -> PermissionIdentity? {
        load()[client]
    }

    /// Stores `identity` as the working identity for `client`. No-op when the
    /// value is already current, so callers can record on every observation.
    public func record(_ identity: PermissionIdentity, for client: String) {
        var entries = load()
        guard entries[client] != identity else {
            return
        }

        entries[client] = identity
        save(entries)
    }

    /// Forgets the recorded identity. Call after resetting a stale TCC record,
    /// otherwise a cancelled re-authorization keeps reporting `staleSignature`.
    public func clear(client: String) {
        var entries = load()
        guard entries.removeValue(forKey: client) != nil else {
            return
        }

        save(entries)
    }

    private func load() -> [String: PermissionIdentity] {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let entries = try? JSONDecoder().decode([String: PermissionIdentity].self, from: data)
        else {
            return [:]
        }

        return entries
    }

    private func save(_ entries: [String: PermissionIdentity]) {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else {
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // A ledger we cannot persist only costs diagnostics precision.
        }
    }
}

/// Resolves the state a caller should present for one permission.
///
/// `runtimeGranted` is the live preflight answer, which is the authoritative
/// one whenever it is true. When it is false, a recorded identity that no
/// longer matches the running binary means the system still holds an
/// authorization this build cannot use.
public func permissionAuthorizationState(
    runtimeGranted: Bool,
    recordedIdentity: PermissionIdentity?,
    currentIdentity: PermissionIdentity?
) -> PermissionAuthorizationState {
    if runtimeGranted {
        return .granted
    }

    guard let recordedIdentity, let currentIdentity else {
        return .missing
    }

    return recordedIdentity.conflicts(with: currentIdentity) ? .staleSignature : .missing
}
