# A read-only copy on a server

Alignment Hub's MCP server normally runs on your Mac, so assistants can only reach
your data while the Mac is on. You can also keep a read-only copy on an always-on
Linux machine, such as an Ubuntu box on your Tailscale network:

```
Alignment Hub (Mac) ──rsync over SSH, after each collection──> server: hub.sqlite
                                                                      │
any assistant on your network ──ssh──> alignment-mcp --data … ────────┘
```

- **Nothing else changes.** The phone still syncs with the Mac, and the Mac still collects.
  For syncing while the Mac is off, see [A mailbox for syncing](#a-mailbox-for-syncing).
- **It's read-only.** `save_goal`, `delete_goal` and `propose_block` aren't offered.
  Make those changes on the Mac, where the Hub's own MCP server can still write.
- **It's as fresh as the last copy**, which the Hub sends about every 15 minutes while
  the Mac is on. `get_status` says when the copy was taken.
- **The server listens on nothing.** Assistants start the program over SSH and talk to
  it on stdin and stdout, as Claude does on the Mac.
- **The copy holds the same data as the Hub**: app use, calendar titles, sleep and
  goals, plus app names, your app categories and the Mac's time zone. It doesn't
  include the phone's pairing key, Fitbit sign-in or Private Press connection.
  Treat the server as you would the Mac.

## Set up

### 1. Build the server program

On the Mac, with Docker running:

```bash
scripts/build-linux-mcp.sh amd64    # or arm64; `uname -m` on the server tells you
```

### 2. Prepare the server

```bash
sudo apt install libsqlite3-0 tzdata      # usually already there on Ubuntu
mkdir -m 700 -p ~/alignment ~/.local/bin
```

Copy the program over and check it starts:

```bash
scp .build/linux/alignment-mcp-amd64 you@server:.local/bin/alignment-mcp
ssh you@server '.local/bin/alignment-mcp --data alignment < /dev/null'   # no copy yet, so it says it can't open it
```

### 3. Let the Mac sign in to the server without a prompt

The Hub runs `rsync` in the background, so SSH must not ask for anything. Either turn
on [Tailscale SSH](https://tailscale.com/kb/1193/tailscale-ssh) on the server, or add
a key to `~/.ssh/authorized_keys` there. Then, on the Mac:

```bash
ssh -o BatchMode=yes you@server true && echo ok
```

### 4. Turn on the copy

Use the Hub's bundle identifier, which is your `ALIGNMENT_ID` followed by `.hub`:

```bash
defaults write com.yourname.alignment.hub server_copy_destination "you@server:alignment/"
```

Quit and reopen Alignment Hub. Settings > Assistant now has a **Server copy** row:
choose **Send now**, and it shows when the copy was sent or what went wrong. To stop,
`defaults delete com.yourname.alignment.hub server_copy_destination`.

### 5. Connect an assistant

From any machine that can SSH to the server without a prompt.

Claude Code:

```bash
claude mcp add --scope user alignment -- ssh you@server .local/bin/alignment-mcp --data alignment
```

Claude Desktop, in `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "alignment": {
      "command": "ssh",
      "args": ["you@server", ".local/bin/alignment-mcp", "--data", "alignment"]
    }
  }
}
```

Ask it to call `get_status`: `read_only_copy_taken` should be recent.

## Notes

- **Phone and web assistants** connect from their provider's servers, which can't reach
  a private Tailscale network. Serving them would need a public HTTPS endpoint with
  OAuth, which this doesn't provide.
- **Days follow the Mac's time zone**, which the copy carries, whatever the server's own.
- **Each request checks for a newer copy**, so a long conversation sees new data.
- **Updating:** after changing the code, rebuild with `scripts/build-linux-mcp.sh` and copy
  the program again. The Hub and the server program should come from the same version.

# A mailbox for syncing

The phone normally syncs straight with the Mac, so both have to be awake and connected.
With a mailbox on the same kind of always-on machine, each leaves its newest message
for the other:

```
iPhone ──straight to the Mac when it answers──> Alignment Hub (Mac)
   └────────> mailbox: one message each way <────────┘
```

- **The server can't read it.** Messages are encrypted with keys made from the pairing
  key, which never leaves the phone and the Mac. The server sees only sizes and times.
- **The Mac checks it after each collection**, about every 15 minutes while it's awake.
- **The phone uses it only when the Mac doesn't answer.** The widget reads the Mac's
  message itself, about every 30 minutes if iOS allows.
- **It holds two files and does nothing else.** It needs only Python 3. App use still
  comes from the Mac alone, so it stops at the Mac's last collection.

## Set it up

Copy the program over and run it as a service:

```bash
scp scripts/alignment-mailbox.py you@server:.local/bin/
ssh you@server
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/alignment-mailbox.service <<'EOF'
[Unit]
Description=Mailbox for Alignment

[Service]
ExecStart=/usr/bin/python3 %h/.local/bin/alignment-mailbox.py
Restart=on-failure

[Install]
WantedBy=default.target
EOF
systemctl --user enable --now alignment-mailbox
sudo loginctl enable-linger "$USER"      # keeps it running while you're signed out
```

It listens only on the server itself. Let your Tailscale devices reach it over HTTPS,
which needs [HTTPS certificates](https://tailscale.com/kb/1153/enabling-https) turned on.
Use `serve`, not `funnel`, which would put it on the internet:

```bash
sudo tailscale serve --bg --https=8443 http://127.0.0.1:43188
```

Then on the Mac, with your `ALIGNMENT_ID` followed by `.hub`:

```bash
defaults write com.yourname.alignment.hub mailbox_url "https://server.your-tailnet.ts.net:8443"
```

Quit and reopen Alignment Hub. Settings > Assistant now has a **Mailbox** row. Sync the
phone once while it can reach the Mac, which tells it where the mailbox is. After that
the phone only needs Tailscale on.

To stop, `defaults delete com.yourname.alignment.hub mailbox_url`, reopen the Hub, and
sync the phone with the Mac once more.
