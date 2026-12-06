import Foundation
import Testing
@testable import MboxCore

private func scan(_ messages: [String]) -> [MessageMeta] {
    MboxScanner.scan(Data(messages.map { "From - Mon Jan  1 00:00:00 2024\n\($0)\n\nbody\n\n" }.joined().utf8))
}

@Test func thunderbirdStatusBecomesLabels() {
    let m = scan([
        "X-Mozilla-Status: 0001\nSubject: read",
        "X-Mozilla-Status: 0000\nSubject: unread",
        "X-Mozilla-Status: 0005\nSubject: read and flagged",
        "X-Mozilla-Status: 0009\nSubject: read and deleted",
    ])
    #expect(m.map(\.labels) == [[], ["Unread"], ["Starred"], ["Deleted"]])
    #expect(m.map(\.isUnread) == [false, true, false, false])
    #expect(m.map(\.isDeleted) == [false, false, false, true])
}

@Test func thunderbirdTagsBecomeLabels() {
    let m = scan(["X-Mozilla-Status: 0001\nX-Mozilla-Keys: $label1 $label4 renovation $Forwarded junk           "])
    #expect(m[0].labels == ["Important", "To Do", "renovation"])
    #expect(!m[0].isUnread)                                     // a read message with tags stays read
}

@Test func classicStatusHeaders() {
    let m = scan(["Status: RO\nSubject: read", "Status: O\nSubject: seen, not read", "Status: RO\nX-Status: F\nSubject: flagged",
                  "Status: RO\nX-Status: D\nSubject: deleted", "Subject: no status at all"])
    #expect(m.map(\.labels) == [[], ["Unread"], ["Starred"], ["Deleted"], []])
    #expect(m.map(\.isUnread) == [false, true, false, false, false])   // no read state: not unread
}

@Test func gmailLabelsWinOverFlags() {
    let m = scan(["X-Gmail-Labels: Posta in arrivo\nStatus: RO\nX-Mozilla-Status: 0000"])
    #expect(m[0].labels == ["Posta in arrivo"])
}

@Test func gmailUnreadIsReceivedWithoutOpened() {
    func unread(_ labels: [String]) -> Bool { MailFlags.isUnread(keys: labels.map(SearchQuery.labelKey)) }
    #expect(unread(["Posta in arrivo"]))                        // Takeout writes nothing for unread mail
    #expect(!unread(["Posta in arrivo", "Aperto"]))
    #expect(unread(["Archived", "Important"]))
    #expect(unread(["Inbox", "Unread"]) && unread(["Non letti"]))
    #expect(!unread(["Sent"]) && !unread(["Posta inviata", "Importanti"]) && !unread(["Chat"]))
    #expect(!unread([]) && !unread(["Work"]))                   // no read state recorded
}

@Test func deletedLeaveAllMessagesUnlessAskedFor() {
    let m = scan(["X-Mozilla-Status: 0001\nSubject: kept", "X-Mozilla-Status: 0009\nSubject: gone"])
    let fields = m.map(SearchFields.init)
    func rows(_ q: String, label: String = "") -> [Int] {
        MessageFilter.rows(m, query: SearchQuery(q), label: label, hits: [:], fields: fields, oneRowPerThread: false).map(\.id)
    }
    #expect(rows("") == [0])
    #expect(rows("", label: "Deleted") == [1])
    #expect(rows("in:deleted") == [1])
    #expect(rows("-in:deleted") == [0])
    #expect(rows("is:unread") == [])
}

@Test func recordedStatesOfferOnlyWhatTheMailboxHas() {
    let plain = scan(["Subject: a", "Subject: b"])
    #expect(RecordedStates(SearchFields.all(plain)) == RecordedStates())
    let tb = scan(["X-Mozilla-Status: 0001\nSubject: read", "X-Mozilla-Status: 0000\nSubject: unread"])
    #expect(RecordedStates(SearchFields.all(tb)) == RecordedStates(unread: true, starred: false, important: false))
    let tbAll = scan(["X-Mozilla-Status: 0004\nX-Mozilla-Keys: $label1"])
    #expect(RecordedStates(SearchFields.all(tbAll)) == RecordedStates(unread: true, starred: true, important: true))
    let gmail = scan(["X-Gmail-Labels: Posta in arrivo,Aperto,Speciali"])
    #expect(RecordedStates(SearchFields.all(gmail)) == RecordedStates(unread: true, starred: true, important: false))
}

@Test func oneSystemLabelTable() {
    #expect(SearchQuery.systemLabels["inbox"] == ["inbox", "posta-in-arrivo"])
    #expect(SearchQuery.systemLabels["draft"] == SearchQuery.systemLabels["drafts"])
    #expect(SearchQuery.systemLabels["chat"] == ["chat"])
    #expect(MailFlags.gmailReceivedKeys == ["inbox", "posta-in-arrivo", "archived", "archiviata", "spam", "trash", "cestino"])
    #expect(MailFlags.unreadKeys == ["unread", "non-letti"] && MailFlags.readKeys == ["opened", "aperto"])
    #expect(MailFlags.deleted == "Deleted" && MailFlags.unread == "Unread" && MailFlags.starred == "Starred")
    #expect(SystemLabel.named("Posta inviata")?.key == "sent" && SystemLabel.named("Lavoro") == nil)
    #expect(Set(SystemLabel.all.map(\.key)).count == SystemLabel.all.count)
}
