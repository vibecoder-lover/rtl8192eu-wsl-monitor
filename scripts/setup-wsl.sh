#!/usr/bin/env bash
# Build the patched rtl8xxxu driver (monitor mode + packet injection) for the
# running WSL2 kernel. Run as root inside the WSL2 distro:
#   wsl -d kali-linux -u root -- bash scripts/setup-wsl.sh
set -euo pipefail

WORKDIR="${RTL8XXXU_WORKDIR:-/opt/rtl8xxxu-wsl}"
CC="${CC:-gcc-13}"
JOBS="${JOBS:-$(nproc)}"
UPSTREAM_URL="https://github.com/niko3x/rtl8xxxu-dkms.git"
UPSTREAM_COMMIT="3955a93526e81bcbea592b099fe5afccdb039a1d"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root: wsl -d kali-linux -u root -- bash $0"
command -v apt-get >/dev/null || die "this script targets Debian/Kali; install the dependencies manually on other distros"

KREL="$(uname -r)"
KTAG="linux-msft-wsl-${KREL%-microsoft-standard-WSL2}"
[ "$KTAG" != "linux-msft-wsl-$KREL" ] || die "kernel '$KREL' does not look like a WSL2 kernel"
KSRC="$WORKDIR/linux-src"
DKMS="$WORKDIR/rtl8xxxu-dkms"
FW="/lib/firmware/rtlwifi/rtl8192eu_nic.bin"

log "WSL2 kernel $KREL (source tag $KTAG)"
log "Workspace $WORKDIR"

mkdir -p "$WORKDIR"

log "Installing packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
	gcc-13 build-essential make bison flex libssl-dev libelf-dev bc kmod dwarves \
	python3 git curl ca-certificates firmware-realtek \
	aircrack-ng iw wireless-tools usbutils macchanger >/dev/null
command -v "$CC" >/dev/null || die "compiler '$CC' not found (set CC=gcc or install it)"

# --- 1. WSL2 kernel source + Module.symvers ---------------------------------
build_module() {
	make -C "$KSRC" M="$DKMS/src" CC="$CC" \
		CONFIG_RTL8XXXU=m CONFIG_RTL8XXXU_UNTESTED=y modules
}

if [ ! -s "$KSRC/Module.symvers" ]; then
	if [ ! -d "$KSRC" ]; then
		log "Downloading kernel source for $KTAG"
		curl -L --fail --retry 3 -o "$WORKDIR/$KTAG.tar.gz" \
			"https://github.com/microsoft/WSL2-Linux-Kernel/archive/refs/tags/$KTAG.tar.gz"
		tar -xzf "$WORKDIR/$KTAG.tar.gz" -C "$WORKDIR"
		mv "$WORKDIR/WSL2-Linux-Kernel-$KTAG" "$KSRC"
	fi
	[ -r /proc/config.gz ] || die "/proc/config.gz not readable (kernel lacks CONFIG_IKCONFIG_PROC)"
	zcat /proc/config.gz > "$KSRC/.config"
	make -C "$KSRC" CC="$CC" olddefconfig
	log "Building kernel modules (generates Module.symvers, this takes a while)"
	make -C "$KSRC" CC="$CC" -j"$JOBS" modules
else
	log "Kernel modules already built in $KSRC, skipping kernel build"
fi

# --- 2. Driver source --------------------------------------------------------
if [ ! -d "$DKMS/.git" ]; then
	log "Cloning rtl8xxxu-dkms"
	git clone -q "$UPSTREAM_URL" "$DKMS"
fi
git -C "$DKMS" checkout -q "$UPSTREAM_COMMIT" 2>/dev/null ||
	log "warning: could not check out pinned commit $UPSTREAM_COMMIT, using current tree"

# --- 3. Patches --------------------------------------------------------------
log "Applying Linux 6.18 API backports"
python3 "$SCRIPT_DIR/patch_core.py" "$DKMS"

if [ ! -f "$FW" ]; then
	FW="/usr/lib/firmware/rtlwifi/rtl8192eu_nic.bin"
fi
[ -f "$FW" ] || die "firmware not found (install firmware-realtek); expected /lib/firmware/rtlwifi/rtl8192eu_nic.bin"

log "Embedding firmware fallback from $FW"
python3 "$SCRIPT_DIR/patch_fw_embed.py" "$DKMS" "$FW"

# --- 4. Build module, sync CRCs, rebuild -------------------------------------
log "Building rtl8xxxu.ko (first pass)"
build_module

log "Syncing symbol CRCs with the running kernel"
python3 "$SCRIPT_DIR/sync_symvers.py" "$KSRC" "$DKMS/src/rtl8xxxu.ko" "$CC" "$JOBS"

log "Rebuilding rtl8xxxu.ko with synced CRCs"
make -C "$KSRC" M="$DKMS/src" CC="$CC" clean >/dev/null
rm -f "$DKMS"/src/*.o "$DKMS"/src/*.ko "$DKMS"/src/.*.cmd
build_module

log "Building test tools"
make -C "$DKMS/tools" >/dev/null

KO="$DKMS/src/rtl8xxxu.ko"
log "Done"
echo "module:   $KO"
echo "vermagic: $(modinfo -F vermagic "$KO")"
cat <<EOF

Next steps (as root in WSL2):
  bash $SCRIPT_DIR/start-monitor.sh     # load module + monitor mode on channel 6
  bash $SCRIPT_DIR/start-monitor.sh 11  # monitor mode on channel 11
  bash $SCRIPT_DIR/test-inject.sh       # injection smoke test (TX status echoes)
EOF
