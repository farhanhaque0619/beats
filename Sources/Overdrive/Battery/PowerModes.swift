import Foundation

/// Switches Low Power Mode. macOS only lets an administrator change it, so this either asks
/// for the password each time or, if the user chose to, uses a one-line rule that lets
/// administrators run that one command without it.
enum PowerModes {
    /// The rule lives where macOS looks for extra `sudo` rules.
    static let rulePath = "/private/etc/sudoers.d/overdrive-lowpowermode"

    private static let rule = "%admin ALL=(root) NOPASSWD: /usr/bin/pmset -a lowpowermode 0, /usr/bin/pmset -a lowpowermode 1"

    static var skipsPassword: Bool { FileManager.default.fileExists(atPath: rulePath) }

    /// Turns Low Power Mode on or off. Returns false if it was cancelled or failed.
    static func setLowPowerMode(_ on: Bool) -> Bool {
        let value = on ? "1" : "0"
        if skipsPassword, run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "lowpowermode", value]) {
            return true
        }
        return runAsAdministrator(
            "/usr/bin/pmset -a lowpowermode \(value)",
            prompt: "Overdrive wants to turn Low Power Mode \(on ? "on" : "off")."
        )
    }

    /// Installs the rule. The file is checked by `visudo` before it's put in place, so a bad
    /// file can never break `sudo`.
    static func installRule() -> Bool {
        let command = [
            "/bin/mkdir -p /private/etc/sudoers.d",
            "T=$(/usr/bin/mktemp /private/tmp/overdrive.XXXXXX)",
            "/usr/bin/printf '%s\\n' '\(rule)' > \"$T\"",
            "/usr/sbin/visudo -cf \"$T\"",
            "/usr/bin/install -m 0440 -o root -g wheel \"$T\" \(rulePath)",
        ].joined(separator: " && ") + "; S=$?; /bin/rm -f \"$T\"; exit $S"
        return runAsAdministrator(command, prompt: "Overdrive wants to let administrators switch Low Power Mode without a password.")
    }

    static func removeRule() -> Bool {
        runAsAdministrator("/bin/rm -f \(rulePath)", prompt: "Overdrive wants to remove its Low Power Mode rule.")
    }

    private static func runAsAdministrator(_ command: String, prompt: String) -> Bool {
        let script = "do shell script \(quoted(command)) with prompt \(quoted(prompt)) with administrator privileges"
        return run("/usr/bin/osascript", ["-e", script])
    }

    /// An AppleScript string literal.
    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @discardableResult
    private static func run(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
