# Alignment MCP on this Mac

AlignmentMCP is a **stdio server**. Claude Desktop launches it as a child process; it
does not listen on a network port. It reads the Hub database, and makes exactly two
kinds of change:

- **Goals:** `save_goal` and `delete_goal` change them at once, as an edit in the Hub
  would. The iPhone makes the same change when it next syncs.
- **Calendar suggestions:** `propose_block` adds a pending suggestion. Nothing goes on
  the calendar until it's accepted on the iPhone or in the Hub.

It changes nothing else, and does not collect data itself. Alignment Hub and the iPhone
sync populate the database. This is also the only source of suggestions: the apps no
longer write their own.

## Connect

The Claude Desktop entry is named `alignment`, in
`~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "alignment": {
      "command": "/Users/you/Applications/Alignment Hub.app/Contents/MacOS/AlignmentMCP",
      "args": []
    }
  }
}
```

Merge this entry with existing configuration; do not replace other settings.
Quit and reopen Claude Desktop after changing configuration. Check Settings →
Developer → Local MCP servers for `alignment`, then start a new conversation.
Try: “Use Alignment to summarize yesterday and compare it with the last 14 days.”

The data stays local until Claude requests a tool result; those selected results
are supplied to Claude for the conversation. No public server or tunnel is involved.

## Tools

| Tool | Arguments | Returns |
|---|---|---|
| `get_status` | none | Freshness, date coverage, collection issues, timezone |
| `get_goals` | none | Goals, with every field `save_goal` can change |
| `get_day` | optional `date` | Sleep, activity, calendar, apps, categories, estimated free time |
| `query_range` | `start`, optional `end` | Daily summaries, at most 366 inclusive days |
| `top_apps` | `start`, optional `end`, `device`, `limit` | App usage with categories and bundle IDs |
| `app_timeline` | `start`, `end`, optional `min_minutes` | Sessions with categories, up to 48 hours; reports truncation after 500 |
| `compare_goals_to_actual` | `start`, optional `end` | Goal expectations versus recorded calendar blocks |
| `get_sleep` | `start`, optional `end` | Sleep summaries and recorded sleep window by wake date |
| `get_calendar` | `start`, optional `end` | Calendar events intersecting the range |
| `usage_by_category` | `start`, optional `end` | Productive, Relax, Communication, Browsing, Other, split by device |
| `hourly_summary` | optional `date` | Hourly source/category totals and estimated free time |
| `summary_14_days` | optional `end` | Exactly 14 daily summaries ending on that date |
| `save_goal` | optional `goal_id`, `title`, `description`, `times_per_period`, `period`, `minutes`, `days`, `preferred_times`, `category` | Adds a goal, or changes the fields given on one |
| `delete_goal` | `goal_id` | Removes a goal |
| `propose_block` | `title`, `start`, `end`, `reason`, optional `goal_id` | A pending calendar suggestion to accept or decline |

Dates are `YYYY-MM-DD`; timeline inputs are local `YYYY-MM-DDTHH:MM`.
Returned timestamps carry UTC offsets, including repeated daylight-saving hours.
Omitted end dates default to today. Missing Health readings are not fabricated as zero.
Coverage flags accompany daily/hourly summaries. Zero category minutes means no recorded
usage, not proof that the device was unused.

Categories use the same rules as the Hub, plus its saved `app_purpose_overrides`.
Unknown apps remain Other; browsers remain Browsing. Right-click an app in the Hub
to override its category. Overrides are stored on this Mac.

Free time is **estimated unaccounted-for elapsed time**, not guaranteed availability.
The daily allocation gives priority to sleep, calendar, iPhone, then Mac. Hourly free
minutes subtract the union of those intervals. Today excludes future time. Incomplete
collection can overstate free time; no recorded activity yields a missing estimate.
Health sleep hours are filed under the wake date; hourly sleep uses start/end windows,
which can include awake periods. Separate activity/category totals can overlap.

## Verification

```sh
swift test --filter HubKitTests
python3 scripts/test-mcp-live.py
```

The live test launches the installed executable, initializes MCP, discovers and calls
every read tool, compares sleep/calendar values with read-only SQLite queries, checks usage
on both devices, checks hourly/daily free-time consistency and 14-day bounds, and
checks that an invalid goal is refused. It never writes to the real data, and prints
counts rather than personal data. Unit tests cover the writing tools against a scratch
database, and that DST days have 23/25 distinct hourly rows. To inspect failures, Claude MCP logs are in `~/Library/Logs/Claude`.

## On a server

To reach your data while the Mac is off, keep a read-only copy on an always-on Linux
machine. See [SERVER.md](SERVER.md).

## Remote/mobile later

A Claude custom remote connector is reached by Anthropic's servers, not directly by
the phone. A Tailscale-only address therefore does not provide the usual mobile
“Add to Claude” connector experience. See [Claude's remote connector guide](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp).

That version would require:

1. An authenticated HTTPS MCP endpoint using Streamable HTTP, reachable by Claude.
2. OAuth authorization, explicit read scopes and revocation, plus secure token storage.
3. Either a secured gateway to this Mac (Mac must remain awake), or an encrypted,
   minimal cloud replica that the Mac uploads to so it can work while the Mac sleeps.
4. The same tools, freshness/coverage metadata, rate limits and privacy-aware
   logs. An “Add to Claude” setup flow would register the remote connector and authorize
   access; local Desktop config does not sync to the phone.

No remote endpoint, tunnel, OAuth app, cloud replica, or firewall change is part of
this local setup. The existing iPhone-to-Hub sync service is separate from MCP.
