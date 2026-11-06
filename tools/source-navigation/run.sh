#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d /tmp/fastbot-navigation-test.XXXXXX)
trap 'rm -rf "$work"' EXIT
clang -fobjc-arc -framework Foundation -I Fastbot-iOS/SourceEngine Fastbot-iOS/SourceEngine/FBTreeAdapter.m Fastbot-iOS/SourceEngine/FBReadOnlyPolicy.m tools/source-navigation/test.m -o "$work/test"
"$work/test"

PYTHONDONTWRITEBYTECODE=1 python3 tools/source-navigation/test_lookup.py
