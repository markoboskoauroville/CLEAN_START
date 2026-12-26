#!/bin/bash
# The built app on dummies (until v11 these were steps of the GitHub build): MAINTENANCE judged on a saved picture, CLEAN on a dummy home.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$PWD/build/Clean Start (Mantra).app/Contents/MacOS/Clean Start (Mantra)"
R=$(mktemp -d); trap 'rm -rf "$R"' EXIT
swiftc -swift-version 5 -parse-as-library -o "$R/maint" app/Maintenance.swift tests/MaintenanceTests.swift
"$R/maint" tests/fixtures/case-15-12-2026.json
CLEANSTART_TEST_PREFIX=com.mantra.cleanstart.testdummy. CLEANSTART_STATE_DIR="$R/cs" "$BIN" --maintain --inputs tests/fixtures/case-15-12-2026.json > "$R/m.txt"
grep -q "Found 5, fixed 0" "$R/m.txt"; test -f "$R/cs/would-run-maintain.sh"
H="$R/h"; T="$R/t"; P="$H/Library/Application Support/Google/Chrome/Default"
mkdir -p "$H/Library/Caches/x" "$P/Cache" "$P/Service Worker/CacheStorage" "$P/Local Storage" "$T/claude-501/s" "$H/.Trash"
gone=("$H/Library/Caches/x/a" "$P/Cache/b" "$P/Service Worker/CacheStorage/c" "$T/claude-501/s/d")
stay=("$P/Cookies" "$P/Login Data" "$P/History" "$P/Local Storage/l" "$H/.Trash/trash")
for f in "${gone[@]}" "${stay[@]}"; do head -c 1048576 /dev/zero > "$f"; done
export CLEANSTART_CLEAN_HOME="$H" CLEANSTART_CLEAN_TMP="$T"
"$BIN" --clean-temp --dry | grep -q "Dry run"; test -f "${gone[0]}"
"$BIN" --clean-temp | grep -q "Freed"
for f in "${gone[@]}"; do test ! -e "$f"; done
for f in "${stay[@]}"; do test -f "$f"; done
echo "built app: MAINTENANCE and CLEAN on dummies OK"
