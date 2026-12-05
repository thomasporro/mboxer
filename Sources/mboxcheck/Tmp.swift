import Foundation
import MboxCore
func tmpBench(_ ms: [MessageMeta]) {
    var t = Date()
    let p = People(ms)
    print(String(format: "people: %d, built in %.0f ms", p.all.count, Date().timeIntervalSince(t) * 1000))
    t = Date()
    _ = SearchFields.all(ms)
    print(String(format: "search fields: %.0f ms", Date().timeIntervalSince(t) * 1000))
    for (q, r, n) in [("", People.Role.sender, false), ("a", .sender, false), ("ma", .recipient, false), ("ro", .anyone, true)] {
        t = Date()
        let s = p.suggest(q, role: r, byName: n)
        print(String(format: "suggest '%@': %d in %.2f ms", q, s.count, Date().timeIntervalSince(t) * 1000))
    }
}
