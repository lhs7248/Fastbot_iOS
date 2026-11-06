#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
bin=$(mktemp /tmp/fastbot-endurance.XXXXXX)
trap 'rm -f "$bin"' EXIT
clang -fobjc-arc -framework Foundation -I Fastbot-iOS/SourceEngine Fastbot-iOS/SourceEngine/FBExplorationGuard.m tools/source-endurance/test.m -o "$bin"
"$bin"
