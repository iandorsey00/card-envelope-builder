import AppKit
import Foundation
import SwiftUI

struct AppVersion: Comparable {
    private let parts: [Int]

    init?(_ string: String) {
        let components = string.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(components.count),
              components.allSatisfy({ $0.range(of: #"^(0|[1-9][0-9]{0,4})$"#, options: .regularExpression) != nil }) else { return nil }
        parts = components.compactMap { Int($0) } + (components.count == 2 ? [0] : [])
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct AppRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let size: Int
        let state: String
        let browser_download_url: String
        let digest: String?
    }

    static let repository = "iandorsey00/card-envelope-builder"
    static let latest = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    let tag_name: String
    let prerelease: Bool
    let draft: Bool
    let body: String?
    let assets: [Asset]

    var availableVersion: String { String(tag_name.dropFirst()) }

    func archive() throws -> Asset {
        guard !draft, !prerelease, tag_name.hasPrefix("v"),
              availableVersion.split(separator: ".").count == 3, AppVersion(availableVersion) != nil else {
            throw UpdateIssue("GitHub did not return a stable release.")
        }
        let name = "Card-Envelope-Builder-\(availableVersion)-macOS.zip"
        let matches = assets.filter { $0.name == name }
        let base = "https://github.com/\(Self.repository)/releases/download/\(tag_name)/"
        guard matches.count == 1, let asset = matches.first, asset.state == "uploaded",
              (1...104_857_600).contains(asset.size), asset.browser_download_url == base + name else {
            throw UpdateIssue("The official release has no valid macOS download.")
        }
        let checksums = assets.filter { $0.name == "SHA256SUMS.txt" }
        let hasManifest = checksums.count == 1 && checksums.contains {
            $0.state == "uploaded" && (1...32_768).contains($0.size)
                && $0.browser_download_url == base + "SHA256SUMS.txt"
        }
        let hasDigest = asset.digest?.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil
        guard hasManifest || hasDigest else { throw UpdateIssue("The download has no published checksum.") }
        return asset
    }

    static func load() async throws -> Self {
        var request = URLRequest(url: latest, timeoutInterval: 25)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == latest.host, data.count <= 1_048_576 else {
            throw UpdateIssue("The official GitHub release could not be checked.")
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

private struct UpdateIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class AppUpdate: ObservableObject {
    @Published private(set) var checking = false

    func check() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            defer { checking = false }
            do {
                let release = try await AppRelease.load()
                try show(release)
            } catch let issue as UpdateIssue {
                alert("Couldn’t check for updates", issue.localizedDescription)
            } catch {
                alert("Couldn’t check for updates", "Try again when you can connect to GitHub.")
            }
        }
    }

    private func show(_ release: AppRelease) throws {
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let current = AppVersion(installed), let available = AppVersion(release.availableVersion) else {
            throw UpdateIssue("The app or release version could not be read.")
        }
        let archive = try release.archive()
        guard available > current else {
            alert("You’re up to date", "Card & Envelope Builder \(installed) is installed.")
            return
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(archive.size), countStyle: .file)
        let dialog = NSAlert()
        dialog.messageText = "Card & Envelope Builder \(release.availableVersion) is available"
        dialog.informativeText = """
        Installed version \(installed) · Download \(size)

        Save your open documents before updating. The app will quit and reopen after installation.

        The update comes from the official GitHub repository over HTTPS. Checksums and the ad hoc code signature verify integrity. Publisher identity requires a Developer ID signature.
        """
        let notes = NSTextView()
        let releaseNotes = release.body ?? ""
        notes.string = String((releaseNotes.isEmpty ? "No release notes were provided." : releaseNotes).prefix(16_000))
        notes.font = .systemFont(ofSize: NSFont.systemFontSize)
        notes.isEditable = false
        notes.setAccessibilityLabel("Release notes")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 155))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = notes
        notes.frame = NSRect(origin: .zero, size: scroll.contentSize)
        notes.autoresizingMask = [.width]
        dialog.accessoryView = scroll
        dialog.addButton(withTitle: "Update Now…")
        dialog.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        try confirmAndStart(tag: release.tag_name)
    }

    private func confirmAndStart(tag: String) throws {
        let documents = NSDocumentController.shared.documents
        guard !documents.contains(where: { $0.isDocumentEdited || $0.hasUnautosavedChanges }) else {
            alert("Save your documents first", "Save or close your unsaved documents, then check for updates again.")
            return
        }
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
              let script = Bundle.main.url(forResource: "update-app", withExtension: "sh") else {
            throw UpdateIssue("Move the app into an Applications folder you can write to, then try again.")
        }
        let confirm = NSAlert()
        confirm.messageText = "Quit and update?"
        confirm.informativeText = "The updater will keep a rollback copy of this version and reopen the app when it finishes."
        confirm.addButton(withTitle: "Quit and Update")
        confirm.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        let helper = FileManager.default.temporaryDirectory.appendingPathComponent("card-envelope-update-\(UUID()).sh")
        do {
            try FileManager.default.copyItem(at: script, to: helper)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [helper.path, "--app", app.path, "--release", tag, "--wait-pid",
                                 String(ProcessInfo.processInfo.processIdentifier), "--relaunch", "--temporary-helper"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: helper)
            throw UpdateIssue("The verified updater could not be started.")
        }
        NSApp.terminate(nil)
    }

    private func alert(_ title: String, _ message: String) {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = message
        dialog.runModal()
    }
}
