#!/usr/bin/env bash
# The step cache contract (test/test_step_cache.aiml, store_case) against a
# live kontor: cosmos.cache.KontorStepCache → ufo.kit.KontorStepStore.
#
#   KONTOR_BIN=../kontor/kontor test/run_kontor_step_cache.sh
#   (or KONTOR_DIR=../kontor to run kontor.aiml with aiml)
set -uo pipefail
cd "$(dirname "$0")/.."
KONTOR_DIR="${KONTOR_DIR:-../kontor}"
PORT="${PORT:-$((18500 + RANDOM % 100))}"
WORK="$(mktemp -d)"; PID=""
trap '[ -n "$PID" ] && kill "$PID" 2>/dev/null; rm -rf "$WORK"' EXIT
TOKEN=$(head -c 32 /dev/urandom | sha256sum | cut -d' ' -f1)
if [ -n "${KONTOR_BIN:-}" ]; then
    (KONTOR_ADMIN_TOKEN="$TOKEN" exec "$KONTOR_BIN" "$PORT" "$WORK/data" > "$WORK/kontor.log" 2>&1) & PID=$!
elif [ -f "$KONTOR_DIR/kontor.aiml" ]; then
    (cd "$KONTOR_DIR" && KONTOR_ADMIN_TOKEN="$TOKEN" AIML_MEM_V3=1 exec aiml kontor.aiml -- "$PORT" "$WORK/data" > "$WORK/kontor.log" 2>&1) & PID=$!
else
    echo "SKIP: no kontor (KONTOR_BIN or KONTOR_DIR)"; exit 0
fi
for _ in $(seq 150); do curl -s -o /dev/null "http://127.0.0.1:$PORT/api/health" && break; sleep 0.2; done
curl -s -o /dev/null "http://127.0.0.1:$PORT/api/health" || { echo "FAIL kontor did not start"; tail -20 "$WORK/kontor.log"; exit 1; }
[ "${1:-}" = "--no-build" ] || aiml build -c exodus-test-stepcache.json || { echo "BUILD FAILED"; exit 1; }
COSMOS_STEP_REGISTRY="http://127.0.0.1:$PORT" COSMOS_STEP_TOKEN="$TOKEN" ./test_step_cache
