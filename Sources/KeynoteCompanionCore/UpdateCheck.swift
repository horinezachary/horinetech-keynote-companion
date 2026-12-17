import Foundation

/// Finds out whether GitHub has a newer release, and where its download is.
public enum UpdateCheck {
    /// "Latest" on GitHub skips drafts and pre-releases.
    public static let latestReleaseAPI = URL(
        string: "https://api.github.com/repos/horinezachary/horinetech-keynote-companion/releases/latest")!
    /// Where the menu sends the user if an install fails. Fixed here so nothing in a network
    /// response decides what opens.
    public static let releasesPage = URL(
        string: "https://github.com/horinezachary/horinetech-keynote-companion/releases/latest")!

    /// The zip the release workflow attaches for `version`, as `newerVersion` returns it. Built
    /// from the version alone, so nothing else in a network response decides what is downloaded.
    public static func downloadURL(forVersion version: String) -> URL {
        URL(string: "https://github.com/horinezachary/horinetech-keynote-companion/releases/download/"
            + "v\(version)/Keynote-Companion-v\(version).zip")!
    }

    /// The version in GitHub's "latest release" response if it is newer than `current`, else nil.
    /// Nil too for anything that is not a release, such as a rate-limit error.
    public static func newerVersion(inLatestRelease data: Data, than current: String) -> String? {
        struct Release: Decodable { let tag_name: String }
        guard let tag = try? JSONDecoder().decode(Release.self, from: data).tag_name else { return nil }
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        // Tags are our own, but they are shown in the menu: accept only digits and dots.
        guard !latest.isEmpty, latest.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        // Numeric comparison, so that 0.10.0 is newer than 0.9.0.
        return current.compare(latest, options: .numeric) == .orderedAscending ? latest : nil
    }
}
