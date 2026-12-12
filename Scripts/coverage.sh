#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
swiftc Sources/OpnGateKit/JSON.swift Sources/OpnGateKit/Contracts.swift Scripts/Coverage.swift -o "$tmpdir/report"
"$tmpdir/report" > "$tmpdir/Inventory.md"
cp "$tmpdir/Inventory.md" Docs/Inventory.md
