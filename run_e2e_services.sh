#!/usr/bin/env bash
# Abnahme doc/spec/116: Dienste laufen WIRKLICH dauerhaft auf Agenten.
#   ./run_e2e_services.sh [--run-only]
#
# Drei Agenten, ein Server.  Geprueft am laufenden System:
#   1  zwei Kopien verteilen sich auf zwei Agenten (F116-5)
#   2  ein abstuerzender Dienst wird neu gestartet, mit Wartefrist (F116-12)
#   3  Agent weg: seine Kopie laeuft nach Ablauf des Lehens auf dem dritten (F116-10)
#   4  der Agent kommt zurueck und stoppt seine verwaiste Kopie (F116-8, F116-11)
#   5  verkleinern stoppt die ueberzaehlige Kopie (F116-16)
#   6  loeschen raeumt alles ab (F116-18)
# Mit bwrap auf dem Rechner laufen die Kopien im Sandkasten wie Schritte; ohne
# (oder COSMOS_E2E_DIRECT=1) mit --in-container 1, also direkt.
set -uo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8803}"
URL="ws://127.0.0.1:${PORT}"
WORK="$PWD/.e2e_svc"
LOGS="$PWD/logs"
# Ein Schlaf mit eigener Dauer: so zaehlt pgrep genau einen Prozess je Kopie,
# ob direkt oder im Sandkasten (dort stehen bwrap und sh davor).
NAP="600.$$"

if [ "${1:-}" != "--run-only" ]; then
    # shellcheck disable=SC1091
    [ -n "${AIML:-}" ] || [ ! -f ../../aimlvenv/env ] || . ../../aimlvenv/env
    for cfg in exodus-cosmosd.json exodus-agent.json exodus-test-enroll.json exodus-test-e2esvc.json; do
        echo "=== building $cfg ==="
        aiml build -c "$cfg" || { echo "BUILD FAILED: $cfg"; exit 1; }
    done
fi
for bin in cosmosd agent e2e_enroll e2e_services; do
    [ -x "./$bin" ] || { echo "missing ./$bin — ohne --run-only starten"; exit 1; }
done

mkdir -p "$LOGS"; rm -rf "$WORK"; mkdir -p "$WORK"
cp cosmosd agent e2e_enroll e2e_services "$WORK/"

DAEMON_PID=""
declare -A APID
cleanup() {
    for a in "${!APID[@]}"; do kill "${APID[$a]}" 2>/dev/null; done
    [ -n "$DAEMON_PID" ] && kill "$DAEMON_PID" 2>/dev/null
    pkill -xf "sleep $NAP" 2>/dev/null
    wait 2>/dev/null
}
trap cleanup EXIT

cd "$WORK"
export AIONDB_PATH="$WORK/aiondb"
COSMOS_BIND="$URL" ./cosmosd > "$LOGS/e2esvc_cosmosd.log" 2>&1 &
DAEMON_PID=$!
for _ in $(seq 1 50); do
    grep -q "listening on" "$LOGS/e2esvc_cosmosd.log" 2>/dev/null && break
    sleep 0.2
done
AGENT_TOKEN=$(COSMOS_E2E_URL="$URL" ./e2e_enroll 2>"$LOGS/e2esvc_enroll.log")
[ -n "$AGENT_TOKEN" ] || { echo "[e2esvc] FAIL — kein Agent-Token"; tail -5 "$LOGS/e2esvc_enroll.log"; exit 1; }

BWRAP="${COSMOS_BWRAP:-$(command -v bwrap || true)}"
if [ -n "$BWRAP" ] && [ "${COSMOS_E2E_DIRECT:-0}" != "1" ]; then
    MODE=(--bwrap-path "$BWRAP"); echo "[e2esvc] Kopien im Sandkasten ($BWRAP)"
else
    MODE=(--in-container 1); echo "[e2esvc] Kopien direkt (--in-container 1)"
fi
start_agent() {  # eigenes Verzeichnis und eigene Ablage je Agent
    local name="$1"
    mkdir -p "$WORK/$name"
    ( cd "$WORK/$name" && AIONDB_PATH="$WORK/$name/aiondb" COSMOS_AGENT_TOKEN="$AGENT_TOKEN" \
        exec ../agent --exec-url "$URL" --agent-id "$name" --labels linux "${MODE[@]}" --work-root "$WORK/$name/steps" \
        >> "$LOGS/e2esvc_$name.log" 2>&1 ) &
    APID[$name]=$!
}
for a in svc-a svc-b svc-c; do : > "$LOGS/e2esvc_$a.log"; start_agent "$a"; done

svc() { COSMOS_E2E_URL="$URL" ./e2e_services 2>>"$LOGS/e2esvc_client.log"; }
listing() { COSMOS_SVC_OP=list svc; }
alive() { local n; n=$(pgrep -xfc "sleep $NAP" 2>/dev/null); echo "${n:-0}"; }
RC=0
ok()   { echo "[e2esvc] ok   $*"; }
fail() { echo "[e2esvc] FAIL $*"; RC=1; }
wait_for() {  # wait_for <sekunden> <bash-bedingung>
    local limit="$1" cond="$2" t=0
    while [ "$t" -lt "$((limit * 2))" ]; do
        eval "$cond" && return 0
        sleep 0.5; t=$((t + 1))
    done
    return 1
}
running_count() { listing | awk -v s="$1/" '$1=="rep" && index($2,s)==1 && $3=="running"' | wc -l; }
agents_of() { listing | awk -v s="$1/" '$1=="rep" && index($2,s)==1 && $3=="running" {print $4}' | sort -u | wc -l; }

