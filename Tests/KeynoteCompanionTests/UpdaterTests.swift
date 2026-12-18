import XCTest
@testable import KeynoteCompanion

final class UpdaterTests: XCTestCase {
    private let fm = FileManager.default

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(tool) \(arguments)")
    }

    /// A minimal ad-hoc signed app, like a local build. Different executables give different signatures.
    private func makeApp(in folder: URL, version: String, executable: String) throws -> URL {
        let app = folder.appendingPathComponent(Updater.appName)
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.copyItem(atPath: executable, toPath: macOS.appendingPathComponent("KeynoteCompanion").path)
        let info: NSDictionary = [
            "CFBundleExecutable": "KeynoteCompanion",
            "CFBundleIdentifier": "com.horinetech.keynote-companion",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
        ]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }

    /// The check that matters: an app signed by anyone else must never replace the installed one.
    func testRefusesANewerAppWithADifferentSignature() throws {
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        let installed = try makeApp(
            in: tmp.appendingPathComponent("installed"), version: "0.0.1", executable: "/usr/bin/true")
        let other = try makeApp(
            in: tmp.appendingPathComponent("other"), version: "9.9.9", executable: "/usr/bin/false")
        let zip = tmp.appendingPathComponent("update.zip")
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", other.path, zip.path)

        XCTAssertThrowsError(try Updater.replace(installed, withAppInZipAt: zip)) { error in
            XCTAssertTrue(error.localizedDescription.contains("not signed by the same developer"), "\(error)")
        }
        XCTAssertEqual(Updater.version(of: installed), "0.0.1")
    }

    func testRefusesTheSameAppAgain() throws {
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        let installed = try makeApp(
            in: tmp.appendingPathComponent("installed"), version: "0.0.1", executable: "/usr/bin/true")
        let zip = tmp.appendingPathComponent("update.zip")
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", installed.path, zip.path)

        XCTAssertThrowsError(try Updater.replace(installed, withAppInZipAt: zip)) { error in
            XCTAssertTrue(error.localizedDescription.contains("not newer"), "\(error)")
        }
    }

    func testSaysToMoveAnAppThatMacOSRunsFromAReadOnlyCopy() throws {
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        let installed = try makeApp(
            in: tmp.appendingPathComponent("AppTranslocation/ABC/d"), version: "0.0.1", executable: "/usr/bin/true")

        XCTAssertThrowsError(try Updater.replace(installed, withAppInZipAt: tmp.appendingPathComponent("update.zip"))) {
            error in
            XCTAssertTrue(error.localizedDescription.contains("Applications folder"), "\(error)")
        }
    }

    func testRefusesSomethingThatIsNotAZip() throws {
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        let installed = try makeApp(
            in: tmp.appendingPathComponent("installed"), version: "0.0.1", executable: "/usr/bin/true")
        let junk = tmp.appendingPathComponent("update.zip")
        try Data("<html>Not Found</html>".utf8).write(to: junk)

        XCTAssertThrowsError(try Updater.replace(installed, withAppInZipAt: junk))
        XCTAssertEqual(Updater.version(of: installed), "0.0.1")
    }
}
