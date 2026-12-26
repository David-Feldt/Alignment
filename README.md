<h1 align="center">Alignment</h1>

<p align="center">
  <b>See how you meant to spend your time next to how you actually did,<br>and let your AI assistant read both.</b>
</p>

<p align="center">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-blue"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-lightgrey">
  <img alt="iOS 17+" src="https://img.shields.io/badge/iOS-17%2B-lightgrey">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange">
  <img alt="MCP server" src="https://img.shields.io/badge/MCP-server-8A2BE2">
</p>

![Alignment Hub's Time page: Mac, iPhone, sleep and calendar hour by hour, and the last 30 days](docs/mac-time.png)

Alignment puts your Mac and iPhone app use, calendar, sleep and goals together in one
SQLite file on your Mac. Nothing goes to a server. A bundled
[MCP](https://modelcontextprotocol.io) server lets Claude and other assistants answer
questions like these:

- *"How much of my deep work time last week did I actually spend in Xcode?"*
- *"Which goals am I behind on, and when could I fit them in this week?"*
- *"Do I sleep worse on days I'm on my phone after 10pm?"*

It's two native SwiftUI apps:

- **Alignment Hub** (Mac) is a menu bar app that collects everything every 15 minutes and
  keeps it for good. Apple deletes its own copy after about four weeks.
- **Alignment** (iPhone) is where you review a day, plan the next one and keep your goals.
  It works on its own, and syncs directly with the Hub over your local network or Tailscale.

## Screenshots

All screenshots show sample data.

<table>
  <tr>
    <td width="50%"><img src="docs/mac-calendar.png" alt="The Calendar page: a week of events, with goal blocks coloured by goal"></td>
    <td width="50%"><img src="docs/mac-goals.png" alt="The Goals page: your goals in order, and the goal editor"></td>
  </tr>
  <tr>
    <td align="center"><b>Calendar.</b> Blocks for a goal count toward it.</td>
    <td align="center"><b>Goals.</b> Drag them into the order you want.</td>
  </tr>
</table>

![The Review, Plan and Goals tabs of the iPhone app](docs/iphone.png)

## Features

- **Every app, both devices.** Mac and iPhone app use from Apple's own Screen Time records,
  sorted into Productive, Communication, Browsing, Relax and Other. You can change any app's category.
- **Hour by hour.** Sleep, calendar, Mac and iPhone side by side on one timeline for any day.
- **Goals that count themselves.** "Exercise 4x a week" ticks off when a Gym block on your
  calendar is over.
- **A Home Screen widget** for the iPhone, medium or large: sleep, calendar, Mac and iPhone for
  today, with your goals. Mac and iPhone app use is as of the last sync with the Hub.
- **Sleep** from Apple Health, or from Fitbit through the Google Health API.
- **15 MCP tools.** 12 read days, ranges, top apps, timelines, sleep, goals and categories.
  The other 3 let an assistant add, change or delete goals, and propose calendar blocks that
  wait for you to accept them.
- **When your Mac is off,** an optional read-only copy on an always-on Linux machine keeps
  answering. See [SERVER.md](SERVER.md).

## Before you use it

This is a personal project, shared as source. There are no signed downloads.

- **It reads undocumented Apple files.** The Hub gets app use from `knowledgeC.db` and
  Biome, which Apple can change in any macOS update. If that happens, the menu bar icon
  becomes a warning triangle and collection stops until the code is updated.
- **It needs Full Disk Access** on the Mac to read those files. Read the code first: the
  collectors are in [`Mac/HubKit`](Mac/HubKit).
- **It can't go on the Mac App Store**, for both reasons above.

## Privacy

There's no Alignment server, account or analytics. Your data lives in
`~/Library/Application Support/Alignment Hub` on the Mac, and in the app's own storage
on the phone. It only leaves your devices in these cases, each of which you set up:

| When | What is sent |
|---|---|
| You connect an assistant over MCP | The results of the tools it calls, to that assistant's provider |
| You connect Fitbit | Read-only requests to Google for your sleep, heart rate and activity |
| You turn on a server copy | The whole database, read-only, over SSH to the server you name |
| You turn on a mailbox | The phone's and Mac's sync messages, encrypted so the server you name can't read them |
| You connect Private Press | Daily sleep and screen time totals, app names and goals, to the server in the code you paste |

Phone and Mac talk over TLS, with the pairing key as a pre-shared key. Event notes,
locations and attendees are never synced. The pairing key and sign-ins are kept in the
Keychain. The database isn't encrypted beyond FileVault.

## Getting started

You need a recent Xcode, macOS 14 or later, and iOS 17 or later.

### Try it with sample data

```bash
scripts/build-mac.sh
open -n ".build/Alignment Hub.app" --env ALIGNMENT_HUB_DEMO=1
```

The demo uses a month of made-up data in a temporary folder. It doesn't read your files,
sync, or change your settings, and it doesn't need Full Disk Access. You still need an
Apple Development certificate to build (Xcode > Settings > Accounts).

### 1. Choose your identifier

Create `App/Local.xcconfig`, which git ignores:

```
ALIGNMENT_ID = com.yourname.alignment
DEVELOPMENT_TEAM = ABCDE12345
```

Every bundle identifier, App Group and Keychain name is built from `ALIGNMENT_ID`. Choose
it once: if you change it later, you get a new app that has to be paired and connected again.

### 2. Install the Mac app

```bash
scripts/build-mac.sh --install    # puts it in ~/Applications/Alignment Hub.app
```

The Apple Development certificate is what lets macOS keep the Full Disk Access grant
between builds. Then:

1. Open the Hub, and give it Full Disk Access in System Settings > Privacy & Security.
   If the Mac's firewall is on, allow incoming connections.
2. In the Hub's Settings, connect this Mac's calendar.
3. On your iPhone, turn on Share Across Devices in Screen Time settings, so the Hub can see iPhone app use.
4. Connect your assistant: see [MCP_SETUP.md](MCP_SETUP.md). For Claude Code, the Hub's
   Settings has a button that copies the command.

### 3. Install the iPhone app

Open `App/Alignment.xcodeproj` and run it on your phone. In the Hub's Settings choose
**Copy pairing key**, then paste it in Settings on the phone.

The app uses HealthKit, App Groups and Family Controls. Family Controls works with
development signing, but distributing the app needs Apple's approval.

To try it in the simulator with sample data, without a certificate:

```bash
xcodebuild -project App/Alignment.xcodeproj -scheme Alignment \
  -destination 'generic/platform=iOS Simulator' CODE_SIGN_IDENTITY='-' build
```

Don't use `CODE_SIGNING_ALLOWED=NO`. It drops the HealthKit entitlement, and Debug builds
then switch to sample data without telling you.

### Optional

- **Sync away from home.** Put both devices on the same [Tailscale](https://tailscale.com)
  network, and enter the Mac's Tailscale address in the phone's Settings > Mac. The Hub
  listens on TCP `43187`. Don't forward that port to the internet. Leave the address
  blank to use Bonjour on your local network.
- **Fitbit.** Create a Google Cloud project, enable the Google Health API, and add an OAuth
  client of type Desktop app with the sleep, health metrics and activity read-only scopes.
  Choose Connect in the Hub and pick the client's JSON file, or save it as
  `Mac/google-client.json` (git ignores it) to build it into the app.
  `scripts/test-fitbit.py` tests the client by itself.
- **A read-only copy on a server**, so assistants keep working while the Mac is off.
  See [SERVER.md](SERVER.md).
- **A mailbox on a server**, so the phone and Mac can sync without being awake together, and the
  widget updates by itself. See [SERVER.md](SERVER.md#a-mailbox-for-syncing).
- **Private Press** is a separate project that makes a personal morning newspaper. Nothing
  is sent unless you paste a connection code.

## How it works

```
Apple's usage stores (Mac + iPhone) ─┐
Google Health API (Fitbit) ──────────┼─> Alignment Hub ─> hub.sqlite ─> AlignmentMCP ─> your assistant
iPhone: goals, calendar, Health ─────┘
```

```
Sources/AlignmentCore/  Models and the sync protocol, which also build on Linux
Sources/AlignmentKit/   Services, state, sync and views shared by both apps
Mac/HubCore/            Database, reports and MCP tools, which also build on Linux
Mac/HubKit/             Collectors, sync server, Fitbit and the server copy
Mac/AlignmentHub/       The Mac app
Mac/AlignmentMCP/       The stdio MCP server, bundled inside the Mac app
App/                    The iPhone app, its Screen Time extension and its widget
Tests/                  Unit tests for AlignmentKit and HubKit
```

<details>
<summary><b>Details</b></summary>

**App use.** Mac use comes from `/app/usage` in `knowledgeC.db`, because the Mac's Biome
stream counts a locked screen as use. iPhone use comes from the Biome `App.InFocus` files
that iCloud syncs to the Mac. Apple keeps about four weeks of these. The Hub copies them
every 15 minutes and keeps everything.

**Screen Time on the phone.** iOS never gives an app its usage numbers. Instead, the phone
app asks Screen Time to tell it when the apps you choose pass set thresholds, so its own
figure is a minimum ("at least 45m"). The Hub has the detailed timing.

**Edits on both devices.** A change made on the Mac waits for the phone's next sync, is
applied there once, and is then confirmed. If both devices changed a goal, the Mac's version
wins. Once the Mac's calendar is connected, it replaces the copy the phone sends.

**Suggestions.** An assistant can change goals directly. Calendar blocks it proposes wait
until you accept them on either device.

**Sleep.** A night belongs to the day you wake up, counting from 6pm to 6pm local time,
including across daylight-saving changes. Overlapping samples are merged, and "in bed" time
counts only when there are no real sleep stages.

**Health permission.** HealthKit doesn't say whether read access was granted, so
"connected" means you've answered the permission sheet.

</details>

## Tests

```bash
swift test                                              # on the Mac, no simulator needed
python3 scripts/run_boundary_probes.py                  # date, sleep and overflow edge cases
scripts/health-permissions.sh <simulator-udid> Debug    # ERASES that simulator
python3 scripts/test-mcp-live.py                        # reads your installed Hub's data
```

## License

[MIT](LICENSE). Not affiliated with Apple, Google, Fitbit or Anthropic.
