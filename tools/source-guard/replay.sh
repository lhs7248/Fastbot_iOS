#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
BIN=$(mktemp /tmp/ios-region.XXXXXX)
trap 'rm -f "$BIN"' EXIT
SRC="$ROOT/Fastbot-iOS/SourceEngine"
clang -fobjc-arc -framework Foundation -I "$SRC" "$ROOT/tools/source-guard/region_replay.m" "$SRC/FBExplorationGraph.m" "$SRC/FBExplorationGuard.m" "$SRC/FBTreeAdapter.m" -o "$BIN"
"$BIN" "$1"
