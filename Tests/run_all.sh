#!/bin/bash
# Runs every automated test that needs no root:
#   1. Swift unit tests for IPKillSwitchCore (trigger rules, consensus, firewall plans, parsers, persistence)
#   2. Privileged-helper tests (rule generation parsed by the real pf grammar, injection rejection)
#   3. Shell syntax of every script
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "### 1/3 Swift unit tests"
swift test

echo
echo "### 2/3 Helper tests"
bash tests/helper_tests.sh

echo
echo "### 3/3 Script syntax"
for f in build_app.sh restore_network.sh tests/*.sh Resources/*.sh; do
  bash -n "$f" && echo "  ok   $f"
done

echo
echo "All automated tests passed."
