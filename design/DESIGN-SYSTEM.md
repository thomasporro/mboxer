# Mboxer design system

Apple's look first (see the mac-design rules); tokens cover only what the system doesn't. The accent is the Mac's own
unless a theme picks one.

## Grid (`Sources/Mboxer/Grid.swift`)

- Spacing comes from `Space`: `xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 20`, `xxl 24`, `section 32`. Raw numbers only 0, 1, 2 or multiples of 4.
- Panes sit `Space.sm` from the window edges and from each other; floating bars and pills sit `Space.md` inside a pane.
- The reader page is HTML: its CSS uses the same steps by hand (12/16 px paddings, 32 px avatars, 24/16 px concentric radii).
  Cards share the floating header's 12 pt inset on both sides; the page uses overlay scrollers, so no gutter.
- Check: `tools/grid-lint.sh`, and `swift tools/check-layout.swift /tmp/Mboxer-shots/*-layout.json` after `scripts/snap.sh`.

## Themes (`Sources/Mboxer/Theme.swift`)

Settings › General › Theme: System, Paper, Midnight, Nord, Solarized, Forest, Rose. Each has an accent and three
surfaces (backdrop, pane, raised), with a light and a dark value; Light and Dark still come from Appearance.

| Token | Use for |
| --- | --- |
| `Palette.accent` | accent-coloured shapes: selection rings, unread dots, chips. `Color.accentColor` ignores `.tint`: never use it |
| `.tint` / `.foregroundStyle(.tint)` | controls and symbols; `.themed()` on every scene's root sets it |
| `Palette.backdrop` | behind the pane cards |
| `Palette.pane` | the pane cards and what sits flush on them (list header, gallery, People, reader skeleton) |
| `Palette.paneNS`, `NSTableView.applyTheme`, `ThemedRowView` | AppKit tables: pane colour under the rows, accent selection |
| `Theme.css` | the reader page: an email card's fill (`--card`) and the accent (`--focus`, `--accent`) |

Rules:
- System keeps Apple's own colours exactly (`.background`, the Mac's accent, striped tables).
- A new theme needs all seven values; check it with `MBOXER_THEME=<id> scripts/snap.sh list,reader,settings`.
- Email bodies stay white (or dark with Settings › Reading): senders design them for white.

## Surfaces (`Sources/Mboxer/Style.swift`)

- The list and the reader are pane cards (`.paneCard()`): `Palette.pane` fill, full `separatorColor` hairline, soft shadow.
- Behind them sits `Palette.backdrop`, a shade darker than the cards (System: 6 % black light, 40 % dark). The macOS 26
  window background alone matches the cards in both modes, so never drop the backdrop.
- Shadows go on the card's background shape, never on the list or web view (they would re-render offscreen).

## Motion (`Sources/Mboxer/Motion.swift`)

| Token | Use for | Value |
| --- | --- | --- |
| `Motion.quick` | small state flips: filter chip on/off (symbol replace), link-hover pill | snappy 0.15 s |
| `Motion.ui` | something appearing or leaving: find bar, drop target, status-bar items | smooth 0.25 s |
| `Motion.numberRoll` | counts: "N of M messages", "N Messages Selected", messages found while indexing | snappy 0.2 s, none with Reduce Motion |
| `Motion.progress` | progress bars following their value | linear 0.2 s, none with Reduce Motion |
| `Motion.rise` | bars entering from a pane's bottom edge | fade + 8 pt rise; fade only with Reduce Motion |
| `Motion.pop` | centered targets and pills | fade + 96% scale; fade only with Reduce Motion |

Rules:
- Every SwiftUI animation goes through `Motion`; no raw durations or curves elsewhere.
- Never animated: search results, the message list, the reader page loading, the sidebar. Speed wins.
- Counts animate the number only (`.contentTransition(.numericText())`); words never move.
- Never animate a first layout: the card that starts open in the reader (`mbv-start`) does not ease in; cards and
  recipient lists the user opens fade in over 0.25 s (`@keyframes mbv-open`), fade only under `prefers-reduced-motion`.
- Hover never moves a selection; hover feedback is a fill or a fade, never travel.
- Check: `grep -rnE 'duration: [0-9]|\.spring\(response|\.snappy\b|\.easeInOut|\.easeOut\(' Sources/` finds only Motion.swift.
