# Робити

*Робити* is a rolling daily task board that lives in the macOS menu bar. Add
items, complete them, close the day. Leftovers carry over for a configurable
number of days, then expire. Live state is plain JSON on disk so other tools can
read it directly.

<p align="center">
  <img src="docs/screenshots/today.png" width="328" alt="The today tab: open items with context and a last-day tag, completed items struck through, and the close day button">
</p>

## Requirements

- macOS 14+
- Swift 6 toolchain (Xcode Command Line Tools is enough — see [Development](#development))
  With Command Line Tools only, `build.sh` builds against the macOS 26 SDK,
  because the macOS 27 SDK needs the SwiftUI macro plugin that only Xcode ships.

## Install

```bash
git clone <this repo>
cd robyty
./scripts/build.sh
```

Builds `Robyty.app`, installs it to `~/Applications`, and registers a login
LaunchAgent using the bundle identifier from `Info.plist`. Re-run after
pulling code changes. If Robyty is already running, quit it first (right-click the
menu-bar ring → Quit): `build.sh` only brings a running copy to the front, so
the new build won't load until the app relaunches.

## Use

- **Open**: the menu-bar ring or Control-Option-D (from any app). The panel
  opens with the cursor in "add", so Control-Option-D, type, Return adds an
  item without leaving what you're doing. Click away or press Escape to hide
  it. Robyty has no Dock icon by default; turn on **Show in Dock** in
  Settings to also open it from the Dock or Command-Tab.
- **Add**: type, Return. To give it context at the same time, press Tab
  after the title, type the context, then Return (Shift-Tab goes back).
- **Complete**: click an item's ring (optional why). Click again to reopen.
- **Drop**: hover an item, click × (optional why).
- **Edit**: click the text to rename it. Click the dim context line under an
  item to add a subtitle.
- **Last day**: an item on its last eligible day is tagged **last day**. It
  expires at the next board-day midnight unless you complete, drop, or ice it.
- **Tomorrow**: the **tomorrow** tab holds items for the next board day. Add
  there to plan ahead; they land on today when the day rolls over.
- **Ice**: hover an item on today or tomorrow and click ❄ to put it on ice,
  with an optional why (shown under it on the ice tab). The **ice** tab holds
  things you're not looking at now but may come back to: they don't age, never
  expire, and stay until you drop them. Hover an iced item and click ↑ to
  bring it back to today with a fresh stay (the why is cleared); completing it
  from ice counts as done today. You can also add straight to the ice tab.
- **Close day**: click **close day** on today. Leftovers that can still stay
  are kept, dropped, or iced (drop and ice take an optional why); an item on
  its last day can only be dropped or iced. **drop rest** drops anything left
  unchosen, and **keep all** keeps everything that can stay and drops the
  rest. If you never close, leftovers auto-carry until they hit the stay
  limit, then expire at the next board-day midnight (Europe/Amsterdam).
- **Overview**: this week vs. last week vs. weekly average of completed
  items, from the close archives plus anything completed today.

| Close day | Ice | Overview |
| :-: | :-: | :-: |
| <img src="docs/screenshots/close-day.png" width="260" alt="Close day: keep, drop or ice each leftover"> | <img src="docs/screenshots/ice.png" width="260" alt="The ice tab, with an iced item's why under it"> | <img src="docs/screenshots/overview.png" width="260" alt="Overview: completed this week, last week and weekly average"> |

## Settings

Open the **settings** tab in the panel.

| Setting | Default | Notes |
| :-- | :-- | :-- |
| Stay length | 5 days | Range 1–10. How long a leftover survives before it drops. |
| Skip weekends | off | Off: every day, including Saturday/Sunday, is a board day. On: weekends aren't board days — a Friday leftover carries to Monday instead of Saturday. |
| Show in Dock | off | Off: menu bar only, like other menu-bar utilities, and not in Command-Tab. On: also shows a Dock icon and appears in Command-Tab. Stored per Mac (UserDefaults), not in `state.json`. |
| Board folder | `~/Library/Application Support/Robyty` | Where `state.json` and `archive/` live. Enter a path and Robyty moves the live board and archive there, and remembers the choice for future launches. |

## Data

Lives under `~/Library/Application Support/Robyty/` by default. The Settings
board-folder field is the normal way to change this (it moves the existing
data for you); `ROBYTY_ROOT` is an env-var override for scripts and tests, and
takes precedence over the Settings value when set.

Robyty watches the board folder while running and reloads `state.json` if
something else changes it on disk (e.g. an external tool editing the live
board directly) — useful once you've pointed the board folder somewhere an
external tool can reach. It also re-reads on wake and whenever the panel is
shown, as a fallback. Reload is skipped mid-close (`close day` in progress),
since that flow tracks in-flight choices by item id.

| Path | Role |
| :-- | :-- |
| `state.json` | Live board. Mutable. |
| `archive/YYYY-MM-DD.json` | Close archive. Immutable. Written once when a day is closed or expires. |

Live schema:

```json
{
  "version": 1,
  "date": "2026-08-24",
  "stay_days": 5,
  "skip_weekends": false,
  "open_count": 1,
  "items": [
    {
      "id": "a1b2c3d4",
      "text": "Reply to the vendor about the renewal",
      "created_at": "2026-08-24T09:12:00Z",
      "done_at": null,
      "nights": 0,
      "carried": false,
      "context": "Renewal quote came in high, worth a counter"
    }
  ],
  "pending": [],
  "iced": [],
  "dismissed": [
    {
      "id": "b2c3d4e5",
      "text": "Follow up on the dashboard redesign",
      "created_at": "2026-08-24T10:00:00Z",
      "done_at": null,
      "nights": 0,
      "carried": false,
      "note": "Someone else already picked this up"
    }
  ]
}
```

- `open_count` is derived. Treat `done_at == null` as still open.
- `nights` is how many extra days an item has already used; last day when
  `nights >= stay_days - 1`. `carried: true` is that last-day flag for readers,
  written for convenience but never read back — `nights` is the only source
  of truth on load.
- `pending` is the tomorrow tab: items that move to `items` when the day
  rolls over.
- `dismissed` is mid-day drops; they join archive `dropped` at close or midnight.
- `iced` is items on ice: untouched by rollover, close, and expiry, and never
  archived. Dropping one moves it to `dismissed`.
- `thawed_at` (optional, on items) marks when an item came back from ice;
  ageing counts from it instead of `created_at`.
- `note` is an optional why: on done items, dismissed/dropped items, and
  iced items (why it was put on ice). Thawing clears it.
- `context` is an optional living subtitle on an item. Never overwrite a
  non-empty `context` or invent a `note`/`context` that wasn't given.
- If `date` is already tomorrow, the day was closed early — read today's
  archive instead.
- Archive `close_kind` is `manual` or `expired`.

## Development

```bash
./scripts/test.sh
```

These tests cover `RobytyCore`, run against temp dirs, and never touch live
data. The suite is a plain SwiftPM executable, not XCTest — Command Line
Tools can't load Swift Testing here, so `swift test` won't work; use
`./scripts/test.sh` (or `swift run RobytyTestRunner`). See
[TESTS.md](TESTS.md) for filtering and coverage details.

```bash
./scripts/ui-test.sh
```

Local end-to-end UI tests: they launch a throwaway copy of the app (its own
bundle id and temp data folder) and drive it with real key events. They need
Accessibility permission for your terminal and aren't run in CI. Leave the
mouse and keyboard alone while they run: a stray click steals focus and fails
the test.

```bash
./scripts/screenshots.sh
```

Regenerates the screenshots in `docs/screenshots/` from a sample board, using
the same throwaway app. Needs Screen Recording permission for your terminal
as well as Accessibility.

`./scripts/build.sh` does not run the test suite — run tests first, then
build if you changed `RobytyCore`.

## Logs

Unified logging only, under the same subsystem as the bundle identifier
(see `Log.swift`). Nothing is written under this repo.

```bash
log stream --predicate 'subsystem == "<bundle-id>"' --level debug
```

Or Console.app, search `subsystem:<bundle-id>`.
