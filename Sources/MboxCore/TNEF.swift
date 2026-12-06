import Foundation
import UniformTypeIdentifiers

/// Unpacks Outlook's `winmail.dat` (MS-OXTNEF) containers to get the files attached inside them (S-048).
/// Pure parser over bytes: returns nothing for formatting-only, empty, truncated or damaged containers.
public enum TNEF {
    public struct File: Sendable, Equatable {
        public let name: String
        public let data: Data
        public let mimeType: String

        /// Presents an unpacked file as an ordinary attachment part (unencoded bytes, name in `params`).
        public var asMimePart: MimePart {
            MimePart(
                headers: [Header(name: "Content-Disposition", value: "attachment")],
                body: data,
                parts: [],
                mimeType: mimeType,
                params: ["name": name]
            )
        }
    }

    private static let signature: UInt32 = 0x223E9F78
    private static let attAttachRendData: UInt32 = 0x00069002
    private static let attAttachTitle: UInt32 = 0x00018010
    private static let attAttachData: UInt32 = 0x0006800F
    private static let attAttachment: UInt32 = 0x00069005

    private struct Pending {
        var longName: String?
        var shortName: String?
        var displayName: String?
        var mimeType: String?
        var data: Data?
    }

    /// Extracts attached files from TNEF bytes. Damaged or truncated input returns an empty array.
    public static func extract(_ raw: Data) -> [File] {
        let b = [UInt8](raw)
        let n = b.count
        guard n >= 6, u32(b, 0) == signature else { return [] }

        var out: [File] = []
        var current: Pending?

        func flush() {
            guard let p = current, let data = p.data else { return }
            let rawName = [p.longName, p.shortName, p.displayName].compactMap { cleanName($0) }.first ?? "attachment.bin"
            let mime = validMime(p.mimeType) ?? mimeForName(rawName)
            out.append(File(name: rawName, data: data, mimeType: mime))
            current = nil
        }

        var pos = 6
        while pos < n {
            // Each attribute: 1-byte level, 4-byte id, 4-byte length, <length> bytes data, 2-byte checksum.
            guard pos + 11 <= n else { return [] }
            let level = b[pos]
            guard level == 1 || level == 2 else { return [] }
            let attrID = u32(b, pos + 1)
            let len = Int(u32(b, pos + 5))
            let dataStart = pos + 9
            guard len <= n - dataStart - 2 else { return [] }
            let dataEnd = dataStart + len
            let expected = u16(b, dataEnd)
            var sum: UInt32 = 0
            for i in dataStart ..< dataEnd { sum &+= UInt32(b[i]) }
            guard UInt16(sum & 0xFFFF) == expected else { return [] }

            if level == 2 {
                switch attrID {
                case attAttachRendData:
                    flush()
                    current = Pending()
                case attAttachTitle:
                    if current == nil { current = Pending() }
                    current?.shortName = decodeString8(b[dataStart ..< dataEnd])
                case attAttachData:
                    if current == nil { current = Pending() }
                    current?.data = Data(b[dataStart ..< dataEnd])
                case attAttachment:
                    if current == nil { current = Pending() }
                    if var p = current {
                        parseMAPIProps(b, start: dataStart, end: dataEnd, into: &p)
                        current = p
                    }
                default:
                    break
                }
            }
            pos = dataEnd + 2
        }
        flush()
        return out
    }

    // MARK: MAPI attachment properties (attAttachment)

