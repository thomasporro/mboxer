import Foundation
import Testing
@testable import MboxCore

@Test func binaryIndexRoundTrip() throws {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/sample.mbox"))
    let ms = MboxScanner.scan(f.data)
    let st = try IndexStore.stamp(f)
    let d = IndexStore.encode(ms, st)
    #expect(IndexStore.decode(d, st) == ms)
    #expect(IndexStore.decode(d, .init(size: st.size + 1, mtime: st.mtime, head: st.head)) == nil)   // other mailbox
    #expect(IndexStore.decode(d.dropLast(3), st) == nil)                                             // damaged
}

@Test func movedMailboxReusesIndex() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appendingPathComponent("a.mbox"), b = dir.appendingPathComponent("renamed.mbox")
    try Data("From 1@x Tue Sep 01 14:59:05 +0000 2026\nSubject: \(UUID())\n\nhi\n".utf8).write(to: a)
    let first = try IndexStore.loadOrBuild(MboxFile(url: a))
    let cache = try IndexStore.baseURL(IndexStore.stamp(MboxFile(url: a))).appendingPathExtension("index")
    defer { try? FileManager.default.removeItem(at: cache) }
    #expect(!first.cached)
    try FileManager.default.moveItem(at: a, to: b)
    let moved = try IndexStore.loadOrBuild(MboxFile(url: b))
    #expect(moved.cached)
    #expect(moved.index.messages == first.index.messages)
    #expect(moved.index.path.hasSuffix("renamed.mbox"))
}
