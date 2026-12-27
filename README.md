# RTL8192EU monitor mode & packet injection for WSL2

Use a Realtek **RTL8192EU** USB Wi-Fi adapter (tested: TP-Link TL-WN823N v2/v3,
USB ID `2357:0109`) in **monitor mode** and for **packet injection** inside
WSL2 Kali Linux.

Windows has no monitor mode, so the adapter is handed to WSL2 with
[usbipd-win](https://github.com/dorssel/usbipd-win) and driven by a patched
[`rtl8xxxu`](https://github.com/niko3x/rtl8xxxu-dkms) driver built against the
exact source of the running WSL2 kernel.

Tested on:

| Component | Version |
|---|---|
| Adapter | TP-Link TL-WN823N v2/v3 (`2357:0109`), RTL8192EU rev B (SMIC) |
| Host | Windows 11, usbipd-win 5.3.0 |
| Distro | Kali Linux (WSL2) |
| Kernel | `6.18.33.2-microsoft-standard-WSL2` |
| Compiler | `gcc-13` (Debian 13.5.0) |

## What the setup does

1. Passes the USB adapter into WSL2 with usbipd-win (`usbipd bind`, once).
2. Downloads the WSL2 kernel source matching `uname -r`, builds kernel modules
   with the running kernel's config and produces `Module.symvers`
   (needed because WSL2 kernels have `CONFIG_MODVERSIONS=y`).
3. Clones [niko3x/rtl8xxxu-dkms](https://github.com/niko3x/rtl8xxxu-dkms) at a
   pinned commit: upstream `rtl8xxxu` plus the monitor mode / packet injection
   and TX rate/retry patches.
4. Applies `scripts/patch_core.py` — backports the driver from the Linux 7.x
   API it targets to the 6.18 API (`ieee80211_mgmt` action union,
   `IEEE80211_MIN_ACTION_SIZE()`, two-argument `kmalloc_obj()`/`kzalloc_obj()`).
5. Applies `scripts/patch_fw_embed.py` — embeds `rtl8192eu_nic.bin` into the
   module as a fallback. The WSL2 kernel's init-namespace firmware loader
   cannot see `/lib/firmware` of the distro (`Direct firmware load ... failed
   with error -2`), so the driver falls back to the built-in copy. The firmware
   blob is **not** part of this repository; it is read on your machine from the
   `firmware-realtek` package at build time.
6. Builds `rtl8xxxu.ko`, checks/syncs symbol CRCs with `Module.symvers`
   (`scripts/sync_symvers.py`) and rebuilds it, so `insmod` succeeds against
   the running kernel.
7. Builds the two small test tools from the upstream repo (`tools/inject`,
   `tools/capture`).

## Requirements

- Windows 10/11 with WSL2 and a Debian-based distro (tested on Kali Linux).
- [usbipd-win](https://github.com/dorssel/usbipd-win) on Windows:
  `winget install usbipd`
- An RTL8192EU USB adapter plugged into the Windows host.
- `setup-wsl.sh` installs the WSL side dependencies itself (`gcc-13`,
  kernel build deps, `firmware-realtek`, `iw`, `aircrack-ng`, `usbutils`, ...).
- ~10 GB disk, 4 GB RAM (more is better) and 10–40 minutes for the kernel build.

## Quick start

### 1. Windows: share and attach the adapter

```powershell
# One-time, in an elevated PowerShell: share the adapter with WSL.
usbipd list                         # find the BUSID of "TP-Link ... 2357:0109"
usbipd bind --busid 1-5             # replace 1-5 with your BUSID (admin only, once)

# Every time WSL restarted / adapter re-plugged (not admin):
.\scripts\attach-usbipd.ps1         # auto-detects 2357:0109, or: -BusId 1-5
```

### 2. WSL2: build the driver

Clone inside the WSL filesystem (much faster than `/mnt/c` for kernel work):

```bash
cd ~
git clone https://github.com/vibecoder-lover/rtl8192eu-wsl-monitor.git
cd rtl8192eu-wsl-monitor

# run as root; works from any shell when the repo is cloned on Windows too:
wsl -d kali-linux -u root -- bash ~/rtl8192eu-wsl-monitor/scripts/setup-wsl.sh
```

If your distro has no root password (`sudo` prompts), use the `wsl -u root`
form above. Default build dir is `/opt/rtl8192eu-wsl` (override with
`RTL8XXXU_WORKDIR=...`, compiler with `CC=...`).

### 3. Put the adapter in monitor mode

```bash
wsl -d kali-linux -u root -- bash ~/rtl8192eu-wsl-monitor/scripts/start-monitor.sh
# channel is optional, default 6:
wsl -d kali-linux -u root -- bash ~/rtl8192eu-wsl-monitor/scripts/start-monitor.sh 11
```

Expected: `type monitor`, `channel 6 (2437 MHz)`, `txpower 20.00 dBm`.

### 4. Verify

```bash
# seeing real traffic:
wsl -d kali-linux -u root -- airodump-ng wlan0

# injection smoke test (TX status echoes from mac80211):
wsl -d kali-linux -u root -- bash ~/rtl8192eu-wsl-monitor/scripts/test-inject.sh
```

The smoke test prints `sent N/N frames` and the capture summary
(`tx status: N frames, N acked`). Because the same radio cannot hear its own
transmissions, verifying the frames **over the air** needs a second Wi-Fi
adapter in monitor mode on the same channel:

```bash
# second adapter in monitor mode on channel 6, then:
tools/capture wlan1 10 &          # inside /opt/rtl8192eu-wsl/rtl8xxxu-dkms
NOACK=1 tools/inject wlan0 20 3   # 20 frames at MCS 3
```

## What is in this repository

| Path | Purpose |
|---|---|
| `scripts/setup-wsl.sh` | End-to-end WSL2 build: kernel `Module.symvers`, disk clone, patches, module, tools |
| `scripts/patch_core.py` | Linux 6.18 API backport for `rtl8xxxu-dkms/src/core.c` |
| `scripts/patch_fw_embed.py` | Generates `src/rtl8192eu_fw.h` and wires the built-in firmware fallback |
| `scripts/sync_symvers.py` | Recompiles exporter objects and refreshes CRCs in `Module.symvers` |
| `scripts/start-monitor.sh` | Loads the module and switches the interface to monitor mode |
| `scripts/test-inject.sh` | `capture` + `inject` smoke test on the monitor interface |
| `scripts/attach-usbipd.ps1` | Windows helper to attach the adapter to WSL |
| `LICENSE` | GPL-2.0 |

Working directories after setup:

```
/opt/rtl8xxxu-wsl/linux-src/            WSL2 kernel source + Module.symvers
/opt/rtl8xxxu-wsl/rtl8xxxu-dkms/        patched driver source + tools/
/opt/rtl8xxxu-wsl/rtl8xxxu-dkms/src/rtl8xxxu.ko
/opt/rtl8xxxu-wsl/rtl8xxxu-dkms/tools/{inject,capture}
```

## Manual steps (what `setup-wsl.sh` automates)

```bash
# WSL2 kernel source for the running release
KREL=$(uname -r)                                   # 6.18.33.2-microsoft-standard-WSL2
KTAG="linux-msft-wsl-${KREL%-microsoft-standard-WSL2}"   # linux-msft-wsl-6.18.33.2
curl -LO "https://github.com/microsoft/WSL2-Linux-Kernel/archive/refs/tags/$KTAG.tar.gz"
tar xzf "$KTAG.tar.gz" && mv "WSL2-Linux-Kernel-$KTAG" linux-src && cd linux-src
zcat /proc/config.gz > .config
make CC=gcc-13 olddefconfig
make CC=gcc-13 -j"$(nproc)" modules                # creates Module.symvers

# patched driver
git clone https://github.com/niko3x/rtl8xxxu-dkms
cd rtl8xxxu-dkms && git checkout 3955a93526e81bcbea592b099fe5afccdb039a1d
python3 ../scripts/patch_core.py "$PWD"
python3 ../scripts/patch_fw_embed.py "$PWD" /lib/firmware/rtlwifi/rtl8192eu_nic.bin
make -C ../linux-src M="$PWD/src" CC=gcc-13 CONFIG_RTL8XXXU=m CONFIG_RTL8XXXU_UNTESTED=y modules

# if insmod later reports "disagrees about version of symbol", resync CRCs:
python3 ../scripts/sync_symvers.py ../linux-src "$PWD/src/rtl8xxxu.ko" gcc-13 "$(nproc)"
make -C ../linux-src M="$PWD/src" CC=gcc-13 clean
make -C ../linux-src M="$PWD/src" CC=gcc-13 CONFIG_RTL8XXXU=m CONFIG_RTL8XXXU_UNTESTED=y modules
```

Load at runtime:

```bash
modprobe mac80211 && modprobe led-class
insmod src/rtl8xxxu.ko
ip link set wlan0 down
iw dev wlan0 set type monitor
ip link set wlan0 up
iw dev wlan0 set channel 6
```

## Troubleshooting

- **`insmod: Invalid module format` / `vermagic` mismatch** — the module was
  built against a different kernel than the running one. Re-run
  `setup-wsl.sh` after a WSL kernel upgrade (it detects the new `uname -r`).
- **`disagrees about version of symbol ...` / `Unknown symbol ... (err -22)`** —
  `Module.symvers` CRCs do not match the running kernel, usually because the
  kernel `.config` or compiler differed. Build the kernel with the running
  kernel's `/proc/config.gz`, or run `scripts/sync_symvers.py` as shown above
  and rebuild the module.
- **`Unknown symbol ... (err -2)` (e.g. `ieee80211_*`, `led_classdev_*`)** —
  `modprobe mac80211` and `modprobe led-class` before `insmod`.
- **`request_firmware(...) failed`** — expected in WSL2; the driver then uses
  the firmware copy embedded by `patch_fw_embed.py`.
- **`cfg80211: failed to load regulatory.db`** — harmless in WSL2; monitor
  mode still works. Set a domain with `iw reg set XX`.
- **Adapter gone after `wsl --shutdown` or reboot** — WSL2 shut down; run
  `scripts/attach-usbipd.ps1` again (binding is persistent, attaching is not).
- **Firmware missing** — `apt-get install firmware-realtek` (file
  `/lib/firmware/rtlwifi/rtl8192eu_nic.bin`).

## Limitations

- Only the RTL8192EU firmware path (`rtlwifi/rtl8192eu_nic.bin`) is embedded;
  other RTL8xxx chips supported by `rtl8xxxu` need their own firmware blob.
- The upstream repo marks RTL8192EU as *compile tested only* for injection
  features. On this hardware, frames transmit (TX status echoes) and monitor
  capture works, but per-frame `NOACK` / `RETRIES` radiotap overrides did not
  show up in the TX status report (`reported retries: 0x10` for every test),
  and 40 MHz / real ACK status are listed as unsupported for this chip.
- Over-the-air reception of injected frames was not verified (needs a second
  radio).
- The module is built for the exact running WSL2 kernel; rebuild after kernel
  updates.
- `usbipd bind` requires an elevated PowerShell once per device.

## Credits

- [niko3x/rtl8xxxu-dkms](https://github.com/niko3x/rtl8xxxu-dkms) — upstream
  `rtl8xxxu` + injection/monitor patches and the `inject`/`capture` test tools.
- [microsoft/WSL2-Linux-Kernel](https://github.com/microsoft/WSL2-Linux-Kernel) —
  kernel sources.
- [dorssel/usbipd-win](https://github.com/dorssel/usbipd-win) — USB pass-through
  to WSL2.

## License

GPL-2.0. The patch scripts modify GPL-2.0 kernel driver code and the repository
as a whole is distributed under the same license.
