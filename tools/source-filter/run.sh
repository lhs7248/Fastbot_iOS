#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d /tmp/fastbot-filter-test.XXXXXX)
trap 'rm -rf "$work"' EXIT
clang -fobjc-arc -framework Foundation -I Fastbot-iOS/SourceEngine Fastbot-iOS/SourceEngine/FBTreeAdapter.m Fastbot-iOS/SourceEngine/FBReadOnlyPolicy.m tools/source-filter/test.m -o "$work/filter"
"$work/filter" "$@"
clang -fobjc-arc -framework Foundation -I Fastbot-iOS/SourceEngine Fastbot-iOS/SourceEngine/FBExplorationGuard.m tools/source-filter/feedback_test.m -o "$work/feedback"
"$work/feedback"
