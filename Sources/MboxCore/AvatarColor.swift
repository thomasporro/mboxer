import Foundation

/// Background for initials avatars: the sender's hue, darkened until white initials reach WCAG 4.5:1.
public enum AvatarColor {
    /// sRGB components (0...1) for `hue` (0..<1).
    public static func rgb(hue: Double) -> (r: Double, g: Double, b: Double) {
        var brightness = 0.62
        var c = hsb(hue, 0.6, brightness)
        while contrastWithWhite(c) < 4.5 && brightness > 0.2 {
            brightness -= 0.01
            c = hsb(hue, 0.6, brightness)
        }
        return c
    }

    public static func contrastWithWhite(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
        return 1.05 / (l + 0.05)
    }

    static func hsb(_ h: Double, _ s: Double, _ v: Double) -> (r: Double, g: Double, b: Double) {
        let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6))
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}
