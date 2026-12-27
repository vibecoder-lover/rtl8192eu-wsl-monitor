#!/usr/bin/env bash
# Injection smoke test: capture (TX status echoes) + inject on the monitor
# interface using the upstream test tools cloned by setup-wsl.sh.
# Over-the-air verification needs a second radio in monitor mode on the same
# channel; this test proves frames pass through mac80211's TX path.
set -euo pipefail

WORKDIR="${RTL8XXXU_WORKDIR:-/opt/rtl8xxxu-wsl}"
TOOLS="$WORKDIR/rtl8xxxu-dkms/tools"
IFACE="${IFACE:-wlan0}"
COUNT="${1:-20}"
OUT="/tmp/rtl8xxxu-capture.out"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root: wsl -d kali-linux -u root -- bash $0"
[ -x "$TOOLS/inject" ] && [ -x "$TOOLS/capture" ] || die "test tools missing; run setup-wsl.sh first"
[ -d "/sys/class/net/$IFACE" ] || die "interface $IFACE not found (set IFACE=...)"

# usage: inject IFACE COUNT [[w][s]MCS|L<500kbps>|-1] [DST BSSID]
"$TOOLS/capture" "$IFACE" 6 > "$OUT" 2>&1 &
CPID=$!
sleep 1
NOACK=1 "$TOOLS/inject" "$IFACE" "$COUNT" -1
wait "$CPID"
cat "$OUT"
