import MboxCore
import SwiftUI

// Settings › About: version, build, author, source code, formats.

/// The app's icon, name and version, as in System Settings › General › About.
struct AboutSettings: View {
    let info = Bundle.main.infoDictionary ?? [:]
    static let author = URL(string: "https://github.com/thomasporro")!
    static let repo = URL(string: "https://github.com/thomasporro/mbox-viewer")!
    @State private var stars: Int?

    /// The repo's star count from GitHub's public API; nil while the repo is private or offline.
    static func fetchStars() async -> Int? {
        guard let api = URL(string: "https://api.github.com/repos/thomasporro/mbox-viewer"),
              let (data, response) = try? await URLSession.shared.data(from: api),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["stargazers_count"] as? Int
    }

    /// "2026-12-08 · 596a789" from build.sh; a development build has neither.
    var build: String {
        let parts = [info["MBVBuildDate"], info["MBVCommit"]].compactMap { $0 as? String }
        return parts.isEmpty ? String(localized: "Development build") : parts.joined(separator: " · ")
    }

    /// "Version 1.1 (2)", or without the build when the bundle has none.
    var version: String {
        let short = info["CFBundleShortVersionString"] as? String ?? "–"
        return (info["CFBundleVersion"] as? String).map { String(localized: "Version \(short) (\($0))") } ?? String(localized: "Version \(short)")
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: Space.sm) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)   // grid: ok app icon
                        .accessibilityHidden(true)
                    Text("Mboxer").font(.title2.bold())
                    Text(version).font(.callout).foregroundStyle(.secondary)
                    if let c = info["NSHumanReadableCopyright"] as? String {
                        Text(c).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.md)
                .settingHighlight("version")
            }
            Section {
                // build.sh stamps the date and commit; a development build has neither
                LabeledContent("Build", value: build)
                    .settingHighlight("build")
                LabeledContent("Made by") { Link("Thomas Porro", destination: Self.author).help(Self.author.absoluteString) }
                    .settingHighlight("creator")
                LabeledContent("Source code") {
                    HStack(spacing: Space.sm) {
                        if let stars {
                            Label("\(stars)", systemImage: "star.fill").imageScale(.small)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(String(inflecting: "^[\(stars) star](inflect: true) on GitHub"))
                        }
                        Link("GitHub", destination: Self.repo).help(Self.repo.absoluteString)
                    }
                }
                .settingHighlight("repo")
                LabeledContent("Runs on", value: "macOS 14 or later · Apple Intelligence features on macOS 26")
                LabeledContent("Reads", value: "mbox, Gmail Takeout, Apple Mail, Thunderbird")
                    .settingHighlight("formats")
            } footer: {
                Text("Mboxer only reads your mailboxes; it never changes or moves them. This page asks GitHub for the star count.").settingsFooter()
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
        .task { stars = Snapshot.dir != nil ? 128 : await Self.fetchStars() }   // snapshots stay offline
    }
}
