#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift run G102KitTests && swift run KeyRemapKitTests && swift run SystemStatsKitTests && swift run CleanerKitTests && swift run CursorKitTests
