import AppKit
import Foundation
import KeynoteCompanionCore
import OSAKit

/// Talks to Keynote and PowerPoint through AppleScript, off the main thread.
final class PresentationBridge {
    struct ScriptError: Error, LocalizedError {
        var app: PresentationApp
        var number: Int
        var message: String
        var errorDescription: String? {
            switch number {
            case -1743:
                return "Not allowed to control \(app.displayName). Turn it on in System Settings > Privacy & Security > Automation."
            case -600:
                return "\(app.displayName) is not running."
            default:
                return "\(app.displayName): \(message) (\(number))"
            }
        }
    }

    /// One per app: its own serial queue and its own AppleScript instance. An app that is slow to
    /// answer (starting up, showing a dialog, waiting on the macOS Automation prompt) then holds
    /// up only itself, never the reading and control of the other app.
    private final class Channel {
        let app: PresentationApp
        let queue: DispatchQueue
        // Both used only on `queue`. NSAppleScript is main-thread only and cannot run two scripts
        // at once; OSAKit lets each channel have an AppleScript instance of its own.
        private lazy var language = OSALanguage(forName: "AppleScript").map { OSALanguageInstance(language: $0) }
        private lazy var readScript = script(PresentationBridge.readSource(app))

        init(_ app: PresentationApp) {
            self.app = app
            queue = DispatchQueue(
                label: "com.horinetech.keynote-companion.bridge.\(app.rawValue)", qos: .userInitiated)
        }

        private func script(_ source: String) -> OSAScript {
            OSAScript(source: source, from: nil, languageInstance: language, using: [])
        }

        func read() -> Result<NSAppleEventDescriptor, Error> { run(readScript) }
        func run(source: String) -> Result<NSAppleEventDescriptor, Error> { run(script(source)) }

        private func run(_ script: OSAScript) -> Result<NSAppleEventDescriptor, Error> {
            // Without an instance of its own a script would run on the shared one, on two queues.
            guard language != nil else {
                return .failure(ScriptError(app: app, number: 0, message: "AppleScript is not available"))
            }
            var info: NSDictionary?
            let output = script.executeAndReturnError(&info)
            // A script that returns nothing has succeeded too.
            if info == nil { return .success(output ?? .null()) }
            return .failure(
                ScriptError(
                    app: app,
                    number: info?[OSAScriptErrorNumberKey] as? Int ?? 0,
                    message: info?[OSAScriptErrorMessageKey] as? String ?? "AppleScript error"))
        }
    }

    private let channels = Dictionary(uniqueKeysWithValues: PresentationApp.allCases.map { ($0, Channel($0)) })

    /// Open and past its launch: an app that is still starting cannot answer yet.
    static func isRunning(_ app: PresentationApp) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .contains { $0.isFinishedLaunching }
    }

    /// Reads `app`. An app that is not running reads as not running. Calls back on the main queue.
    func read(_ app: PresentationApp, completion: @escaping (Result<KeynoteSnapshot, Error>) -> Void) {
        guard let channel = channels[app] else { return }
        channel.queue.async {
            let result: Result<KeynoteSnapshot, Error>
            // Check first, so polling never launches the app.
            if Self.isRunning(app) {
                result = channel.read().map { list in
                    KeynoteSnapshot(
                        app: app,
                        keynoteRunning: true,
                        playing: list.atIndex(1)?.booleanValue ?? false,
                        document: list.atIndex(2)?.stringValue ?? "",
                        slide: Int(list.atIndex(3)?.int32Value ?? 0),
                        slideCount: Int(list.atIndex(4)?.int32Value ?? 0),
                        notes: list.atIndex(5)?.stringValue ?? "")
                }
            } else {
                result = .success(KeynoteSnapshot(app: app))
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Runs a slide-control command against `app`. Calls back on the main queue.
    func perform(
        _ command: Command, on app: PresentationApp, completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard let channel = channels[app] else { return }
        channel.queue.async {
            let result: Result<Void, Error>
            if let source = Self.source(for: command, app: app) {
                if Self.isRunning(app) {
                    result = channel.run(source: source).map { _ in () }
                } else {
                    result = .failure(ScriptError(app: app, number: -600, message: "Not running"))
                }
            } else {
                result = .success(())
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - Scripts

    /// Every read script returns {playing, document name, slide number, slide count, presenter notes}.
    static func readSource(_ app: PresentationApp) -> String {
        switch app {
        case .keynote: return KeynoteScripts.read
        case .powerpoint: return PowerPointScripts.read
        }
    }

    static func source(for command: Command, app: PresentationApp) -> String? {
        switch app {
        case .keynote: return KeynoteScripts.source(for: command)
        case .powerpoint: return PowerPointScripts.source(for: command)
        }
    }
}
