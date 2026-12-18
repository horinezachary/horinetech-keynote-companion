import AppKit
import Security

/// Installs a downloaded release over the app, on the user's click.
/// Anything doubtful is an error and leaves the installed app as it was.
// shortcut: no delta updates, no rollback copy, no install into folders that need an admin
// password; move to Sparkle if any of those is needed.
enum Updater {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// The bundle's name inside a release zip, as scripts/build-app.sh makes it.
    static let appName = "Keynote Companion.app"

    /// Downloads the zip at `url` and puts the app inside it in place of `bundle`.
    /// Calls back on the main thread, with nil once the new app is in place.
    static func install(from url: URL, replacing bundle: URL, completion: @escaping (Error?) -> Void) {
        URLSession.shared.downloadTask(with: url) { file, response, error in
            var failure = error
            if failure == nil {
                do {
                    guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw Failure("The download failed.")
                    }
                    try replace(bundle, withAppInZipAt: file)
                } catch {
                    failure = error
                }
            }
            DispatchQueue.main.async { completion(failure) }
        }.resume()
    }

    /// Unpacks `zip`, and swaps its app in for `bundle` only if it is a newer version signed by
    /// the same developer.
    static func replace(_ bundle: URL, withAppInZipAt zip: URL) throws {
        let fm = FileManager.default
        // An app opened where it was downloaded runs from a read-only copy that macOS makes
        // (App Translocation). Nothing can be replaced there.
        guard !bundle.path.contains("/AppTranslocation/") else {
            throw Failure("Move Keynote Companion to your Applications folder, then open it again to update.")
        }
        // A scratch folder on the bundle's own volume, so the swap is a rename.
        let work = try fm.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        defer { try? fm.removeItem(at: work) }

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, work.path]
        try ditto.run()
        ditto.waitUntilExit()
        let new = work.appendingPathComponent(appName)
        guard ditto.terminationStatus == 0, fm.fileExists(atPath: new.path) else {
            throw Failure("The download could not be unpacked.")
        }

        // The installed app's designated requirement names its Developer ID team, so only a
        // release signed by that team passes. A local ad-hoc build's requirement is its own
        // hash, which no download matches: such builds cannot update themselves.
        var installed: SecStaticCode?
        var candidate: SecStaticCode?
        var requirement: SecRequirement?
        let strict = SecCSFlags(
            rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &installed) == errSecSuccess, let installed,
              SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(new as CFURL, [], &candidate) == errSecSuccess, let candidate,
              SecStaticCodeCheckValidity(candidate, strict, requirement) == errSecSuccess
        else {
            throw Failure("The download is not signed by the same developer as this app.")
        }

        // Never go sideways or backwards, whatever the release was tagged.
        guard let old = version(of: bundle), let fresh = version(of: new),
              old.compare(fresh, options: .numeric) == .orderedAscending
        else {
            throw Failure("The download is not newer than this app.")
        }

        _ = try fm.replaceItemAt(bundle, withItemAt: new)
    }

    /// Quits, then reopens the app at `bundle`. A helper waits for this process to exit before
    /// opening the new copy, so that copy finds the Companion port free.
    static func relaunch(_ bundle: URL) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; open "$1""#,
            String(ProcessInfo.processInfo.processIdentifier), bundle.path,
        ]
        try helper.run()
        NSApp.terminate(nil)
    }

    static func version(of bundle: URL) -> String? {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String
    }
}
