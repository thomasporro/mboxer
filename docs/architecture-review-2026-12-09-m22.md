# Architecture review 2026-12-09 (M22 check-in: S-149, S-150)

Small milestone: a Document Type menu on the Attachments page and a `type:` search operator. Five files per story,
two targets (MboxCore, Mboxer). No file crossed 1,000 lines; AppModel.swift is 892.

## One table for document extensions  [Strong]

Files: Sources/MboxCore/Gallery.swift (160 lines)
Signal: the same kind of bug twice. `Gallery.kind` and `GalleryItem.DocumentType(document:)` each keep a list of
document extensions; S-149 found `.odp` in the second and missing from the first, and had to patch both.
Problem: adding a format (say `.epub`) means editing two lists that must agree, in one file, 30 lines apart.
Proposal:
```swift
public enum DocumentType {
    static let byExtension: [String: DocumentType] = ["pdf": .pdf, "doc": .text, …, "txt": .plainText]
    init(document name: String) { self = Self.byExtension[ext(name)] ?? .plainText }
}
// Gallery.kind: … || GalleryItem.DocumentType.byExtension[ext] != nil
```
Benefits: locality, one list to edit; `type:` search, the menu and Photos/Documents/Other can't disagree.
Proof of same behavior: GalleryTests (kinds and types of the fixture, extension cases), ExtrasTests.gmailSearch
(`type:`), snapshot `gallery-documents`.
Plan: one commit.

## Attachments state out of AppModel  [Worth exploring]

Files: Sources/Mboxer/AppModel.swift (892 lines)
Signal: approaching the 1,000-line mark; the gallery added three more properties this milestone (`galleryDocType`,
`galleryDocTypes`, and the filter in `updateGalleryShown`).
Proposal: a `GalleryState` value (items, kind, doc type, types, shown, selection) with a pure
`shown(items:messageIDs:query:)` the tests can call without the app.
Do it when AppModel passes 1,000 lines or the next Attachments story lands.

## Search parsed twice on the Attachments page  [Speculative]

`updateGalleryShown` builds its own `SearchQuery(searchText)` after `refilter` built one. Parsing is microseconds;
passing the query along would add a parameter to every caller for no measurable gain.

## Top recommendation

One table for document extensions. Done in this check-in.

Considered, not recommended: moving `DocumentType` to its own file (it's 30 lines and belongs to `GalleryItem`);
making `type:` also take `photo` (a feature, not a refactor; tiny logos would match, unlike the Attachments page).
