#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
RUN="$(mktemp -d /tmp/fastbot-readonly.XXXXXX)"
trap 'rm -rf "$RUN"' EXIT
clang -fobjc-arc -framework Foundation -I Fastbot-iOS/SourceEngine Fastbot-iOS/SourceEngine/FBTreeAdapter.m Fastbot-iOS/SourceEngine/FBReadOnlyPolicy.m tools/source-readonly/test.m -o "$RUN/test"
"$RUN/test"
