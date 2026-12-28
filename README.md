# Pi-Star OS for U-Boot Boards

[![Build Status](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/actions/workflows/build.yml/badge.svg)](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/actions/workflows/build.yml)
[![Latest Release](https://img.shields.io/github/v/release/MW0MWZ/Pi-Star_OS_UBoot)](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases/latest)
[![Downloads](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/MW0MWZ/Pi-Star_OS_UBoot/badges/images.json)](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases)
[![Upgrades](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/MW0MWZ/Pi-Star_OS_UBoot/badges/upgrades.json)](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases)
[![Alpine Version](https://img.shields.io/badge/Alpine-v3.24-0D597F)](https://alpinelinux.org)

> **Router-style upgrades for Pi-Star, on boards that are not a Raspberry Pi.** Alpine Linux armv7 userland with Alpine's own mainline kernel, A/B root partitions for safe over-the-air updates, and zero-touch configuration from the boot partition.

This is the companion to [Pi-Star_OS](https://github.com/MW0MWZ/Pi-Star_OS), which
targets Raspberry Pi hardware exclusively. The two are kept separate on purpose:
the Raspberry Pi images are in production use and must not be put at risk by work
on other boards.

Everything above the kernel is the same Pi-Star. The same Alpine userland, the
same packages from `apk.pistar.uk`, the same dashboard, the same A/B upgrade
scheme, and the same `pistar-config.txt`. What changes is the bottom of the
stack: Alpine's `linux-lts` instead of the Foundation kernel, U-Boot instead of
the GPU firmware, and a device tree per board.

## Supported Boards

| Board | SoC | Image | Status |
|-------|-----|-------|--------|
| **NanoPi Neo** | Allwinner H3 | `Pi-Star_OS-nanopi-neo-*.img.xz` | Boots, networking, storage, I2C, extra UARTs |
| **Orange Pi Zero** | Allwinner H2+ / H3 | `Pi-Star_OS-orangepi-zero-*.img.xz` | Boots, Ethernet, storage, I2C, extra UARTs |
| **Odroid XU3 / XU3-Lite / XU4 / HC1 / HC2** | Exynos 5422 | `Pi-Star_OS-odroid-xu4-*.img.xz` | Boots, networking, storage, thermal, eMMC |

Each board gets its own image. The bootloader, device tree and console differ per
board, so one image cannot serve them all. The Odroid image does serve the whole
Exynos 5422 family — see [Device tree selection](#device-tree-selection).

### NanoPi Neo

<img src="docs/images/nanopi-neo.webp" alt="FriendlyELEC NanoPi Neo, top and bottom" width="520">

Top of the board on the left, underside on the right. The Allwinner H3 and the
DDR3 sit on the underside. Image courtesy of Elektor.

### Orange Pi Zero

<img src="docs/images/orangepi-zero.webp" alt="Xunlong Orange Pi Zero" width="440">

The chip beside the Ethernet magnetics marked **XR819** is the on-board Wi-Fi,
which does not work on this image — see [Known Limitations](#known-limitations).
Image courtesy of Xunlong.

### Odroid XU3 / XU3-Lite / XU4 / HC1 / HC2

<img src="docs/images/odroid-xu4.webp" alt="Hardkernel Odroid XU4" width="343">

An XU4. One image serves the whole Exynos 5422 family, so an XU3, XU3-Lite, HC1
or HC2 will not look like this photograph — see
[Device tree selection](#device-tree-selection). Image via wiringX.

Odroid HC4 is **not** covered: it is Amlogic S905X3 and aarch64, a different
machine that happens to share a product name.

### Known Limitations

- **Orange Pi Zero Wi-Fi does not work.** The on-board XR819 needs the
  out-of-tree `xradio` driver, which Alpine does not ship. Ethernet works, and a
  USB Wi-Fi adapter works.
- **Odroid CPU frequency scaling is unavailable.** Alpine's armv7 kernel has no
  S2MPS11 regulator driver, and running the CPU's higher operating points without
  voltage control is unsafe, so the CPU stays at the frequency U-Boot sets. This
  is ample for a hotspot. See [Device tree patching](#device-tree-patching).

## Key Features

| Feature | Description |
|---------|-------------|
| **A/B Root Partitions** | Safe upgrades with automatic rollback — if a new version fails, the system reverts itself |
| **Zero-Touch Configuration** | Drop `pistar-config.txt` on the boot partition to configure WiFi, SSH, hostname — works for first boot AND recovery |
| **Minimal Footprint** | Alpine Linux userland with musl libc — fits on a 4GB SD card with room to spare |
| **Persistent /data** | User data, SSH keys, and WiFi config survive upgrades via bind mounts from a dedicated partition |
| **Secure by Default** | SSH off until turned on (then key-only unless passwords are allowed), locked root account, minimal attack surface |
| **SD Card Friendly** | Logs on tmpfs to reduce write wear |
| **Stock Alpine Kernel** | Alpine's `linux-lts` as shipped, nothing repackaged, so security updates arrive from Alpine directly |
| **Dedicated Serial Console** | The console is on a UART of its own, so the modem hat keeps the header's UART to itself |

## Quick Start

### 1. Download the Image for Your Board

<div align="center">

**[Download Latest Release](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases/latest)**

[All Releases](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases) |
[SHA256 Checksums](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases/latest)

</div>

Every release carries one image per board. Pick the one named for your board —
they are not interchangeable.

### 2. Write to SD Card

Use an imaging tool that writes the compressed image as it is:

- **[Raspberry Pi Imager](https://www.raspberrypi.com/software/)**: *Choose OS* → *Use custom*, and pick the `.img.xz`
- **[balenaEtcher](https://etcher.balena.io/)**: *Flash from file*, and pick the `.img.xz`

Do **not** use Win32DiskImager: it cannot read `.xz`, and writing the compressed
file leaves a card with no boot partition (Windows then offers to format it). If
your tool only takes a plain `.img`, decompress it first (7-Zip on Windows,
`xz -d` on Linux or macOS).

On Linux, without an imaging tool:

```bash
# Write to SD card (replace /dev/sdX with your SD card device)
xz -dc Pi-Star_OS-odroid-xu4-YYYY.MM.DD.RR.img.xz | sudo dd of=/dev/sdX bs=4M status=progress conv=fsync
```

### 3. Configure Before First Boot (Optional)

Mount the boot partition and set up WiFi, SSH, etc. without ever needing a
monitor or keyboard:

```bash
# Mount the boot partition
mount /dev/sdX1 /mnt

# Copy and edit the configuration template
cp /mnt/pistar-config.txt.sample /mnt/pistar-config.txt
nano /mnt/pistar-config.txt

# Unmount when done
umount /mnt
```

See [Boot Configuration](#boot-configuration) for all available options.

### 4. First Boot

Insert the SD card and power the board on, then open the dashboard
(`http://pi-star.local`), or log in on the serial console:

- **Username:** `pi-star`
- **Password:** `raspberry` (or your configured password)

SSH is off on a new card: turn it on in the dashboard's Security settings, or
with `enable_ssh=true` in `pistar-config.txt` (see below).

These boards have no display output, so the serial console is the only local way
in. A getty runs on the board's debug UART at 115200 8N1:

| Board | Console |
|-------|---------|
| NanoPi Neo | `ttyS0` — the 4-pin debug header |
| Orange Pi Zero | `ttyS0` — the 3-pin debug header |
| Odroid XU3 / XU4 / HC1 / HC2 | `ttySAC2` — the board's own serial connector |

> **Security Note:** Change the password at the dashboard's first setup (or with `passwd`)

## Boot Configuration

Pi-Star OS includes a zero-touch configuration system. Drop a file on the boot
partition to configure the system — no monitor, no keyboard, no network required.
This is the same file, read by the same `pistar-config` script, as the Raspberry
Pi images.

### How It Works

1. On the boot partition, you'll find `pistar-config.txt.sample`
2. Copy it to `pistar-config.txt` and edit with your settings
3. On boot, the system processes the file and applies your configuration
4. **The config file is automatically deleted after processing for security**

This works for **first boot** and **recovery**. If your WiFi config breaks, pop
the SD card into a PC, drop a new `pistar-config.txt` on the boot partition, put
it back, and reboot. No reflashing required.

### Configuration Options

#### WiFi Networks

```ini
# Networks are numbered 1-10; when more than one is in range, the highest
# number wins. wifi_ssid (no number) is network 1, the lowest priority.
wifi_ssid=HomeNetwork
wifi_password=HomePassword

# Preferred over network 1
wifi_ssid_2=WorkNetwork
wifi_password_2=WorkPassword

# WiFi country code (affects available channels)
wifi_country=GB
```

Wi-Fi here means a USB adapter on every board but the Orange Pi Zero, whose
on-board XR819 is unsupported (see [Known Limitations](#known-limitations)). The
images carry the USB Wi-Fi drivers and firmware; PCIe and SDIO parts are left out,
because nothing on these boards can take one.

#### User Security

```ini
# Set password for pi-star user (default: raspberry)
user_password=MySecurePassword

# Turn SSH on (default: off)
enable_ssh=true

# Allow SSH password logins too (default: keys only)
#enable_ssh_password=true

# Add an SSH public key (used once SSH is on)
ssh_key=ssh-rsa AAAAB3NzaC1yc2EAAAA... user@example.com
```

SSH runs only when `enable_ssh=true` is set, here or with Pi-Star MCP's Security
settings; anything else (`enable_ssh=false`, or not set at all) leaves it off.
Nothing else turns it on: `ssh_key=` only adds the key, for when SSH is on, and
`enable_ssh_password=true` only chooses how SSH logs in once on (keys only
otherwise). Dropping the file on the card for other reasons (WiFi, hostname)
leaves SSH as it was. A key already in `authorized_keys` is not added again.

Settings the file leaves out keep their saved values: the file is merged into
`/data/etc/pistar-user.conf`, which is applied at every boot (and kept in step by
Pi-Star MCP), so they survive A/B upgrades.

#### Restoring a Backup

Copy a Pi-Star backup (`pistar-backup-*.tar.gz`, or `.tar.gz.enc` from the
dashboard's Profiles page) onto the boot partition and it is restored as the
hotspot starts. For an encrypted backup, give its passphrase with
`backup_passphrase=`. Whatever `pistar-config.txt` sets wins over the backup's
own settings.

#### System Settings

```ini
hostname=my-pistar
timezone=Europe/London
locale=en_GB.UTF-8
```

### Complete Example

```ini
# Pi-Star OS Boot Configuration
# WARNING: This file will be DELETED after processing for security!

# WiFi
wifi_ssid=MyHomeNetwork
wifi_password=MyHomePassword
wifi_ssid_2=WorkNetwork
wifi_password_2=WorkPassword
wifi_country=GB

# Security
user_password=MySecurePassword123!
enable_ssh=true
enable_ssh_password=false
ssh_key=ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDEx... user@example.com

# System
hostname=pistar-shack
timezone=Europe/London
locale=en_GB.UTF-8
```

## A/B Upgrade System

Pi-Star OS uses an A/B root partition scheme for safe, router-style upgrades. The
system can update itself over the air and automatically roll back if something
goes wrong.

### How It Works

```
Boot Partition (FAT32)
  boot.scr           - U-Boot script: reads slot.conf, loads that slot and boots it
  slot.conf          - tracks active slot, pending state, boot counter
  slotA/, slotB/     - each slot's kernel, initramfs, device trees and cmdline

Slot A (ext4)        - root filesystem (active or inactive)
Slot B (ext4)        - root filesystem (active or inactive)
Data   (ext4)        - persistent user data, bind-mounted into rootfs
```

`boot.scr` reads `ACTIVE_SLOT` from `slot.conf`, loads that slot's kernel,
initramfs, device tree and command line, and boots it. If the chosen slot will
not load, it tries the other one, which is the only recovery available before
Linux starts.

### Upgrade Flow

```
pistar-upgrade --install
  1. Downloads new rootfs to inactive slot
  2. Builds the inactive slot's boot directory (slotA/ or slotB/) on the
     boot partition; the running slot's boot files are never touched
  3. Points ACTIVE_SLOT in slot.conf at the new slot and marks it PENDING
  4. User reboots to activate it

Boot watchdog (pistar-boot-watchdog)
  5. Increments boot counter each boot while PENDING
  6. If counter exceeds 3, rolls back automatically

Health check (pistar-health-check)
  7. Polls for up to 2 minutes: Pi-Star MCP running and answering, and
     an address on any interface (skipped if no network is configured)
  8. If healthy, clears PENDING — upgrade confirmed
  9. If not, watchdog handles rollback on next reboot
```

### Commands

```bash
# Check for updates
sudo pistar-upgrade --check

# Download and install update to inactive slot
sudo pistar-upgrade --install

# View current slot status
pistar-slot-info

# Manual rollback to previous slot
sudo pistar-rollback
```

`pistar-upgrade --check` exits `0` if an update is available, `1` if up to date,
and `2` on error.

### Versioning

Releases are tagged `YYYY.MM.DD.RR`, where `RR` is the release number for that day
starting at 1 (e.g. `2026.12.29.1`). The same string is used for every board's
image and rootfs filenames, each board's `manifest-<board>.txt`,
`/etc/pistar-os-release` and `slot.conf`. One release carries every board, and is
published only when every board built, so no board's manifest can ever point at a
rootfs that does not exist. An update is offered only when the published version
is newer than the running one, compared field by field.

Releases keep the newest three. Build artifacts are deleted once a release
carries them, since the release is the durable copy.

## Partition Layout

| Partition | Size | Format | Label | Mount Point | Purpose |
|-----------|------|--------|-------|-------------|---------|
| P1 | 256 MB | FAT32 | `BOOT` | `/boot/firmware` | `boot.scr`, `slot.conf`, `pistar-config.txt`; each slot's kernel, initramfs, device trees and cmdline in `slotA/` and `slotB/` |
| P2 | 1.5 GB | ext4 | `rootfs-a` | `/` (slot A) | Root filesystem A |
| P3 | 1.5 GB | ext4 | `rootfs-b` | `/` (slot B) | Root filesystem B |
| P4 | Remaining | ext4 | `data` | `/data` | Persistent user data (expands on first boot) |

U-Boot itself lives in the gap before P1, which is why the first partition starts
where it does. The geometry is identical to the Raspberry Pi build.

### Why Root Is Found by Label

The storage device is not predictable. The card is `mmcblk0` on the NanoPi Neo,
`mmcblk1` on the Orange Pi Zero (whose device tree enables mmc1 for the on-board
SDIO Wi-Fi), and `mmcblk2` on an Odroid with eMMC fitted, because the eMMC
controller registers first. Nothing is hardcoded: partitions carry filesystem
labels (`BOOT`, `rootfs-a`, `rootfs-b`, `data`) and everything resolves them at
runtime.

PARTUUID is not used, because Alpine's initramfs passes `root=` straight to
BusyBox `mount`, which cannot resolve it. The full-sized `mount` on the running
system can, which makes this an easy mistake to make.

### First Boot and Rebooting

On first boot `/data` is grown to fill the card, which requires a reboot for the
kernel to see the new partition table. On these SoCs the watchdog *is* the reset
mechanism and it is a kernel module, so each board names its reset handler and the
build refuses to ship an image whose module is missing — a board that cannot
reboot is a board that strands itself part way through this or an upgrade.

## Boot Order

```
sysinit runlevel:
  devfs, dmesg, hwdrivers, mdev

boot runlevel:
  modules               loads the board's reset handler and network drivers
  localmount            mounts /boot/firmware, /data, /home bind mount
  pistar-bindmounts     bind mounts /data/etc/*/ and /data/var/lib/*/ over the rootfs
  pistar-config         processes config file if present; keeps the saved password hash in step
  pistar-boot-watchdog  increments boot counter if PENDING
  pistar-data-resize    expands /data on first boot
  raspine-watchdog      feeds the SoC's hardware watchdog (raspine-watchdog package)
  raspine-watchdog-health  restarts Pi-Star MCP when it stops answering, reboots
                        when that does not help (never into a loop), records
                        how each boot ended
  wpa_supplicant        connects to WiFi
  dhcpcd                gets IP address

default runlevel:
  pistar-health-check   checks MCP and network, clears PENDING
  dropbear              SSH server (only when enable_ssh=true)
  crond                 runs scheduled updates set up by Pi-Star MCP
  ntpd                  keeps the clock set by NTP (pool.ntp.org, time.cloudflare.com)
```

Every network driver on these boards is a kernel module — the Raspberry Pi images
need no such entry, because the Foundation kernel builds theirs in. The device
tree has the MAC enabled, but it is a platform device and BusyBox `mdev` does not
reliably coldplug a modalias for those, so without `/etc/modules` the board comes
up with no `eth0` at all: present, but unbound.

There is no real-time clock, so the clock is always wrong at boot and the only
question is by how much. `swclock` sets it from the mtime of
`/var/lib/misc/openrc-shutdowntime`, which OpenRC writes at shutdown, so an
ordinary reboot is out only by the downtime. A root filesystem that has never
been shut down carries no such stamp, and `swclock` then falls back to the mtime
of `/sbin/openrc-run` - the openrc package's build date, months stale - so the
image build, `pistar-upgrade` and `pistar-rollback` each seed the stamp: a
flashed card starts at the image's date, an upgraded or rolled-back slot at the
time of that upgrade or rollback. Seeding never moves a stamp backwards, because
an automatic rollback runs from the boot watchdog with a clock that is itself
wrong. `ntpd` retries until a server answers and steps the clock however far it
is out.

## How This Differs From the Raspberry Pi Build

The Raspberry Pi build uses Raspberry Pi Foundation kernels, firmware and device
trees, and switches between A/B slots with an `os_prefix` line in `config.txt`
that the GPU firmware reads before the kernel loads. None of that exists on these
boards, so:

| | Raspberry Pi | U-Boot boards |
| --- | --- | --- |
| Architecture | `armhf` | `armv7` |
| Kernel | Raspberry Pi OS kernel | Alpine `linux-lts`, unmodified |
| Initramfs | none | required, generated by `mkinitfs` |
| Bootloader | GPU firmware | U-Boot, per board |
| Slot selection | `os_prefix` in `config.txt` | `ACTIVE_SLOT` in `slot.conf`, read by `boot.scr` |
| Root device | `root=PARTUUID=` | `root=LABEL=` plus `rootflags=rw` |
| Serial console | shared with the hat's UART | a dedicated UART, hat unaffected |
| GPIO library | `wiringpi` | `wiringpi-<board>`, with that board's pin map |

Every wiringPi package - the Raspberry Pi one and all three board ports - carries
an unversioned soname, `libwiringPi.so`, so any of them satisfies MMDVM-Display
and each is free to publish its own real version. That is why the image build
installs the board's own package **by name** before anything that needs the
library: resolved freely, apk could satisfy the dependency with the Raspberry Pi
library, and the board would boot normally while MMDVM-Display drove the wrong
GPIO pins, with nothing in the logs to explain a dead display.

Alpine's stock armv7 kernel is used as shipped. Nothing is repackaged, so security
updates arrive from Alpine directly.

The userland is `armhf`, which is what `apk.pistar.uk` publishes and what the Pi
images run. `armhf` code runs perfectly well on armv7; only the kernel has to
match the architecture Alpine builds it for.

### Device Tree Selection

One image serves a whole family where the trees differ. The Odroid image carries
all four Exynos 5422 trees (XU3, XU3-Lite, XU4, HC1; HC2 uses HC1's), and
`boot.scr` loads the image's own default — the XU4 tree — with `${fdtfile}` only
as a fallback for a board whose tree is genuinely absent.

That order looks backwards and is deliberate. `${fdtfile}` sounds like U-Boot
saying which board this is, but on Exynos it is a compile-time default baked into
the package: the string `exynos5422-odroidxu3.dtb`, published whatever board it
is actually running on. Honouring it cost the wired NIC. The XU3 tree sets
`usb@12400000` to `dr_mode = "peripheral"`, and on the XU4 that is the controller
the RTL8153 gigabit adapter hangs off, so no xHCI was created, the adapter never
appeared on the USB bus, and there was no `eth0` at all. The XU4 and HC1 trees
set it to `host`. On the sunxi boards `${fdtfile}` already equals the image's
default, so the order makes no difference to them.

### Device Tree Patching

Alpine's armv7 kernel lacks the S2MPS11 regulator driver, while the Odroid trees
power the SD slot, eMMC, thermal sensors and both USB3 controllers from that PMIC.
Every one of those would wait forever for a regulator that cannot appear, so the
build removes the relevant properties with `fdtput` before staging the trees. The
affected board's config lists them explicitly, with the reason for each, and the
build fails rather than skipping one that has gone — each deletion exists for a
specific driver gap.

Supplies that drive voltage scaling are deliberately left in place, since raising
clocks without raising voltage is worse than not scaling at all.

The patching also goes the other way. Alpine's kernel ships the SoC's I2C and
extra UART nodes switched off, because the dtsi defines them and leaves each board
to declare what it wires up, so the build turns on the buses these boards bring
out on their GPIO headers: I2C for OLED displays, and the spare UARTs. No getty is
attached to any of the extra UARTs — the console has its own — so a hat has them
to itself.

## Odroid: Running From eMMC

The Odroid boards take an eMMC module, which is considerably faster and more
durable than an SD card. `pistar-sd2mmc` migrates a running SD installation onto
it:

```bash
sudo pistar-sd2mmc --dry-run   # every check, and the plan, changing nothing
sudo pistar-sd2mmc             # do it
```

It partitions and labels the eMMC to the same layout, writes U-Boot to it, and
copies the active slot and `/data` across. It refuses to run on anything but an
Odroid booted from SD with an eMMC fitted, and it only ever writes to the target.
Then shut down, move the boot-select switch to eMMC, and power back on.

| Option | |
|--------|---|
| `--dry-run` | run every check and print the plan, change nothing |
| `--target DEV` | the eMMC device, when autodetection picks wrong |
| `--yes` | do not ask before erasing the target |
| `--keep-source-labels` | leave the card's labels alone |

By default the source card's filesystem labels are renamed once the copy is done,
because two disks answering to `rootfs-a` makes which one boots a matter of device
scan order. Keep them with `--keep-source-labels` if you want the card to stay
bootable on its own, and accept that you then have to be sure which device the
board picked.

The tool ships only in the Odroid image, because it is the only board it applies
to.

## Network Configuration

### Ethernet

DHCP is enabled by default on `eth0`. No configuration needed. A USB Ethernet
adapter works the same way: its driver loads when it is plugged in and it comes up
as `eth0` (or `eth1` beside a built-in port).

### Wired and WiFi Together

With more than one interface up, the `raspine-netroute` package's dhcpcd hook
gives each interface a routing table of its own, and each of its addresses (IPv4
and IPv6) a rule using it: a reply always leaves by the interface its address
belongs to, so the hotspot answers on both. New connections still go out by the
preferred interface (wired first).

### WiFi

**Method 1: Boot Configuration (Recommended)**
Use `pistar-config.txt` as described in [Boot Configuration](#boot-configuration).

**Method 2: Manual Configuration**
```bash
# Edit wpa_supplicant config (persists via /data bind mount)
sudo nano /etc/wpa_supplicant/wpa_supplicant.conf

# Add a network block:
# network={
#     ssid="YourNetwork"
#     psk="YourPassword"
# }

# Restart wpa_supplicant
sudo rc-service wpa_supplicant restart
```

## Troubleshooting

| Issue | Solution |
|-------|----------|
| **Nothing on screen** | There is no display output on these boards. Use the serial console at 115200 8N1 — see [First Boot](#4-first-boot) |
| **No network** | Check cable/WiFi config, verify with `ip addr show` |
| **WiFi not connecting** | Check country code and password, inspect with `wpa_cli status` |
| **Orange Pi Zero WiFi absent** | Expected: the on-board XR819 is unsupported. Use Ethernet or a USB adapter |
| **SSH refused** | SSH is off unless turned on (dashboard Security settings, or `enable_ssh=true`); then check `rc-service dropbear status` |
| **Config not applied** | File must be named exactly `pistar-config.txt` on the boot partition |
| **Boot loop** | Watchdog will auto-rollback after 3 failed boots |
| **Wrong board detected (Odroid)** | `boot.scr` loads the XU4 tree by default and says so on the serial console (`Pi-Star: device tree ...`). All four family trees are in the slot directory |
| **Hangs, or Pi-Star MCP stops answering** | RasPINE's watchdog (`raspine-watchdog` package, installed in every image): the SoC's hardware watchdog resets a system frozen for 2 minutes; Pi-Star MCP is restarted when its heartbeat stops, the hotspot rebooted after 3 restarts that do not help. Events: `/var/lib/raspine-watchdog/events` |
| **Recovery** | Pop SD card out, mount boot partition on PC, drop `pistar-config.txt`, reboot |

## Technical Details

### What Comes From Where

**From Alpine Linux:** Kernel (`linux-lts`), device tree blobs, kernel modules,
firmware blobs, U-Boot for the boards it packages, complete userland (musl libc),
OpenRC init system, BusyBox utilities, apk package manager, Dropbear SSH server

**From apk.pistar.uk:** The Pi-Star application stack — Pi-Star MCP and the
dashboard, MMDVM-Host and the mode gateways, and each board's wiringPi port

**Pi-Star OS Specific:** A/B partition scheme, `boot.scr` slot selection, boot
watchdog and health check, upgrade/rollback system, boot configuration processor,
persistent /data partition, device tree patching, `pistar-sd2mmc`

## Building

The workflow builds all three boards by default, or a single board on request:

```
gh workflow run build.yml -f boards=all
gh workflow run build.yml -f boards=odroid-xu4
```

Adding a board means adding `boot/boards/<board>.conf` and listing it in the
workflow's board list. The config names the device tree, where its U-Boot comes
from (an Alpine package or a source build), where the bootloader is written, the
console device, the reset handler module, the wiringPi package, the modules to
load for networking, and any device tree patching.

U-Boot for the boards Alpine packages deliberately tracks Alpine rather than being
pinned, so fixes arrive with the distribution. The Odroid's signed boot blobs are
the exception: Alpine does not redistribute them, so they come from Hardkernel's
tree pinned to a commit and checked against the SHA256 sums in the board file.

### Testing

```
sh tests/test-bootslot.sh      # slot helpers, device and label resolution
sh tests/test-slotswitch.sh    # slot switching, boot script structure, board configs
sudo sh tests/test-loopdev.sh  # partitioning and labels against a loop device
```

The boot script tests exist because `mkimage` wraps `boot.scr` without parsing it
and U-Boot only reads it on the board, where a headless unit has no console to
report a syntax error.

## Contributing

Contributions are welcome. Please open an issue or submit a pull request.

```bash
git clone https://github.com/MW0MWZ/Pi-Star_OS_UBoot.git
cd Pi-Star_OS_UBoot
```

## Licence

GPL-2.0. See [LICENSE](LICENSE).

This project combines components from:
- **Alpine Linux** — [Alpine License](https://www.alpinelinux.org/about/)
- **U-Boot** — GPL-2.0

## Acknowledgments

- [Alpine Linux Team](https://alpinelinux.org) for the kernel, the bootloaders and the minimal userland
- [Das U-Boot](https://www.denx.de/project/u-boot/) and the sunxi and Hardkernel board maintainers
- [RasPINE](https://github.com/MW0MWZ/RasPINE) for the base platform and APK repository
- The Amateur Radio community for continuous support

---

<div align="center">

**Built for the Amateur Radio community**

*Maintained by Andy Taylor (MW0MWZ)*

[Releases](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases) | [Issues](https://github.com/MW0MWZ/Pi-Star_OS_UBoot/issues)

</div>
