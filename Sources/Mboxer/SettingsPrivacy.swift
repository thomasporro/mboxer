import MboxCore
import SwiftUI

// Settings › Reading and Settings › Privacy.

struct ReadingSettings: View {
    @AppStorage("preferPlainText") private var preferPlainText = false
    @AppStorage("darkSimpleEmails") private var darkSimpleEmails = true

    var body: some View {
        Form {
            Section {
                Picker(selection: $preferPlainText) {
                    Text("Formatted").tag(false)
                    Text("Plain Text When Available").tag(true)
                } label: { SettingLabel("Show emails as", "doc.richtext", .blue) }
                .settingHighlight("preferPlainText")
                Toggle(isOn: $darkSimpleEmails) { SettingLabel("Dark background for simple emails", "moon.fill", .indigo) }
                    .settingHighlight("darkSimpleEmails")
            } footer: {
                Text("Plain text skips the sender's layout, colours and images. In Dark Mode, emails that are mostly text are shown light-on-dark; designed newsletters keep their own colours.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}

struct PrivacySettings: View {
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false
    @AppStorage("loadAvatars") private var loadAvatars = false
    @AppStorage(OnlineCheck.key) private var checkOnline = false
    @AppStorage(SpotlightIndexer.enabledKey) private var showInSpotlight = true
    @AppStorage(AppModel.imageTextKey) private var imageText = true
    @AppStorage(MimePart.everyLanguageKey) private var everyLanguage = false
    @AppStorage(AppModel.scanTextKey) private var scanText = true
    private var reading: Bool { imageText || scanText }
    @AppStorage(AppModel.galleryKey) private var gallery = false
    @State private var indexSize: Int64 = 0
    @State private var stored: [IndexStore.Stored] = []
    @State private var pictureSize: Int64 = 0

    /// What is read changed: forget the text read so far and read again with the new choice (nothing, if all off).
    private func rereadImageText() {
        Workspace.shared.models.forEach { $0.stopImageText() }
        IndexStore.deleteImageText()
        Workspace.shared.models.forEach { $0.startImageText() }
        refresh()
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $alwaysLoadRemoteImages) { SettingLabel("Load remote images", "photo.badge.arrow.down", .blue) }
                    .settingHighlight("remoteImages")
                Toggle(isOn: $loadAvatars) { SettingLabel("Load sender pictures", "person.crop.circle", .teal) }
                    .settingHighlight("loadAvatars")
                Toggle(isOn: $checkOnline) { SettingLabel("Check senders online", "checkmark.seal", .green) }
                    .settingHighlight("onlineCheck")
            } header: {
                Text("Internet")
            } footer: {
                Text("Senders can tell when you open their email. When off, emails show “Remote images blocked” with Load Once. Sender pictures come from Gravatar (it receives a hash of each address) and BIMI logos. Checking senders online looks up each sender’s signing key and DMARC policy in DNS, so their domain can see the lookup.")
                    .settingsFooter()
            }
            Section {
                Toggle(isOn: $gallery) { SettingLabel("Show attachments gallery", "photo.on.rectangle.angled", .blue) }
                    .onChange(of: gallery) { _, on in Workspace.shared.models.forEach { $0.galleryChanged(on) } }
                    .settingHighlight("gallery")
            } header: {
                Text("Attachments")
            } footer: {
                Text("The Attachments page lists every photo and document once per mailbox, then keeps the list on this Mac. Finding words in photos and scans needs it.")
                    .settingsFooter()
            }
            Section {   // a switch each for photos and scans, the language option indented under them (S-148: the user picks the memory cost)
                Toggle(isOn: $imageText) { SettingLabel("Find words in photos", "text.viewfinder", .orange) }
                    .disabled(!gallery)
                    .onChange(of: imageText) { rereadImageText() }
                    .settingHighlight("imageText")
                Toggle(isOn: $scanText) { SettingLabel("Find words in scanned documents", "doc.viewfinder", .orange) }
                    .disabled(!gallery)
                    .onChange(of: scanText) { rereadImageText() }
                    .help("PDFs that are pictures of pages. Words in other PDFs are always found.")
                    .settingHighlight("scanText")
                Toggle(isOn: $everyLanguage) { SettingLabel(option: "Read every language") }
                    .disabled(!gallery || !reading)
                    .onChange(of: everyLanguage) { _, on in if on { rereadImageText() } }   // text read so far stays; only turning on finds more
                    .settingHighlight("everyLanguage")
            } header: {
                Text("Photos and Scans")
            } footer: {
                Text(!gallery
                     ? "Needs the attachments gallery. Until then, photos and scans are not read and use no memory."
                     : !reading
                     ? "Off: photos and scans are not read and use no memory. Turning one on reads them in the background and keeps their text on this Mac."
                     : everyLanguage
                     ? "Text is read on this Mac, using half its cores and pausing in Low Power Mode, so searches find receipts and scans. Reading every language and alphabet uses up to about 700 MB of memory, and about 350 MB stays in use until Mboxer quits."
                     : "Text is read on this Mac, using half its cores and pausing in Low Power Mode, so searches find receipts and scans. Only your Mac’s languages and English are read: up to about 450 MB of memory while reading, and about 300 MB stays in use until Mboxer quits.")
                    .settingsFooter()
            }
            Section {
                Toggle(isOn: $showInSpotlight) { SettingLabel("Show emails in Spotlight", "magnifyingglass", .gray) }
                    .onChange(of: showInSpotlight) { _, on in if !on { SpotlightIndexer.removeAll() } }
                    .settingHighlight("spotlight")
            } footer: {
                Text(showInSpotlight
                     ? "Subjects, senders and dates of the mailboxes you open can be found with Spotlight on this Mac. Message text is not added."
                     : "Turning this on adds each mailbox to Spotlight the next time you open it.")
                    .settingsFooter()
            }
            Section("Stored on This Mac") {
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([IndexStore.directory]) }
                } label: {
                    SettingLabel("Mailbox indexes", "internaldrive", .gray, detail: String(localized: "\(size(indexSize)) · rebuilt when needed"))
                }
                .settingHighlight("indexes")
                ForEach(stored) { s in   // one row per mailbox, so space can be freed one at a time (S-130)
                    let name = Self.mailboxName(s.path), bytes = size(s.bytes)
                    LabeledContent {
                        Button("Delete…") {
                            Workspace.shared.deleteIndex(path: s.path, name: name, size: bytes)
                            refresh()
                        }
                        .help("Delete this mailbox’s index; opening the mailbox again rebuilds it")
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(name).lineLimit(1)
                            Text(FileManager.default.fileExists(atPath: s.path) ? "\(bytes) · \(Self.folder(s.path))" : "\(bytes) · mailbox moved or deleted")
                                .scaledFont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.leading, 30)   // grid: ok lines up with the labels above, past the 20 pt icon tile and its gap
                        .help(s.path)
                    }
                }
                LabeledContent {
                    Button("Clear") {
                        AvatarStore.shared.clearCache()
                        refresh()
                    }
                    .disabled(pictureSize == 0)
                } label: {
                    SettingLabel("Sender pictures", "photo.stack", .gray, detail: size(pictureSize))
                }
                .settingHighlight("pictureCache")
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear(perform: refresh)
    }

    func size(_ n: Int64) -> String { n == 0 ? String(localized: "Empty") : ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    func refresh() {
        indexSize = Self.folderSize(IndexStore.directory)
        stored = IndexStore.stored()
        pictureSize = Self.folderSize(AvatarStore.shared.dir)
    }

    /// "Inbox" for Apple Mail's ".../Inbox.mbox/mbox", else the file name without its extension.
    static func mailboxName(_ path: String) -> String {
        let u = URL(fileURLWithPath: path)
        let file = u.lastPathComponent == "mbox" ? u.deletingLastPathComponent() : u
        return file.deletingPathExtension().lastPathComponent
    }

    /// The folder holding the mailbox, with ~ for the home folder.
    static func folder(_ path: String) -> String {
        (URL(fileURLWithPath: path).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    static func folderSize(_ url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}
