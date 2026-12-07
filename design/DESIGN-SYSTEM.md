# MboxViewer design system

Apple's look first (see the mac-design rules); tokens cover only what the system doesn't. The accent is the Mac's own.

## Grid (`Sources/MboxViewer/Grid.swift`)

- Spacing comes from `Space`: `xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 20`, `xxl 24`, `section 32`. Raw numbers only 0, 1, 2 or multiples of 4.
- Panes sit `Space.sm` from the window edges and from each other; floating bars and pills sit `Space.md` inside a pane.
- The reader page is HTML: its CSS uses the same steps by hand (12/16 px paddings, 32 px avatars, 24/16 px concentric radii).
  Cards share the floating header's 12 pt inset on both sides; the page uses overlay scrollers, so no gutter.
- Check: `tools/grid-lint.sh`, and `swift tools/check-layout.swift /tmp/MboxViewer-shots/*-layout.json` after `scripts/snap.sh`.

## Surfaces (`Sources/MboxViewer/Style.swift`)

- The list and the reader are pane cards (`.paneCard()`): `.background` fill, full `separatorColor` hairline, soft shadow.
- Behind them sits `Color.paneBackdrop`, a shade darker than the cards (6 % black light, 40 % dark). The macOS 26 window
  background alone matches the cards in both modes, so never drop the backdrop.
- Shadows go on the card's background shape, never on the list or web view (they would re-render offscreen).

## Motion (`Sources/MboxViewer/Motion.swift`)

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
