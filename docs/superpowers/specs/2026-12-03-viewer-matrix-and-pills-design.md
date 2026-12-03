# Browser viewer: channel pills and a matrix view

Date: 2026-12-03

## Intent

The browser viewer (see `2026-11-29-web-viewer-design.md`) works on iPhone,
iPad and desktop. The owner likes that the colours match the app and wants
the viewer to feel more like the app:

- **Channel pills** to choose which channels show, like the app's pills,
  on every screen.
- **The matrix view** (one column per channel) on wide screens: iPad and
  desktop. Not on iPhone, where columns would be cramped.

## Goals

- A row of pills, one per channel in the show's order, each with the
  channel's colour dot and name. Filled = shown, outlined = hidden. Tapping
  toggles. The choice is kept on that device only (`localStorage`), as the
  filter is today.
- A **List | Matrix** switch, shown only when the page is at least 900 CSS
  px wide. Wide screens start in Matrix; each device remembers its choice.
- Matrix: one column per shown channel, in the show's channel order,
  headed by the channel name and colour, each column scrolling on its own,
  newest at the bottom, following new lines unless the reader scrolls up in
  that column or presses Pause.
- Columns exist from the moment the page connects, including channels no
  one has spoken on yet, and keep a stable order.

## Non-goals

- Resizing or collapsing columns, per-column text size, the app's Groups
  matrix mode. (Can come later.)
- Choosing channels on the show Mac per viewer. Pills are each viewer's own
  choice; every channel is still sent.
- Matrix on iPhone (the switch doesn't appear under 900 px).

## Anti-goals

- Columns that appear or reorder as people start talking.
- Anything that slows the show Mac: the channel list is tiny and sent only
  on connect and when the show's channels change.

## Approach (agreed in conversation)

The page today learns about a channel only from its first line. That can't
give a stable matrix. So the show Mac also sends the show's **channel
list**. The owner agreed that viewers may see the names of channels that
haven't spoken yet (they can already read everything said).

Considered and rejected: building columns from lines as they arrive
(unstable order, silent channels missing); sending the list only once at
pairing (stale after the show changes).

## Design

### Data

```
ViewerChannel { id: UUID, name: String, tint: String }      // tint = ChannelTint raw value
ViewerLine    { … existing …, channelID: UUID }              // new field
```

- `ViewerLine` gains `channelID` so a line finds its column even when two
  channels share a name. Lines for a channel no longer in the list (deleted
  mid-show) go to an **Other** column at the end in Matrix, and show with
  grey in List.
- Order = `ShowDocument.matrixColumns(.channels)` (the app's channel order).

### Wire

- New SSE event, sent right after `retry:` on every new `/stream`, before
  any backlog lines, and again to every open stream whenever the list
  changes:

  ```
  event: channels
  data: {"channels":[{"id":"…","name":"SM","tint":"red"}, …]}
  ```

- Encoded with `JSONEncoder` (as lines are), so names can't break framing.
- Limits: at most 256 channels and 64 characters per name are sent (longer
  names are cut on a character boundary); the event's encoded size counts
  against the stream's 256 KB budget like any other event.
- The list is sent only to paired streams (it rides `/stream`, which needs
  the cookie). No new route.

### Show Mac

- `ViewerServer.setChannels(_ channels: [ViewerChannel])`: stores the list
  on the server queue; broadcasts the `channels` event to open streams only
  if the list differs from the last one sent.
- `SharingController` sends the list when sharing switches on and whenever
  the show's channels change (names, colours, order, added, removed). It is
  hooked where `AppModel.document` changes; the work is tiny and
  non-blocking (`setChannels` hops to the server queue).

### Page

- Pills row under the header (all widths). Wraps on wide screens; one
  sideways-scrolling row on narrow ones. Each pill is a real `<button>`
  with `aria-pressed`. Colours from the existing tint table. "All" and
  "None" text buttons at the end of the row.
- `localStorage` keys: `wilco.channels` (hidden channel **ids** now, not
  names; old name-based values are ignored) and `wilco.view`
  (`list` | `matrix`).
- List view: as today, filtered by pills.
- Matrix view (≥ 900 px and chosen): CSS grid/flex of columns, each at
  least 180 px wide, the whole set scrolling sideways when wider than the
  screen. A "+N more →" button shows how many columns sit off to the right
  and scrolls to the first of them (touch screens hide scrollbars). Each column: sticky header (colour bar + name), its own scroll
  area, rows showing time + text (+ voice letter).
- Line cap: 1,000 rows in total across the page (oldest dropped), as today.
- Pause and "New lines ↓" act on the whole page in List, and per column in
  Matrix ("↓" button in a column that the reader scrolled up).
- If the window shrinks below 900 px, the page shows List without
  forgetting the stored choice.
- Every value set with `textContent`; CSP by hash as today; no inline
  handlers; nothing external.

## Security checklist (security model §5)

1. Reads anything new? No new input on the show Mac. The page reads one
   new event type; it is parsed with `JSON.parse` in a try, bounded
   (count, lengths), and unknown tints map to grey.
2. Show file can switch it on? No change.
3. Sends anything new? Yes: the show's channel names, colours and order to
   paired browsers. Owner approved (2026-12-03). JSON-encoded SSE over TLS.
4. Listens? No change.
5. Uses what was heard? No.
6. Shows text from a show or speech? Channel names, via `textContent` only.
7. Main thread? `setChannels` is a queue hop; comparison is O(channels).
8. Dependencies, entitlements, Info.plist? None.
9. Writes anything new? Only the page's own `localStorage` keys on the
   viewer's device.

## Left to the builder

- Exact CSS (spacing, pill sizes) within the app's look; light and dark.
- Where the List | Matrix switch sits in the header.
- How "Other" is labelled visually.