    private static func parseMAPIProps(_ b: [UInt8], start: Int, end: Int, into p: inout Pending) {
        guard start + 4 <= end else { return }
        let count = Int(u32(b, start))
        var i = start + 4
        for _ in 0 ..< count {
            guard i + 4 <= end else { return }
            let rawType = u16(b, i)
            let propID = u16(b, i + 2)
            i += 4

            // Named properties carry a 16-byte GUID plus a numeric ID or UTF-16LE name.
            if propID >= 0x8000 {
                guard i + 20 <= end else { return }
                let kind = u32(b, i + 16)
                i += 20
                if kind == 0 {
                    guard i + 4 <= end else { return }
                    i += 4
                } else if kind == 1 {
                    guard i + 4 <= end else { return }
                    let nameLen = Int(u32(b, i))
                    i += 4
                    guard nameLen <= end - i else { return }
                    i += min(pad4(nameLen), end - i)
                } else {
                    return
                }
            }

            let multi = (rawType & 0x1000) != 0
            let baseType = rawType & 0x0FFF

            switch baseType {
            case 0x001E, 0x001F, 0x0102, 0x000D:   // PT_STRING8, PT_UNICODE, PT_BINARY, PT_OBJECT
                guard i + 4 <= end else { return }
                let valCount = Int(u32(b, i))
                i += 4
                for v in 0 ..< valCount {
                    guard i + 4 <= end else { return }
                    let valLen = Int(u32(b, i))
                    i += 4
                    guard valLen <= end - i else { return }
                    if v == 0 {
                        applyProp(propID: propID, baseType: baseType, slice: b[i ..< i + valLen], into: &p)
                    }
                    i += min(pad4(valLen), end - i)
                }
            default:
                guard let elemSize = fixedSize(baseType, multi: multi) else { return }
                if multi {
                    guard i + 4 <= end else { return }
                    let valCount = Int(u32(b, i))
                    i += 4
                    let (total, overflow) = valCount.multipliedReportingOverflow(by: elemSize)
                    guard !overflow, total <= end - i else { return }
                    i += min(pad4(total), end - i)
                } else {
                    guard elemSize <= end - i else { return }
                    i += elemSize
                }
            }
        }
    }

    private static func applyProp(propID: UInt16, baseType: UInt16, slice: ArraySlice<UInt8>, into p: inout Pending) {
        func text() -> String? {
            baseType == 0x001F ? decodeUnicode(slice) : decodeString8(slice)
        }
        switch propID {
        case 0x3707: if let s = text(), !s.isEmpty { p.longName = s }     // PR_ATTACH_LONG_FILENAME
        case 0x3704: if p.shortName == nil, let s = text(), !s.isEmpty { p.shortName = s }   // PR_ATTACH_FILENAME
        case 0x3001: if p.displayName == nil, let s = text(), !s.isEmpty { p.displayName = s }   // PR_DISPLAY_NAME
        case 0x370E: if let s = text(), !s.isEmpty { p.mimeType = s }     // PR_ATTACH_MIME_TAG
        case 0x3701: if p.data == nil, baseType == 0x0102 { p.data = Data(slice) }   // PR_ATTACH_DATA_BIN
        default: break
        }
    }

    private static func fixedSize(_ baseType: UInt16, multi: Bool) -> Int? {
        switch baseType {
        case 0x0000, 0x0001: return 0
        case 0x0002, 0x000B: return multi ? 2 : 4        // PT_I2, PT_BOOLEAN (4-byte aligned when single)
        case 0x0003, 0x0004, 0x000A: return 4            // PT_LONG, PT_R4, PT_ERROR
        case 0x0005, 0x0006, 0x0007, 0x0014, 0x0040: return 8   // PT_DOUBLE, PT_CURRENCY, PT_APPTIME, PT_I8, PT_SYSTIME
        case 0x0048: return 16                           // PT_CLSID
        default: return nil
        }
    }

    // MARK: helpers

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 {
        UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }

    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }

    private static func pad4(_ n: Int) -> Int { (n + 3) & ~3 }

    private static func decodeString8(_ slice: ArraySlice<UInt8>) -> String {
        let end = slice.firstIndex(of: 0) ?? slice.endIndex
        let d = Data(slice[slice.startIndex ..< end])
        return String(data: d, encoding: .utf8)
            ?? String(data: d, encoding: .windowsCP1252)
            ?? String(decoding: d, as: UTF8.self)
    }

    private static func decodeUnicode(_ slice: ArraySlice<UInt8>) -> String {
        let raw = Data(slice)
        let s = String(data: raw, encoding: .utf16LittleEndian) ?? ""
        return s.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }

    private static func cleanName(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func validMime(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), t.contains("/") else { return nil }
        return t
    }

    private static func mimeForName(_ name: String) -> String {
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, let mime = UTType(filenameExtension: ext)?.preferredMIMEType { return mime }
        return "application/octet-stream"
    }
}
