import AppKit
import KeynoteCompanionCore
import OSAKit
import XCTest

@testable import KeynoteCompanion

final class ScriptTests: XCTestCase {
    private let commands: [Command] = [
        .next, .previous, .first, .last, .goto(3),
        .start(.beginning), .start(.current), .start(.slide(3)), .stop,
    ]

    func testEveryCommandHasAScriptForEachApp() {
        for app in PresentationApp.allCases {
            for command in commands {
                XCTAssertNotNil(PresentationBridge.source(for: command, app: app), "\(app) \(command)")
            }
            XCTAssertNil(PresentationBridge.source(for: .refresh, app: app))
        }
    }

    func testGotoCarriesTheSlideNumber() {
        XCTAssertTrue(PresentationBridge.source(for: .goto(37), app: .powerpoint)?.contains("set n to 37") == true)
    }

    /// Compiles every script against the app's own dictionary, which catches a misspelt term or a
    /// reserved word used as a variable. Nothing is sent to the app. Skipped where the app is not
    /// installed, as on the CI runners.
    func testScriptsCompile() throws {
        for app in PresentationApp.allCases {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil else { continue }
            let sources = [PresentationBridge.readSource(app)]
                + commands.compactMap { PresentationBridge.source(for: $0, app: app) }
            for source in sources {
                var info: NSDictionary?
                let script = OSAScript(source: source, language: OSALanguage(forName: "AppleScript"))
                XCTAssertTrue(script.compileAndReturnError(&info), "\(app): \(info ?? [:])\n\(source)")
            }
        }
    }
}
