#!/usr/bin/env bash
# Load the patched rtl8xxxu module and put the adapter into monitor mode.
# Usage (as root): start-monitor.sh [channel]   (channel 0 = leave unchanged)
set -euo pipefail

WORKDIR="${RTL8XXXU_WORKDIR:-/opt/rtl8xxxu-wsl}"
CHANNEL="${1:-6}"
KO="$WORKDIR/rtl8xxxu-dkms/src/rtl8xxxu.ko"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root: wsl -d kali-linux -u root -- bash $0"
[ -f "$KO" ] || die "module not found: $KO (run setup-wsl.sh first)"

modprobe mac80211
modprobe led-class

if ! lsmod | grep -q '^rtl8xxxu '; then
	insmod "$KO"
fi

# Wait for the interface: probe + firmware download takes a few seconds.
IFACE="${IFACE:-}"
for _ in $(seq 1 30); do
	if [ -z "$IFACE" ]; then
		for node in /sys/class/net/wlan*; do
			if [ -e "$node" ]; then
				IFACE="${node##*/}"
				break
			fi
		done
	fi
	if lsmod | grep -q '^rtl8xxxu ' && [ -n "$IFACE" ]; then
		break
	fi
	sleep 1
done
[ -n "$IFACE" ] || die "no wlan interface appeared; check: dmesg | tail -30"

ip link set "$IFACE" down
iw dev "$IFACE" set type monitor
ip link set "$IFACE" up
if [ "$CHANNEL" != "0" ]; then
	iw dev "$IFACE" set channel "$CHANNEL"
fi
iw dev "$IFACE" info
