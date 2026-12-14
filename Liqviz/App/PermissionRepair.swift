import AppKit
import Security

/// macOS ties Screen and Audio Recording approval to the app's code signature. Liqviz is signed ad hoc, so each
/// update has a new signature: the old approval silently stops applying while its toggle still shows as on.
/// Once per build, if Screen Recording does not work, clear Liqviz's stale entries so macOS asks again.
enum PermissionRepair {
    private static let checkedKey = "permissionsCheckedBuild"
    /// This launch cleared stale entries: Permissions explains why Liqviz must be switched on again.
    private(set) static var didRepair = false

    /// Call before the audio helper starts. Returns true when it cleared stale entries (show Permissions then).
    static func runIfNeeded() -> Bool {
        let defaults = UserDefaults.standard
        guard let build = signatureID(), defaults.string(forKey: checkedKey) != build else { return false }
        defaults.set(build, forKey: checkedKey)   // once per build: declining never turns into a loop
        // First install has nothing stale (Welcome handles it); a working capture means the approval still applies.
        guard defaults.bool(forKey: "welcomed"), !CGPreflightScreenCaptureAccess(),
              let bundleID = Bundle.main.bundleIdentifier else { return false }
        for service in ["ScreenCapture", "AudioCapture"] {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", service, bundleID]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            do { try reset.run(); reset.waitUntilExit() } catch { NSLog("PermissionRepair: \(error)") }
        }
        // macOS may not show its Screen Recording prompt after an entry is removed (until a restart), so open the
        // list directly; the audio prompt still appears when the helper starts.
        _ = CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        didRepair = true
        return true
    }

    /// The code directory hash: it changes exactly when macOS treats the app as a different one.
    private static func signatureID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess,
              let unique = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        return unique.map { String(format: "%02x", $0) }.joined()
    }
}
