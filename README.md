# Alignment

Compare how you meant to spend your time with how you spent it, and let your AI
assistant read the answer.

Alignment is two native SwiftUI apps:

- **Alignment Hub** (Mac) collects app use from your Mac and iPhone, your calendar,
  sleep and goals into one SQLite file on your Mac. A bundled
  [MCP](https://modelcontextprotocol.io) server lets Claude and other assistants query it.
- **Alignment** (iPhone) is where you review a day, plan the next one and keep goals.
  It works on its own, and syncs directly with the Hub when paired.

```
Apple's usage stores (Mac + iPhone) ─┐
Google Health API (Fitbit) ──────────┼─> Alignment Hub ─> hub.sqlite ─> AlignmentMCP ─> your assistant
iPhone: goals, calendar, Health ─────┘
```

![The Review, Plan and Goals tabs on iPhone, showing sample data](docs/iphone.png)

## Before you use it

This is a personal project, shared as source. There are no signed downloads.

- **It reads undocumented Apple files.** The Hub gets app use from `knowledgeC.db` and
  Biome, which Apple can change in any macOS update. When that happens the menu bar
  icon becomes a warning triangle and collection stops until the code is updated.
- **It needs Full Disk Access** on the Mac to read those files. Read the code first;
  the collectors are in [`Mac/HubKit`](Mac/HubKit).
- **It can't go on the Mac App Store**, for both reasons above.

## Privacy

There is no Alignment server, account or analytics. Your data is in
`~/Library/Application Support/Alignment Hub` on the Mac, and in the app's own storage
on the phone. It leaves your devices only in these cases, each of which you set up:

| When | What is sent |
|---|---|
| You connect an assistant over MCP | The results of the tools it calls, to that assistant's provider |
| You connect Fitbit | Read-only requests to Google for your sleep, heart rate and activity |
| You turn on a server copy | The whole database, read-only, to the server you name, over SSH |
| You connect Private Press | Daily sleep and screen time totals, app names and goals, to the server in the code you paste |

Phone and Mac talk over TLS, with the pairing key as a pre-shared key. Event notes,
locations and attendees are never synced. The pairing key and sign-ins are kept in the
Keychain; the database is not encrypted beyond FileVault.

## Set up

You need a recent Xcode, macOS 14 or later, and iOS 17 or later.

### 1. Choose your identifier

Create `App/Local.xcconfig`, which git ignores:

```
ALIGNMENT_ID = com.yourname.alignment
DEVELOPMENT_TEAM = ABCDE12345
```

Every bundle identifier, App Group and Keychain name is built from `ALIGNMENT_ID`. Choose
it once: changing it later makes a new app that has to be paired and connected again.

### 2. The Mac app

```bash
scripts/build-mac.sh --install    # ~/Applications/Alignment Hub.app
```

This needs an Apple Development certificate (Xcode > Settings > Accounts), so that macOS
keeps the Full Disk Access grant between builds. Then:

1. Open it, and give it Full Disk Access in System Settings > Privacy & Security.
   If the Mac's firewall is on, allow incoming connections.
2. In the Hub's Settings, connect this Mac's calendar.
3. Connect your assistant: see [MCP_SETUP.md](MCP_SETUP.md).

For iPhone app use, turn on Share Across Devices in the iPhone's Screen Time settings.

### 3. The iPhone app

Open `App/Alignment.xcodeproj` and run it on your phone. In the Hub's Settings choose
Copy pairing key, then paste it in Settings on the phone.

It uses HealthKit, App Groups and Family Controls. Family Controls works with
development signing, but distributing the app needs Apple's approval.

To try it in the simulator, with sample data and no certificate:

```bash
xcodebuild -project App/Alignment.xcodeproj -scheme Alignment \
  -destination 'generic/platform=iOS Simulator' CODE_SIGN_IDENTITY='-' build
```

Don't use `CODE_SIGNING_ALLOWED=NO`. It drops the HealthKit entitlement, and Debug builds
then fall back to sample data without saying so.

### Optional

- **Sync away from home.** Put both devices on the same Tailscale network, and enter the
  Mac's Tailscale address in the phone's Settings > Mac. The Hub listens on TCP `43187`.
  Don't forward that port to the internet. Leave the address blank to use Bonjour.
- **Fitbit.** Create a Google Cloud project, enable the Google Health API, and add an OAuth
  client of type Desktop app with the sleep, health metrics and activity read-only scopes.
  Choose Connect in the Hub and pick the client's JSON, or save it as
  `Mac/google-client.json` (ignored by git) to bundle it into your build.
  `scripts/test-fitbit.py` checks the client on its own.
- **A read-only copy on a server.** Assistants can read your data while the Mac is off,
  from an always-on Linux machine on your network. See [SERVER.md](SERVER.md).
- **Private Press** is a separate project that makes a personal morning newspaper. Unless
  you paste a connection code, nothing is sent.

## How it works

```
Sources/AlignmentKit/   Models, services, state, sync and views shared by both apps
Sources/AlignmentCore/  Models and the sync protocol, which also build on Linux
Mac/HubCore/            Database, reports and MCP tools, which also build on Linux
Mac/HubKit/             Collectors, sync server, Fitbit and the server copy
Mac/AlignmentHub/       The Mac app
Mac/AlignmentMCP/       The stdio MCP server, bundled inside the Mac app
App/                    The iPhone app and its Screen Time extension
Tests/                  Unit tests for AlignmentKit and HubKit
```

**App use.** Mac use comes from `/app/usage` in `knowledgeC.db`, because the Mac's Biome
stream counts a locked screen as use. iPhone use comes from the Biome `App.InFocus` files
that iCloud syncs to the Mac. Apple keeps about four weeks; the Hub copies every 15
minutes and keeps everything.

**Screen Time on the phone.** iOS never gives an app its usage numbers. The phone app asks
Screen Time to report when the apps you choose pass set thresholds, so its own figure is a
minimum ("at least 45m"). The Hub has the detailed timing.

**Edits from both sides.** Changes made on the Mac wait until the phone's next sync, are
made there once, and are then confirmed. If both changed a goal, the Mac's version wins.
Once the Mac's calendar is connected, it replaces the copy the phone sends.

**Suggestions.** Assistants can change goals directly. Calendar blocks they propose wait for
you to accept them on either device.

**Sleep.** A night belongs to the day you wake up, from 6pm to 6pm local time, including
across daylight-saving changes. Overlapping samples are merged, and `inBed` counts only when
there are no real sleep stages.

**Health permission.** HealthKit doesn't reveal whether read access was granted, so
"connected" means you have answered the permission sheet.

## Tests

```bash
swift test                                              # on the Mac, no simulator
python3 scripts/run_boundary_probes.py                  # date, sleep and overflow edge cases
scripts/health-permissions.sh <simulator-udid> Debug    # ERASES that simulator
python3 scripts/test-mcp-live.py                        # reads your installed Hub's data
```

## License

[MIT](LICENSE). Not affiliated with Apple, Google, Fitbit or Anthropic.
