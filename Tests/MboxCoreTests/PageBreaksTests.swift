import Testing
@testable import MboxCore

@Test func shortPageIsOnePage() {
    #expect(PageBreaks.cuts(height: 500, pageHeight: 758, blocked: []) == [0, 500])
    #expect(PageBreaks.cuts(height: 758, pageHeight: 758, blocked: []) == [0, 758])
}

@Test func freeTextCutsEveryFullPage() {
    #expect(PageBreaks.cuts(height: 2500, pageHeight: 1000, blocked: []) == [0, 1000, 2000, 2500])
}

@Test func cutMovesUpOutOfALine() {
    // A line from 990 to 1010 straddles the page end: the page ends where the line starts.
    #expect(PageBreaks.cuts(height: 1500, pageHeight: 1000, blocked: [(990, 1010)]) == [0, 990, 1500])
    // Touching a span's edge is not a split.
    #expect(PageBreaks.cuts(height: 1500, pageHeight: 1000, blocked: [(1000, 1020), (980, 1000)]) == [0, 1000, 1500])
}

@Test func cutFollowsOverlappingSpans() {
    // A header block (900-1100) keeps its first lines; inside it, a line at 880-920 is also kept whole.
    let cuts = PageBreaks.cuts(height: 1500, pageHeight: 1000, blocked: [(900, 1100), (880, 920)])
    #expect(cuts == [0, 880, 1500])
}

@Test func cutNeverMovesMoreThanAThirdOfAPage() {
    // An image taller than a third of a page is cut rather than leaving the page mostly empty.
    #expect(PageBreaks.cuts(height: 1500, pageHeight: 1000, blocked: [(500, 1200)]) == [0, 1000, 1500])
    // A span starting just above the limit still moves the cut.
    #expect(PageBreaks.cuts(height: 1500, pageHeight: 1000, blocked: [(661, 1200)]) == [0, 661, 1500])
}

@Test func nextPageStartsAtTheMovedCut() {
    // After a cut moved up to 950, the next page ends at 950 + 1000.
    #expect(PageBreaks.cuts(height: 2500, pageHeight: 1000, blocked: [(950, 1010)]) == [0, 950, 1950, 2500])
}

@Test func longDocumentsGetManyPagesInOrder() {
    // Lines every 15 pt across 40 pages: cuts only increase, no page is longer than a page, none splits a line.
    let lines = stride(from: 0.0, to: 30_000, by: 15).map { ($0 + 2, $0 + 14) }
    let cuts = PageBreaks.cuts(height: 30_000, pageHeight: 758, blocked: lines)
    #expect(cuts.first == 0 && cuts.last == 30_000)
    for (a, b) in zip(cuts, cuts.dropFirst()) {
        #expect(a < b && b - a <= 758)
    }
    for c in cuts { #expect(!lines.contains { $0.0 < c && c < $0.1 }) }
}

@Test func measuredReportIsHeightThenPairs() {
    #expect(PageBreaks.cuts(measured: [], pageHeight: 1000) == nil)
    #expect(PageBreaks.cuts(measured: [1500], pageHeight: 1000) == [0, 1000, 1500])
    #expect(PageBreaks.cuts(measured: [1500, 990, 1010], pageHeight: 1000) == [0, 990, 1500])
    #expect(PageBreaks.cuts(measured: [1500, 990, 1010, 5], pageHeight: 1000) == [0, 990, 1500])   // unpaired tail ignored
}
