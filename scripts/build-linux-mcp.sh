#!/bin/bash
# Builds the MCP server for a Linux machine, in Docker, as one file that only
# needs the system's SQLite and time zone data. Built on Ubuntu 22.04, so it
# runs there and on newer releases. See SERVER.md.
#
#   scripts/build-linux-mcp.sh [amd64|arm64]     # default: amd64
#
# Writes .build/linux/alignment-mcp-<arch>. Most servers are amd64; `uname -m`
# on the server says x86_64 for amd64 and aarch64 for arm64.
set -euo pipefail
cd "$(dirname "$0")/.."
arch="${1:-amd64}"
case "$arch" in amd64|arm64) ;; *) echo "Architecture must be amd64 or arm64." >&2; exit 2 ;; esac

work="$PWD/.build/linux"
# Fresh each time: objects built against a newer system library won't run on 22.04.
rm -rf "${work:?}/$arch"
mkdir -p "$work/src" "$work/$arch"
# Only what the server needs, so the iPhone app and Docker's view stay apart.
rsync -a --delete Package.swift Sources Mac Tests "$work/src/"

docker run --rm --platform "linux/$arch" \
    -v "$work/src:/src:ro" -v "$work/$arch:/build" \
    swift:6.2-jammy bash -c '
        set -e
        apt-get update -qq >/dev/null && apt-get install -y -qq libsqlite3-dev >/dev/null 2>&1
        swift build -c release --package-path /src --scratch-path /build --product AlignmentMCP --static-swift-stdlib 2>&1 \
            | grep -E "error:|Compiling|Build complete" | grep -v "^\[" || true
        cp "$(swift build -c release --package-path /src --scratch-path /build --show-bin-path)/AlignmentMCP" /build/alignment-mcp'
cp "$work/$arch/alignment-mcp" "$work/alignment-mcp-$arch"
echo "Built .build/linux/alignment-mcp-$arch"
