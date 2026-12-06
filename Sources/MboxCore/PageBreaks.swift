/// Where a tall page is cut into printed pages (PDF export). Plain numbers in, plain numbers out.
public enum PageBreaks {
    /// Reads what the PDF page script reports: the page height, then (top, bottom) pairs of spans that must not be cut
    /// (text lines, images, header blocks). Nil when the report is empty. A trailing unpaired value is ignored.
    public static func cuts(measured: [Double], pageHeight: Double) -> [Double]? {
        guard let height = measured.first else { return nil }
        var blocked: [(Double, Double)] = []
        var i = 1
        while i + 1 < measured.count { blocked.append((measured[i], measured[i + 1])); i += 2 }
        return cuts(height: height, pageHeight: pageHeight, blocked: blocked)
    }

    /// Where the pages break, in CSS pixels (1 px = 1 pt at page zoom 1): each cut in a gap between lines and images,
    /// moved up out of anything it would split, but never by more than a third of a page.
    /// Starts with 0 and ends with `height`; consecutive cuts bound one page.
    public static func cuts(height: Double, pageHeight usable: Double, blocked: [(Double, Double)]) -> [Double] {
        var cuts: [Double] = [0]
        while let last = cuts.last, last + usable < height {
            var y = last + usable
            var moved = true
            while moved {
                moved = false
                for (a, b) in blocked where a < y && y < b && a > last + usable * 0.66 { y = a; moved = true }
            }
            cuts.append(y)
        }
        cuts.append(height)
        return cuts
    }
}
