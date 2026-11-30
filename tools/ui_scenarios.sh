#!/usr/bin/env bash
# GUI-Szenarien (test/ui/*.aiml, aiml spec/44_9, @ui_test) per JIT ausfuehren.
#
#   tools/ui_scenarios.sh [szenario.aiml ...]
#
# Braucht ein X-Display: ohne DISPLAY startet das Skript selbst ein Xvfb.
# In der CI laeuft es unter `xvfb-run -a`.  Jedes Szenario laeuft einmal ueber
# den Kanal "post" (im Prozess) und einmal ueber "os" (XTEST auf diesem
# Display); UI_TEST_CHANNELS="post" beschraenkt das.
#
# Ausgabe: logs/ui/<name>.<kanal>.log und die Screenshots der Szenarien.
set -uo pipefail
cd "$(dirname "$0")/.."

AIML="${AIML:-aiml}"
OUT="${UI_OUT:-logs/ui}"
CHANNELS="${UI_TEST_CHANNELS:-post os}"
TIMEOUT="${UI_TIMEOUT:-180}"
mkdir -p "$OUT"

if [ -z "${DISPLAY:-}" ]; then
    Xvfb :99 -screen 0 1280x720x24 > "$OUT/xvfb.log" 2>&1 &
    XPID=$!
    trap 'kill $XPID 2>/dev/null' EXIT
    export DISPLAY=:99
    sleep 1
fi

# Die Client-Assets (assets/) liegen nicht im Repo, sondern in kontor
# (cosmos/assets/, geholt von .github/ci/fetch-assets.sh).  Fehlen sie, legt
# das Skript Platzhalter mit denselben Stems an (aiml spec/44_7): einfarbige
# PNGs, DejaVu als Schrift, leere Daten -- genug fuer Verdrahtung und Zustand,
# nicht fuer das Aussehen.
ASSET_DIR=assets
if [ -d "$ASSET_DIR" ]; then
    echo "assets: $ASSET_DIR/ ($(find "$ASSET_DIR" -type f | wc -l) files)"
else
    echo "assets: placeholders (no assets/)"
    ASSET_DIR="$OUT/assets-stub"
    mkdir -p "$ASSET_DIR"
    python3 -I - "$ASSET_DIR" <<'PY'
import struct, sys, zlib, pathlib
out = pathlib.Path(sys.argv[1])
def png(path, w, h, rgba):
    raw = b"".join(b"\x00" + bytes(rgba) * w for _ in range(h))
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
for stem, rgba in {"cosmos_logo": (40, 70, 110, 255), "icon_remove_cross": (200, 80, 80, 255),
                   "stone_tileable_button_texture": (70, 70, 80, 255), "mini_border_button2": (120, 140, 170, 255)}.items():
    png(out / f"{stem}.png", 64, 64, rgba)
(out / "build_version.txt").write_text("ui-scenario\n")
(out / "languages.json").write_text('["en"]\n')
(out / "vocab.json").write_text("{}\n")
PY
    for pair in ui:DejaVuSans.ttf mono:DejaVuSansMono.ttf; do
        src="$(find /usr/share/fonts -name "${pair#*:}" 2>/dev/null | head -n 1)"
        [ -n "$src" ] || { echo "font ${pair#*:} not found (apt: fonts-dejavu-core)"; exit 1; }
        cp "$src" "$ASSET_DIR/${pair%%:*}.ttf"
    done
fi
ASSETS=(--asset-roots="$ASSET_DIR")

SCEN=("$@")
if [ ${#SCEN[@]} -eq 0 ]; then
    for f in test/ui/*.aiml; do
        grep -q '^# Requires: library' "$f" || SCEN+=("$f")
    done
fi

export AIML_STRICT_TOPLEVEL=1
failed=0
for scn in "${SCEN[@]}"; do
    name="$(basename "$scn" .aiml)"
    for ch in $CHANNELS; do
        log="$OUT/$name.$ch.log"
        UI_TEST_CHANNEL="$ch" UI_SHOTS="$OUT/$name.$ch" \
            timeout "$TIMEOUT" "$AIML" "${ASSETS[@]}" "$scn" > "$log" 2>&1
        rc=$?
        if [ $rc -eq 0 ]; then
            # The library's own verdict: steps and hits, or a SKIP (no XTEST).
            printf '[ PASS ] %s (%s) %s\n' "$name" "$ch" "$(grep -E '^ui_test (PASS|SKIP)' "$log" | tail -n 1)"
        else
            printf '[ FAIL ] %s (%s) rc=%s\n' "$name" "$ch" "$rc"
            tail -n 60 "$log"
            failed=1
        fi
    done
done
exit $failed
