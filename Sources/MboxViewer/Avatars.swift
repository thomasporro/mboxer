import AppKit
import CryptoKit
import dnssd
import SwiftUI

/// Sender pictures from the internet (Settings › Load sender pictures, off by default): the Gravatar
/// for the address, else the BIMI logo the sender's company publishes in DNS. Each address is looked up
/// once; pictures and "none found" are cached in ~/Library/Caches/MboxViewer/Avatars.
@MainActor final class AvatarStore: ObservableObject {
    static let shared = AvatarStore()
    @Published private(set) var png: [String: Data] = [:]   // lowercased address -> 128 px PNG
    private var images: [String: NSImage] = [:]
    private var requested = Set<String>()
    private var logos: [String: Task<URL?, Never>] = [:]   // per domain, so a company is looked up once
    private var loads: [String: Task<Void, Never>] = [:]
    private let gate = Gate(6)
    let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MboxViewer/Avatars", isDirectory: true)
    private let session = URLSession(configuration: .ephemeral)

    /// Webmail domains publish their own logo via BIMI; it says nothing about the person.
    static let freeMail: Set<String> = ["gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "hotmail.it", "live.com",
        "live.it", "msn.com", "yahoo.com", "yahoo.it", "icloud.com", "me.com", "mac.com", "aol.com", "libero.it",
        "virgilio.it", "tiscali.it", "alice.it", "tim.it", "fastwebnet.it", "proton.me", "protonmail.com", "gmx.com", "gmx.de"]

    /// For one row: waits for the picture (looked up once per address, 6 at a time). Nil if there is none.
    func picture(_ address: String) async -> NSImage? {
        let a = address.lowercased()
        if let i = images[a] { return i }
        request(a)
        await loads[a]?.value
        return images[a]
    }

    func dataURI(_ address: String) -> String? {
        let a = address.lowercased()
        if let d = png[a] { return "data:image/png;base64," + d.base64EncodedString() }
        request(a)
        return nil
    }

    /// Forgets every picture (and "none found"), on disk and in memory.
    func clearCache() {
        try? FileManager.default.removeItem(at: dir)
        images = [:]; png = [:]; requested = []; logos = [:]; loads = [:]
    }

    private func request(_ a: String) {
        guard a.contains("@"), requested.insert(a).inserted else { return }
        loads[a] = Task {
            await gate.enter()
            await load(a)
            gate.leave()
        }
    }

    private func load(_ a: String) async {
        let key = SHA256.hash(data: Data(a.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = dir.appendingPathComponent(key + ".png"), miss = dir.appendingPathComponent(key + ".none")
        if let d = await Task.detached(operation: { try? Data(contentsOf: file) }).value { return set(a, d) }
        if let t = (try? FileManager.default.attributesOfItem(atPath: miss.path))?[.modificationDate] as? Date,
           t.timeIntervalSinceNow > -30 * 86400 { return }   // looked up in the last 30 days, nothing found
        var (data, definitive) = await fetch(URL(string: "https://gravatar.com/avatar/\(key)?d=404&s=128")!)
        if data == nil, let domain = a.split(separator: "@").last.map(String.init), !Self.freeMail.contains(domain) {
            if logos[domain] == nil { logos[domain] = Task.detached { await Self.bimiLogo(domain) } }
            if let url = await logos[domain]!.value {
                (data, definitive) = await fetch(url)
            }
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = await Task.detached { data.flatMap(NSImage.init(data:))?.squarePNG(side: 128) }.value   // decode and draw off the main thread
        guard let out else {
            if definitive { try? Data().write(to: miss) }   // offline: try again next time
            return
        }
        try? out.write(to: file)
        set(a, out)
    }

    private func set(_ a: String, _ d: Data) {
        guard let img = NSImage(data: d) else { return }
        images[a] = img
        png[a] = d
    }

    /// (body if HTTP 200, whether the server answered at all).
    private func fetch(_ url: URL) async -> (Data?, Bool) {
        guard let (d, r) = try? await session.data(from: url), let h = r as? HTTPURLResponse else { return (nil, false) }
        return (h.statusCode == 200 ? d : nil, true)
    }

    /// The logo URL from "default._bimi.<domain>" TXT ("v=BIMI1; l=https://…svg"), trying the parent domain too.
    nonisolated static func bimiLogo(_ domain: String) async -> URL? {
        let labels = domain.split(separator: ".")
        var names = [domain]
        if labels.count > 2 { names.append(labels.suffix(2).joined(separator: ".")) }
        for n in names {
            for rec in await txt("default._bimi." + n) where rec.hasPrefix("v=BIMI1") {
                for part in rec.split(separator: ";") {
                    let kv = part.trimmingCharacters(in: .whitespaces)
                    if kv.hasPrefix("l="), let u = URL(string: String(kv.dropFirst(2))), u.scheme == "https" { return u }
                }
            }
        }
        return nil
    }

    /// TXT records for a name (empty on error or after 3 s).
    nonisolated static func txt(_ name: String) async -> [String] {
        final class Box { var out: [String] = [] }
        return await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let box = Box()
                let ctx = Unmanaged.passUnretained(box).toOpaque()
                var ref: DNSServiceRef?
                let err = DNSServiceQueryRecord(&ref, 0, 0, name, UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN),
                    { _, _, _, err, _, _, _, len, rdata, _, ctx in
                        guard err == kDNSServiceErr_NoError, let rdata, let ctx else { return }
                        // TXT data: length-prefixed strings, joined.
                        let bytes = [UInt8](UnsafeRawBufferPointer(start: rdata, count: Int(len)))
                        var s = "", i = 0
                        while i < bytes.count {
                            let n = Int(bytes[i])
                            s += String(decoding: bytes[(i + 1) ..< min(i + 1 + n, bytes.count)], as: UTF8.self)
                            i += 1 + n
                        }
                        Unmanaged<Box>.fromOpaque(ctx).takeUnretainedValue().out.append(s)
                    }, ctx)
                if err == kDNSServiceErr_NoError, let ref {
                    var pfd = pollfd(fd: DNSServiceRefSockFD(ref), events: Int16(POLLIN), revents: 0)
                    if poll(&pfd, 1, 3000) > 0 { DNSServiceProcessResult(ref) }
                    DNSServiceRefDeallocate(ref)
                }
                cont.resume(returning: box.out)
            }
        }
    }
}

extension NSImage {
    /// Rendered on white into a square PNG (BIMI logos are SVG and may be transparent).
    func squarePNG(side: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        let r = NSRect(x: 0, y: 0, width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        r.fill()
        draw(in: r)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
