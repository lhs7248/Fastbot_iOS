#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
BIN=$(mktemp /tmp/fastbot-guard.XXXXXX)
trap 'rm -f "$BIN"' EXIT
clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBExplorationGuard.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/scroll_test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBExplorationGuard.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/semantic_test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBExplorationGuard.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/noeffect_test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBExplorationGuard.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/backtrack_test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBExplorationGuard.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -framework ImageIO -framework CoreGraphics -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/obstruction_test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBTreeAdapter.m" -o "$BIN"
"$BIN" "$@"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/graph_test.m" "$ROOT/Fastbot-iOS/SourceEngine/FBExplorationGraph.m" "$ROOT/Fastbot-iOS/SourceEngine/FBTreeAdapter.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/interaction_test.m" -o "$BIN"
"$BIN"

clang -fobjc-arc -framework Foundation -I "$ROOT/Fastbot-iOS/SourceEngine" "$ROOT/tools/source-guard/clock_test.m" -o "$BIN"
"$BIN"
