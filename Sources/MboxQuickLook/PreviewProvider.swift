import Foundation
import MboxCore
import QuickLookUI
import UniformTypeIdentifiers

/// Space on an .mbox file in Finder: name, source, size, count, date range and the newest ten emails.
@objc(PreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let s = try MailboxSummary.make(opened: request.fileURL, indexDir: Self.indexDir)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 680, height: 520)) { _ in Data(Self.html(s).utf8) }
    }

    /// The app's index folder in the real home: inside the sandbox, Application Support is the extension's container.
    /// The entitlements allow reading it.
    static var indexDir: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/MboxViewer/Indexes", isDirectory: true)
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func html(_ s: MailboxSummary) -> String {
        let day = Date.FormatStyle(date: .abbreviated, time: .omitted)
        var facts = [s.source.subtitle, ByteCountFormatter.string(fromByteCount: Int64(s.bytes), countStyle: .file)]
        if let c = s.count { facts.append(c == 1 ? "1 message" : "\(c.formatted()) messages") }
        let range = s.first.flatMap { a in s.last.map { b in a.formatted(day) + " – " + b.formatted(day) } } ?? ""
        let rows = s.newest.map { m in
            "<tr><td class=from>\(esc(m.sender.isEmpty ? m.from : m.sender))</td><td>\(esc(m.subject.isEmpty ? "(no subject)" : m.subject))</td>"
                + "<td class=date>\(m.date.map { esc($0.formatted(day)) } ?? "")</td></tr>"
        }.joined()
        return """
        <!doctype html><meta charset=utf-8><style>
        :root { color-scheme: light dark; --dim: #6e6e73; --line: #e5e5ea; }
        @media (prefers-color-scheme: dark) { :root { --dim: #98989d; --line: #38383a; } }
        body { font: 13px -apple-system, system-ui; margin: 24px; }
        h1 { font-size: 22px; margin: 0 0 4px; } p { color: var(--dim); margin: 0 0 4px; }
        h2 { font-size: 11px; text-transform: uppercase; letter-spacing: .04em; color: var(--dim); margin: 20px 0 6px; }
        table { width: 100%; border-collapse: collapse; table-layout: fixed; }
        td { padding: 6px 8px 6px 0; border-top: 1px solid var(--line); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .from { width: 30%; font-weight: 600; } .date { width: 22%; text-align: right; color: var(--dim); }
        </style>
        <h1>\(esc(s.name))</h1><p>\(esc(facts.joined(separator: " · ")))</p><p>\(esc(range))</p>
        \(rows.isEmpty ? "<p>No messages.</p>" : "<h2>Newest messages</h2><table>\(rows)</table>")
        """
    }
}
