#!/usr/bin/env bash
# The client assets (aiml spec/44_7) are not in the repository: they lie as
# single files in kontor's generic store under cosmos/assets/.  This fetches
# them into ./assets with their directory layout, each checked against the
# X-Checksum-Sha256 kontor answers with.
#
#   AIML_KONTOR_URL     kontor (required; without it nothing is fetched, exit 2)
#   AIML_KONTOR_CA      PEM text of kontor's CA
#   AIML_KONTOR_TOKEN   only if kontor refuses anonymous reads
#   ASSET_PREFIX        default cosmos/assets
#
# Usage: fetch-assets.sh [target-dir]      (default: assets)
set -euo pipefail

DEST="${1:-assets}"
PREFIX="${ASSET_PREFIX:-cosmos/assets}"
[ -n "${AIML_KONTOR_URL:-}" ] || { echo "fetch-assets: no AIML_KONTOR_URL"; exit 2; }
url="${AIML_KONTOR_URL%/}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
args=(-fsS --retry 3 --connect-timeout 15 --max-time 600)
if [ -n "${AIML_KONTOR_CA:-}" ]; then
    printf '%s\n' "$AIML_KONTOR_CA" > "$tmp/ca.pem"
    args+=(--cacert "$tmp/ca.pem")
fi
if [ -n "${AIML_KONTOR_TOKEN:-}" ]; then
    (umask 077; printf 'Authorization: Bearer %s\n' "$AIML_KONTOR_TOKEN" > "$tmp/auth.hdr")
    args+=(-H @"$tmp/auth.hdr")
fi

curl "${args[@]}" "$url/api/v1/list/generic?prefix=$PREFIX&recursive=1&limit=1000" > "$tmp/list.json"
mapfile -t paths < <(jq -r '.. | .path? // empty' "$tmp/list.json" | grep "^$PREFIX/" | sort -u)
[ ${#paths[@]} -gt 0 ] || { echo "fetch-assets: nothing below $PREFIX/"; exit 1; }

n=0
for p in "${paths[@]}"; do
    rel="${p#"$PREFIX"/}"
    case "$rel" in ''|/*|*..*) echo "fetch-assets: refusing path '$p'"; exit 1 ;; esac
    mkdir -p "$DEST/$(dirname "$rel")"
    curl "${args[@]}" -D "$tmp/head" -o "$DEST/$rel" "$url/generic/$p"
    want="$(tr -d '\r' < "$tmp/head" | sed -n 's/^[Xx]-[Cc]hecksum-[Ss]ha256: *//p' | tail -1)"
    got="$(sha256sum "$DEST/$rel" | cut -d' ' -f1)"
    if [ -n "$want" ] && [ "$want" != "$got" ]; then
        echo "fetch-assets: $p sha256 $got, kontor says $want"; exit 1
    fi
    n=$((n + 1))
done
echo "fetch-assets: $n files from kontor $PREFIX/ into $DEST/"
