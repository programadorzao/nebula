import Foundation
import AppKit

enum SystemSettings {
    /// macOS 27.3 dropped the direct link to Full Disk Access
    /// (release notes, 194595765) and named no replacement.
    static var hasFullDiskAccessLink: Bool {
        !ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    /// What to tell the user next to the button, since from 27.3 on it can
    /// only open Privacy & Security, not the exact list.
    static var fullDiskAccessSteps: String {
        hasFullDiskAccessLink
            ? L("Ligue o Nebula na lista que abrir.")
            : L("Nos Ajustes, vá em Privacidade e Segurança e procure Acesso Total ao Disco.")
    }

    /// Opens Settings → Privacy & Security → Full Disk Access (or as close
    /// to it as this macOS allows).
    static func openFullDiskAccess() {
        let link = "x-apple.systempreferences:com.apple.preference.security" + (hasFullDiskAccessLink ? "?Privacy_AllFiles" : "")
        if let url = URL(string: link), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    /// Opens Settings → Privacy & Security → Accessibility.
    static func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Runs a fixed, hardcoded shell command and captures its output.
/// Every call site in this app passes a literal command string — never user
/// input — so there is no injection surface.
enum ShellRunner {
    struct Result {
        let exitCode: Int32
        let output: String
    }

    @discardableResult
    static func run(_ launchPath: String, _ arguments: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return Result(exitCode: -1, output: error.localizedDescription)
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return Result(exitCode: process.terminationStatus, output: text)
    }

    /// Runs a command that needs administrator approval, using the standard
    /// macOS `osascript ... with administrator privileges` prompt. macOS shows
    /// its own native password dialog; this app never reads or stores the password.
    @discardableResult
    static func runAsAdmin(_ shellCommand: String) -> Result {
        let escaped = shellCommand.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        return run("/usr/bin/osascript", ["-e", script])
    }
}
