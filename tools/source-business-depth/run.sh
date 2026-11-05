#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
RUN="$(mktemp -d /tmp/fastbot-business.XXXXXX)"
trap 'rm -rf "$RUN"' EXIT
clang -fobjc-arc -framework Foundation -I Fastbot-iOS/SourceEngine Fastbot-iOS/SourceEngine/FBBusinessDepth.m Fastbot-iOS/SourceEngine/FBReadOnlyPolicy.m Fastbot-iOS/SourceEngine/FBTreeAdapter.m tools/source-business-depth/test.m -o "$RUN/test"
"$RUN/test"