# 1 ── zwei Kopien, zwei Agenten ───────────────────────────────────────────
COSMOS_SVC_OP=apply COSMOS_SVC_NAME=web COSMOS_SVC_REPLICAS=2 COSMOS_SVC_LABELS=linux \
    COSMOS_SVC_CMD="echo up \$COSMOS_REPLICA on \$COSMOS_AGENT; exec sleep $NAP" svc >/dev/null \
    || fail "apply web"
if wait_for 30 '[ "$(running_count web)" -eq 2 ]'; then ok "web: 2 Kopien laufen"; else fail "web laeuft nicht zweimal"; listing; fi
[ "$(agents_of web)" -eq 2 ] && ok "auf zwei verschiedenen Agenten (spread)" || fail "beide Kopien auf einem Agenten"
wait_for 10 '[ "$(alive)" -eq 2 ]' && ok "zwei Prozesse auf dem Rechner" || fail "Prozesse: $(alive), erwartet 2"
grep -rq "up web/0 on svc-" "$WORK"/svc-*/steps/services/web_0/out 2>/dev/null \
    && ok "die Kopie kennt sich (COSMOS_REPLICA, COSMOS_AGENT)" || fail "keine Ausgabe von web/0"

# 2 ── Absturzschleife ─────────────────────────────────────────────────────
COSMOS_SVC_OP=apply COSMOS_SVC_NAME=crashy COSMOS_SVC_REPLICAS=1 COSMOS_SVC_CMD="echo crash; exit 3" svc >/dev/null \
    || fail "apply crashy"
if wait_for 40 '[ "$(listing | awk '"'"'$2=="crashy/0" {print $5}'"'"')" -ge 2 ] 2>/dev/null'; then
    ok "crashy wurde mehrfach neu gestartet"
else fail "crashy nicht neu gestartet"; listing; fi
listing | awk '$2=="crashy/0" && $7==3' | grep -q . && ok "Rueckgabewert 3 steht an der Kopie" || fail "last_exit von crashy"
COSMOS_SVC_OP=delete COSMOS_SVC_NAME=crashy svc >/dev/null

# 3 ── ein Agent faellt aus ────────────────────────────────────────────────
VICTIM=$(listing | awk '$2=="web/0" {print $4}')
echo "[e2esvc] web/0 laeuft auf $VICTIM — der Agent wird abgeschossen (kill -9)"
kill -9 "${APID[$VICTIM]}" 2>/dev/null; wait "${APID[$VICTIM]}" 2>/dev/null; unset "APID[$VICTIM]"
if wait_for 60 '[ "$(listing | awk '"'"'$2=="web/0" && $3=="running" {print $4}'"'"')" != "" ] && [ "$(listing | awk '"'"'$2=="web/0" {print $4}'"'"')" != "$VICTIM" ]'; then
    ok "web/0 laeuft wieder, auf einem anderen Agenten (F116-10)"
else fail "web/0 wurde nicht neu vergeben"; listing; fi
[ "$(agents_of web)" -eq 2 ] && ok "weiter auf zwei Agenten" || fail "Verteilung nach Ausfall"
[ "$(alive)" -eq 3 ] && ok "die verwaiste Kopie lebt noch (der Agent ist ja weg)" || echo "[e2esvc] Hinweis: $(alive) Prozesse"

# 4 ── der Agent kommt zurueck und raeumt seine verwaiste Kopie ab ───────
start_agent "$VICTIM"
wait_for 40 '[ "$(alive)" -eq 2 ]' && ok "$VICTIM stoppt seine verwaiste Kopie (F116-8)" || fail "verwaiste Kopie laeuft weiter: $(alive) Prozesse"
grep -q "server says stop" "$LOGS/e2esvc_$VICTIM.log" && ok "der Agent nennt den Grund" || fail "kein Stopp im Protokoll von $VICTIM"

# 5 ── verkleinern ─────────────────────────────────────────────────────────
COSMOS_SVC_OP=apply COSMOS_SVC_NAME=web COSMOS_SVC_REPLICAS=1 COSMOS_SVC_LABELS=linux \
    COSMOS_SVC_CMD="echo up \$COSMOS_REPLICA on \$COSMOS_AGENT; exec sleep $NAP" svc >/dev/null
wait_for 40 '[ "$(alive)" -eq 1 ] && ! listing | grep -q "^rep web/1 "' && ok "auf 1 verkleinert, web/1 ist weg" || { fail "verkleinern"; listing; }
[ "$(running_count web)" -eq 1 ] && ok "web/0 laeuft weiter" || fail "web/0 nach dem Verkleinern"

# 6 ── loeschen ────────────────────────────────────────────────────────────
COSMOS_SVC_OP=delete COSMOS_SVC_NAME=web svc >/dev/null
wait_for 40 '[ "$(alive)" -eq 0 ] && [ -z "$(listing)" ]' && ok "geloescht: kein Dienst, kein Prozess" || { fail "loeschen"; listing; }

echo "========================================================"
if [ "$RC" -eq 0 ]; then echo "[e2esvc] PASS"; else echo "[e2esvc] FAIL — logs in logs/e2esvc_*.log"; fi
exit "$RC"
