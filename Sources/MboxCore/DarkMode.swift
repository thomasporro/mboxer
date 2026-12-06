import Foundation

/// Which emails the reader may show light-on-dark in Dark Mode.
public enum DarkMode {
    /// An email whose only backgrounds are white-ish can be recoloured for Dark Mode without breaking its design.
    /// Checks `bgcolor`, `style=""` and `<style>` rules (S-065); designed newsletters with dark or saturated colours keep them.
    public static func isSimple(_ html: String) -> Bool {
        let lower = html.lowercased()
        let plainValues: Set<String> = ["white", "#fff", "#ffffff", "transparent", "window", "none", "inherit", "initial", "#fffffe"]
        // A value ends at ";", a quote, ">", "}" (end of a CSS rule) or a line break.
        let pattern = #"(?:background(?:-color)?\s*:\s*|bgcolor\s*=\s*["']?)([^;"'>}\n\r]+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = lower as NSString
        for m in re.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
            let v = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "!important", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !plainValues.contains(v) && !isLight(v) { return false }
        }
        return true
    }

    /// Near-white colours (#F2F2F2 quote boxes, rgb(248,248,248)…) count as plain.
    static func isLight(_ value: String) -> Bool {
        if value.hasPrefix("rgb") {
            let n = value.split { !$0.isNumber && $0 != "." }.compactMap { Double($0) }
            guard n.count >= 3 else { return false }
            return (0.2126 * n[0] + 0.7152 * n[1] + 0.0722 * n[2]) / 255 > 0.85 || (n.count > 3 && n[3] == 0)
        }
        guard let first = value.split(separator: " ").first, first.hasPrefix("#"), !value.contains("url(") else {
            return value.split(separator: " ").first.map { ["white", "transparent", "none"].contains(String($0)) } ?? false
        }
        var hex = String(first.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, let n = UInt32(hex, radix: 16) else { return false }
        let r = Double(n >> 16 & 255), g = Double(n >> 8 & 255), b = Double(n & 255)
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 > 0.85
    }
}
