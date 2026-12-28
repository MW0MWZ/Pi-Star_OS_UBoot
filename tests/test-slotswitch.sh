#!/bin/sh
# Copyright 2026 Andy Taylor (MW0MWZ)
# SPDX-License-Identifier: GPL-2.0-only
#
# Tests for slot selection and boot file staging on both platforms.
#
# On uboot, slot.conf is the boot selector that boot.scr reads, so these cover
# the things that decide whether the board comes back: which slot is selected,
# what goes in root=, and that staging a slot either produces a complete
# directory or leaves the old one alone.
#
# No root required. Run with no arguments.

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LIB="$HERE/../overlay/usr/local/lib/pistar-os/bootslot.sh"
WORK="${TMPDIR:-/tmp}/pistar-slot-test.$$"

PASS=0
FAIL=0
check() {
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL: %s\n      expected: %s\n      actual:   %s\n' "$1" "$2" "$3"
	fi
}
contains() { # contains DESCRIPTION HAYSTACK NEEDLE
	case "$2" in
		*"$3"*) PASS=$((PASS + 1)) ;;
		*) FAIL=$((FAIL + 1))
		   printf 'FAIL: %s\n      %s\n      does not contain: %s\n' "$1" "$2" "$3" ;;
	esac
}
absent() { # absent DESCRIPTION HAYSTACK NEEDLE
	case "$2" in
		*"$3"*) FAIL=$((FAIL + 1))
		        printf 'FAIL: %s\n      %s\n      should not contain: %s\n' "$1" "$2" "$3" ;;
		*) PASS=$((PASS + 1)) ;;
	esac
}

trap 'rm -rf "$WORK"; :' EXIT INT TERM
mkdir -p "$WORK/fw"

# A rootfs as Alpine's kernel package leaves it, for staging tests
mkdir -p "$WORK/rootfs/boot/dtbs-lts"
echo kernel    > "$WORK/rootfs/boot/vmlinuz-lts"
echo initramfs > "$WORK/rootfs/boot/initramfs-lts"
echo dtb       > "$WORK/rootfs/boot/dtbs-lts/sun8i-h3-nanopi-neo.dtb"
echo dtb       > "$WORK/rootfs/boot/dtbs-lts/exynos5422-odroidxu3.dtb"
echo "console=ttyS0,115200" > "$WORK/template-cmdline.txt"

PISTAR_FW_DIR="$WORK/fw"
PISTAR_DISK=/dev/mmcblk0
PISTAR_PLATFORM=uboot
PISTAR_DTB=sun8i-h3-nanopi-neo.dtb
export PISTAR_FW_DIR PISTAR_DISK PISTAR_PLATFORM PISTAR_DTB
# shellcheck source=/dev/null
. "$LIB"

check "platform is uboot" "uboot" "$BOOTSLOT_PLATFORM"

# --- slot.conf as the boot selector ----------------------------------------
cat > "$WORK/fw/slot.conf" <<EOF
ACTIVE_SLOT=A
PREVIOUS_SLOT=
PENDING=false
BOOT_TRIES=0
SLOT_A_VERSION="2026.12.28.1"
SLOT_B_VERSION=
EOF

check "slot_conf_get ACTIVE_SLOT" "A" "$(slot_conf_get ACTIVE_SLOT)"
check "slot_conf_get quoted value" "2026.12.28.1" "$(slot_conf_get SLOT_A_VERSION)"
check "slot_conf_get missing key" "" "$(slot_conf_get NOPE)"
check "active_slot reads slot.conf" "A" "$(active_slot)"

mkdir -p "$WORK/fw/slotA" "$WORK/fw/slotB"
set_active_slot B
check "set_active_slot switches to B" "B" "$(active_slot)"
check "other keys survive the switch" "2026.12.28.1" "$(slot_conf_get SLOT_A_VERSION)"
check "key order is preserved" "ACTIVE_SLOT" \
	"$(head -1 "$WORK/fw/slot.conf" | cut -d= -f1)"
check "no temp file left behind" "" "$(ls "$WORK/fw"/slot.conf.new 2>/dev/null)"
check "exactly one ACTIVE_SLOT line" "1" \
	"$(grep -c '^ACTIVE_SLOT=' "$WORK/fw/slot.conf")"

set_active_slot A
check "and back to A" "A" "$(active_slot)"

# Refusing to select a slot with no boot directory is what stops an upgrade
# pointing the bootloader at a directory that was never staged.
if set_active_slot C 2>/dev/null; then
	FAIL=$((FAIL + 1)); echo "FAIL: set_active_slot C should fail"
else
	PASS=$((PASS + 1))
fi
check "a failed switch changes nothing" "A" "$(active_slot)"

# --- root= and cmdline -----------------------------------------------------
check "slot_root_spec A is a label" "LABEL=rootfs-a" "$(slot_root_spec A)"
check "slot_root_spec B is a label" "LABEL=rootfs-b" "$(slot_root_spec B)"
check "slot_boot_dir A is per-slot" "$PISTAR_FW_DIR/slotA" "$(slot_boot_dir A)"
check "slot_boot_dir B is per-slot" "$PISTAR_FW_DIR/slotB" "$(slot_boot_dir B)"
CMD=$(make_cmdline "$WORK/template-cmdline.txt" B)
contains "cmdline roots by label"  "$CMD" "root=LABEL=rootfs-b"
contains "cmdline forces rw"       "$CMD" "rootflags=rw"
contains "cmdline keeps the console" "$CMD" "console=ttyS0,115200"
contains "cmdline sets panic"      "$CMD" "panic=10"
absent   "no Raspberry Pi logo flag" "$CMD" "logo.nologo"
# ext4 is a module in Alpine's kernel and nothing loads it before the root
# mount, so without rootfstype busybox mount has no type to try and fails with
# ENOENT - which reads as a missing device. This cost a bring-up cycle on the
# NanoPi Neo; it must not regress.
contains "cmdline sets rootfstype" "$CMD" "rootfstype=ext4"
# These are for the Raspberry Pi's framebuffer boot. On a headless board the
# serial console is the only output there is, and quiet suppresses exactly the
# kernel messages needed to diagnose it.
absent   "no quiet on a serial-only board" "$CMD" "quiet"
absent   "no framebuffer cursor flag"      "$CMD" "vt.global_cursor_default"
absent   "no console blanking flag"        "$CMD" "consoleblank"

# Re-running must be idempotent, since each upgrade regenerates from the
# previous slot's cmdline.txt - flags must not accumulate.
echo "$CMD" > "$WORK/regen.txt"
CMD2=$(make_cmdline "$WORK/regen.txt" B)
check "make_cmdline is idempotent" "$CMD" "$CMD2"
check "rootflags appears once" "1" "$(echo "$CMD2" | tr ' ' '\n' | grep -c '^rootflags=')"
check "root appears once" "1" "$(echo "$CMD2" | tr ' ' '\n' | grep -c '^root=')"
check "rootfstype appears once" "1" "$(echo "$CMD2" | tr ' ' '\n' | grep -c '^rootfstype=')"

# The file is read by U-Boot's "env import", which needs key=value.
case "$CMD" in
	bootargs=*) PASS=$((PASS + 1)) ;;
	*) FAIL=$((FAIL + 1)); echo "FAIL: uboot cmdline must start with bootargs=" ;;
esac
check "bootargs= appears once" "1" \
	"$(echo "$CMD2" | tr ' ' '\n' | grep -c '^bootargs=')"

# Switching slot must rewrite root=, not append a second one.
CMD3=$(make_cmdline "$WORK/regen.txt" A)
contains "regenerating for A re-points root" "$CMD3" "root=LABEL=rootfs-a"
check "still only one root=" "1" "$(echo "$CMD3" | tr ' ' '\n' | grep -c '^root=')"

# --- extra kernel arguments stated by the installed release ----------------
# An upgrade regenerates the command line from the PREVIOUS slot's cmdline.txt,
# so without a merge a parameter added in a later release reaches freshly
# flashed cards only. That is exactly how an Odroid came to be running without
# the iomem=relaxed its own board file sets.
printf 'earlycon iomem=relaxed\n' > "$WORK/extra.txt"
EX=$(make_cmdline "$WORK/template-cmdline.txt" B "$WORK/extra.txt")
contains "an extra bare flag is merged"  "$EX" "earlycon"
contains "an extra key=value is merged"  "$EX" "iomem=relaxed"
contains "merging still roots by label"  "$EX" "root=LABEL=rootfs-b"

# Idempotent for the same reason the rest of make_cmdline is: every upgrade
# regenerates from the last slot's file, so flags must not accumulate.
echo "$EX" > "$WORK/regen-extra.txt"
EX2=$(make_cmdline "$WORK/regen-extra.txt" B "$WORK/extra.txt")
check "merging extras is idempotent" "$EX" "$EX2"
check "iomem appears once"    "1" "$(echo "$EX2" | tr ' ' '\n' | grep -c '^iomem=')"
check "earlycon appears once" "1" "$(echo "$EX2" | tr ' ' '\n' | grep -c '^earlycon$')"

# A value the line already carries wins - it may have been changed on the box
# deliberately. Merging must add what is missing, never overwrite.
printf 'bootargs=console=ttyS0,115200 iomem=strict\n' > "$WORK/local.txt"
LOC=$(make_cmdline "$WORK/local.txt" B "$WORK/extra.txt")
contains "a value already set is kept" "$LOC" "iomem=strict"
absent   "and is not overridden"       "$LOC" "iomem=relaxed"
check    "still exactly one iomem" "1" \
	"$(echo "$LOC" | tr ' ' '\n' | grep -c '^iomem=')"

# Nothing to merge must be harmless: a release that states none, and an older
# release that states nothing at all.
: > "$WORK/empty.txt"
check "an empty extras file changes nothing" \
	"$(make_cmdline "$WORK/template-cmdline.txt" B)" \
	"$(make_cmdline "$WORK/template-cmdline.txt" B "$WORK/empty.txt")"
check "a missing extras file changes nothing" \
	"$(make_cmdline "$WORK/template-cmdline.txt" B)" \
	"$(make_cmdline "$WORK/template-cmdline.txt" B "$WORK/nope.txt")"

# --- staging a slot's boot files -------------------------------------------
rm -rf "$WORK/fw/slotB"
install_slot_boot "$(slot_boot_src "$WORK/rootfs")" B "$WORK/template-cmdline.txt"
check "slot_boot_src points at /boot" "$WORK/rootfs/boot" "$(slot_boot_src "$WORK/rootfs")"
check "kernel staged"    "kernel"    "$(cat "$WORK/fw/slotB/vmlinuz-lts" 2>/dev/null)"
check "initramfs staged" "initramfs" "$(cat "$WORK/fw/slotB/initramfs-lts" 2>/dev/null)"
check "device tree staged" "dtb" \
	"$(cat "$WORK/fw/slotB/sun8i-h3-nanopi-neo.dtb" 2>/dev/null)"
check "only this board's dtb" "" \
	"$(ls "$WORK/fw/slotB"/exynos5422-odroidxu3.dtb 2>/dev/null)"
contains "staged cmdline roots by label" \
	"$(cat "$WORK/fw/slotB/cmdline.txt")" "root=LABEL=rootfs-b"
check "no staging temp dir left" "" "$(ls -d "$WORK/fw"/slotB.new 2>/dev/null)"
check "no stale .old left"       "" "$(ls -d "$WORK/fw"/slotB.old 2>/dev/null)"

# Installing a release is what applies that release's arguments: they are
# stated beside its kernels, and install_slot_boot finds them with no caller
# needing to know they exist.
printf 'iomem=relaxed\n' > "$WORK/rootfs/boot/cmdline-extra"
rm -rf "$WORK/fw/slotB"
install_slot_boot "$(slot_boot_src "$WORK/rootfs")" B "$WORK/template-cmdline.txt"
contains "a release's own extras are applied by default" \
	"$(cat "$WORK/fw/slotB/cmdline.txt")" "iomem=relaxed"
# An explicit file wins, which is how pistar-boot-layout applies the RUNNING
# system's arguments when the template is the FAT partition's and states none.
printf 'loglevel=7\n' > "$WORK/override.txt"
rm -rf "$WORK/fw/slotB"
install_slot_boot "$(slot_boot_src "$WORK/rootfs")" B "$WORK/template-cmdline.txt" \
	"$WORK/override.txt"
STAGED=$(cat "$WORK/fw/slotB/cmdline.txt")
contains "an explicit extras file is used" "$STAGED" "loglevel=7"
absent   "and replaces the default one"    "$STAGED" "iomem=relaxed"
rm -f "$WORK/rootfs/boot/cmdline-extra"

# A missing device tree must fail loudly and leave the existing slot intact,
# rather than half-staging a directory the bootloader would then try to use.
PREV=$(cat "$WORK/fw/slotB/vmlinuz-lts")
BOOTSLOT_DTB=does-not-exist.dtb
if install_slot_boot "$(slot_boot_src "$WORK/rootfs")" B "$WORK/template-cmdline.txt" 2>/dev/null; then
	FAIL=$((FAIL + 1)); echo "FAIL: staging with a missing dtb should fail"
else
	PASS=$((PASS + 1))
fi
check "previous slot untouched after a failed stage" "$PREV" \
	"$(cat "$WORK/fw/slotB/vmlinuz-lts" 2>/dev/null)"
check "no half-built dir after failure" "" "$(ls -d "$WORK/fw"/slotB.new 2>/dev/null)"
BOOTSLOT_DTB=sun8i-h3-nanopi-neo.dtb

# --- sync_slot_cmdline: the running release's arguments, applied at boot ----
# The installer is always the PREVIOUS release's code, so a release cannot
# apply its own new argument at install time. Without this a parameter would
# wait for a second upgrade, which no user can be relied on to perform.
mkdir -p "$WORK/fw/slotA"
printf 'bootargs=console=ttyS0,115200 root=LABEL=rootfs-a panic=10 fsck.repair=yes rootflags=rw rootfstype=ext4\n' \
	> "$WORK/fw/slotA/cmdline.txt"
printf 'iomem=relaxed\n' > "$WORK/sync-extra.txt"

OUT=$(sync_slot_cmdline A "$WORK/sync-extra.txt")
contains "sync reports the line it wrote" "$OUT" "iomem=relaxed"
contains "sync wrote the file" "$(cat "$WORK/fw/slotA/cmdline.txt")" "iomem=relaxed"
contains "sync kept the console" "$(cat "$WORK/fw/slotA/cmdline.txt")" "console=ttyS0,115200"
contains "sync kept root"        "$(cat "$WORK/fw/slotA/cmdline.txt")" "root=LABEL=rootfs-a"

# An ordinary boot must not touch the FAT partition at all.
BEFORE=$(cat "$WORK/fw/slotA/cmdline.txt")
check "a second run reports no change" "" "$(sync_slot_cmdline A "$WORK/sync-extra.txt")"
check "and leaves the file alone" "$BEFORE" "$(cat "$WORK/fw/slotA/cmdline.txt")"
check "no temp file left behind" "" "$(ls "$WORK/fw/slotA"/cmdline.txt.new 2>/dev/null)"

# A release older than cmdline-extra states nothing.
check "a missing extras file is a no-op" "" "$(sync_slot_cmdline A "$WORK/nope.txt")"
check "and still leaves the file alone" "$BEFORE" "$(cat "$WORK/fw/slotA/cmdline.txt")"

# This file IS the boot. A result that has lost the console would leave a
# headless board with no diagnostics at all - which is precisely what a missing
# or empty template produces, since make_cmdline only ever appends. Refusing
# that is the guard that matters, so test it with an empty template rather than
# a sane one.
printf 'bootargs=console=ttyS0,115200 root=LABEL=rootfs-a\n' > "$WORK/fw/slotA/cmdline.txt"
GOOD=$(cat "$WORK/fw/slotA/cmdline.txt")
if sync_slot_cmdline A "$WORK/sync-extra.txt" >/dev/null 2>&1; then
	PASS=$((PASS + 1))
else
	FAIL=$((FAIL + 1)); echo "FAIL: a sane line should sync"
fi

: > "$WORK/fw/slotA/cmdline.txt"
if sync_slot_cmdline A "$WORK/sync-extra.txt" >/dev/null 2>&1; then
	FAIL=$((FAIL + 1)); echo "FAIL: a console-less result must be refused"
else
	PASS=$((PASS + 1))
fi
check "a refused sync writes nothing" "" "$(cat "$WORK/fw/slotA/cmdline.txt")"
check "a refused sync leaves no temp file" "" \
	"$(ls "$WORK/fw/slotA"/cmdline.txt.new 2>/dev/null)"
printf '%s\n' "$GOOD" > "$WORK/fw/slotA/cmdline.txt"
# A slot with no staged command line at all is an error, not a file to invent.
rm -rf "$WORK/fw/slotZ"
if sync_slot_cmdline Z "$WORK/sync-extra.txt" 2>/dev/null; then
	FAIL=$((FAIL + 1)); echo "FAIL: syncing a slot with no cmdline.txt should fail"
else
	PASS=$((PASS + 1))
fi

# The path a release states its arguments at must be identical on both
# platforms, and must not be the one the Raspberry Pi shadows with its FAT
# mount - a file at /boot/firmware is unreadable on a running Pi.
check "extras path is the rootfs's own /boot" "/boot/cmdline-extra" \
	"$(slot_extras_src /)"
check "extras path under a mounted rootfs" "/mnt/inactive/boot/cmdline-extra" \
	"$(slot_extras_src /mnt/inactive)"
check "a trailing slash does not double up" "/mnt/x/boot/cmdline-extra" \
	"$(slot_extras_src /mnt/x/)"

# --- the rpi path must still behave as it does in production -----------------
(
	PISTAR_PLATFORM=rpi
	PISTAR_FW_DIR="$WORK/rpifw"
	export PISTAR_PLATFORM PISTAR_FW_DIR
	mkdir -p "$WORK/rpifw/slotA" "$WORK/rpifw/slotB"
	printf 'dtparam=audio=on\n' > "$WORK/rpifw/config.txt"
	# shellcheck source=/dev/null
	. "$LIB"
	[ "$BOOTSLOT_PLATFORM" = "rpi" ] || { echo "FAIL: rpi platform not detected"; exit 1; }
	set_active_slot B
	[ "$(active_slot)" = "B" ] || { echo "FAIL: rpi active_slot"; exit 1; }
	grep -q '^os_prefix=slotB/$' "$WORK/rpifw/config.txt" || { echo "FAIL: os_prefix not written"; exit 1; }
	c=$(make_cmdline "$WORK/template-cmdline.txt" B)
	case "$c" in
		*root=/dev/mmcblk0p3*) ;;
		*) echo "FAIL: rpi root should be a device, got: $c"; exit 1 ;;
	esac
	case "$c" in
		*rootflags=rw*) echo "FAIL: rpi must not get rootflags=rw"; exit 1 ;;
	esac
	case "$c" in
		*logo.nologo*) ;;
		*) echo "FAIL: rpi should keep logo.nologo"; exit 1 ;;
	esac
	# The foreign boards and the Raspberry Pi must behave the same way here:
	# same helper, same per-slot cmdline.txt, same merge.
	mkdir -p "$WORK/rpifw/slotA"
	printf 'console=serial0,115200 root=/dev/mmcblk0p2 rootfstype=ext4\n' \
		> "$WORK/rpifw/slotA/cmdline.txt"
	printf 'cgroup_enable=memory\n' > "$WORK/rpi-extra.txt"
	sync_slot_cmdline A "$WORK/rpi-extra.txt" >/dev/null
	grep -q 'cgroup_enable=memory' "$WORK/rpifw/slotA/cmdline.txt" || \
		{ echo "FAIL: rpi slot cmdline not synced"; exit 1; }
	grep -q 'console=serial0,115200' "$WORK/rpifw/slotA/cmdline.txt" || \
		{ echo "FAIL: rpi sync lost the console"; exit 1; }
	[ -z "$(sync_slot_cmdline A "$WORK/rpi-extra.txt")" ] || \
		{ echo "FAIL: rpi sync is not idempotent"; exit 1; }
	# Same path on the Pi as everywhere else, and NOT /boot/firmware, which the
	# Pi mounts its boot partition over.
	[ "$(slot_extras_src /)" = "/boot/cmdline-extra" ] || \
		{ echo "FAIL: rpi extras path differs from the foreign boards"; exit 1; }
	exit 0
) && PASS=$((PASS + 10)) || FAIL=$((FAIL + 1))

[ "$FAIL" -eq 0 ]

# --- seed_swclock: the clock a board starts a boot with --------------------
# These boards have no RTC, so the clock is always wrong at boot and the only
# question is by how much. Two things matter: a root filesystem that has never
# run gets a stamp at all, and a stamp is never moved backwards - the guarantee
# the automatic rollback depends on, since pistar-boot-watchdog rolls back from
# early boot with a clock that is itself wrong.
SW="$WORK/swroot"
STAMP="$SW/var/lib/misc/openrc-shutdowntime"
mkdir -p "$SW"

# A rootfs with no /var/lib/misc at all, as a freshly extracted one may be.
seed_swclock "$SW" || FAIL=$((FAIL + 1))
check "seed_swclock creates the stamp" "yes" \
	"$([ -f "$STAMP" ] && echo yes)"
check "the stamp is dated now" "yes" \
	"$([ "$(( $(date +%s) - $(date -r "$STAMP" +%s) ))" -lt 60 ] && echo yes)"

# A stale stamp - a slot that last ran long ago - must be moved forward.
touch -t 200101010000 "$STAMP"
seed_swclock "$SW" || FAIL=$((FAIL + 1))
check "a stale stamp is moved forward" "yes" \
	"$([ "$(( $(date +%s) - $(date -r "$STAMP" +%s) ))" -lt 60 ] && echo yes)"

# A stamp ahead of us must be left exactly as it is. This is the automatic
# rollback case: the running clock is wrong, the target slot knows better, and
# writing our time onto it would make the board's clock worse, not better.
touch -t 203001010000 "$STAMP"
seed_swclock "$SW"; SW_RC=$?
check "seed_swclock succeeds when it declines" "0" "$SW_RC"
check "a newer stamp is NOT moved backwards" "2030" \
	"$(date -r "$STAMP" +%Y)"

# Trailing slash, as a caller passing a mount point may well give.
rm -rf "$SW"; mkdir -p "$SW"
seed_swclock "$SW/" || FAIL=$((FAIL + 1))
check "seed_swclock accepts a trailing slash" "yes" \
	"$([ -f "$STAMP" ] && echo yes)"

# A root that is not there is an error, not a silent success: in the build that
# is the difference between noticing and shipping the old behaviour.
seed_swclock "$WORK/no-such-root" 2>/dev/null; SW_RC=$?
check "seed_swclock fails on a missing root" "1" "$SW_RC"

# ROOT="/" is supported and is how a running system would call it, but it is
# deliberately not exercised here: the call writes, and the only thing it could
# write to is this machine's own /var/lib/misc. Checked by inspection instead -
# "/" leaves root empty, so the directory test restores the slash.
if grep -q 'd "${root:-/}"' "$LIB"; then
	PASS=$((PASS + 1))
else
	echo "FAIL: seed_swclock would reject ROOT=/"
	FAIL=$((FAIL + 1))
fi

# --- no hardcoded SD-card node anywhere in the overlay ---------------------
# The Orange Pi Zero enumerates its card as mmcblk1 (mmc1 is its SDIO WiFi),
# so any /dev/mmcblk0 left in the overlay is a board-specific bug waiting to
# happen. fstab and the resize service both resolve by label instead.
# Checked where it matters: the two things that mount the card. Elsewhere a
# /dev/mmcblk0 is either a comment, the documented last-resort fallback in
# bootslot_disk, or the Raspberry Pi shared-layout branch of pistar-rollback,
# which a U-Boot board never enters because active_slot reads slot.conf.
check "fstab names no device node" "" \
	"$(grep -c '^[^#]*/dev/' overlay/etc/fstab | sed 's/^0$//')"
check "resize service hardcodes no card node" "" \
	"$(grep -c '^[^#]*/dev/mmcblk0' overlay/etc/init.d/pistar-data-resize | sed 's/^0$//')"
check "fstab mounts /boot/firmware by label" "LABEL=BOOT" \
	"$(awk '$1 !~ /^#/ && $2 == "/boot/firmware" { print $1 }' overlay/etc/fstab)"
check "fstab mounts /data by label" "LABEL=data" \
	"$(awk '$1 !~ /^#/ && $2 == "/data" { print $1 }' overlay/etc/fstab)"

# Partition-number derivation must cope with both node spellings.
check "part number from mmcblk1p4" "4" "$(printf '%s' /dev/mmcblk1p4 | sed 's/^.*[^0-9]//')"
check "part number from sda4" "4" "$(printf '%s' /dev/sda4 | sed 's/^.*[^0-9]//')"

# The boot script is only parsed by U-Boot, on the board, with no console on a
# headless unit - so quoting mistakes are expensive to find. mkimage wraps the
# text without checking it, and there is no offline U-Boot parser, so check the
# structure here instead.
# Comments may contain apostrophes, so only the script's own statements count.
check "boot.cmd.in single quotes balance" "0" \
	"$(( $(grep -v '^[[:space:]]*#' boot/boot.cmd.in | tr -cd "'" | wc -c) % 2 ))"
check "pistar_loadfdt is defined" "1" \
	"$(grep -c '^setenv pistar_loadfdt' boot/boot.cmd.in)"
check "pistar_loadfdt is used" "1" \
	"$(grep -c 'run pistar_loadfdt' boot/boot.cmd.in)"
check "device tree load falls back to the image default" "1" \
	"$(grep -c '\${pistar_dir}/\${pistar_dtb}' boot/boot.cmd.in)"
check "device tree load falls back to U-Boot's own answer" "1" \
	"$(grep -c '\${pistar_dir}/\${fdtfile}' boot/boot.cmd.in)"

# Every board this image claims must have its tree staged, or a board in the
# family silently boots a sibling's device tree. The default tree counts: it is
# staged the same way, so the check is DTB and DTB_EXTRA together. Checking
# DTB_EXTRA alone said the XU4 tree was missing from the moment it became the
# default, which is the one tree the image certainly ships.
odroid_trees() {
	sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s %s" "$DTB" "$DTB_EXTRA"'
}
for t in xu3 xu3-lite xu4 hc1; do
	check "odroid ships the ${t} tree" "1" \
		"$(odroid_trees | tr ' ' '\n' | grep -c "^exynos5422-odroid${t}\.dtb$")"
done
check "install_slot_boot stages the extra trees" "1" \
	"$(grep -c 'for d in \$BOOTSLOT_DTB_EXTRA' \
		overlay/usr/local/lib/pistar-os/bootslot.sh)"
check "a missing sibling tree fails the build" "1" \
	"$(grep -c 'bootslot: \$src/dtbs-lts/\$d not found' \
		overlay/usr/local/lib/pistar-os/bootslot.sh)"

# Header peripherals: the extra UARTs and the I2C buses an OLED needs.
for b in nanopi-neo orangepi-zero; do
	for u in 1c28400 1c28800 1c28c00; do
		check "$b enables serial@$u" "1" \
			"$(sh -c ". ./boot/boards/$b.conf; printf '%s' \"\$DTB_ENABLE_UARTS\"" \
				| grep -c "/soc/serial@$u:")"
	done
	check "$b wires each UART to a pin group" "3" \
		"$(sh -c ". ./boot/boards/$b.conf; printf '%s' \"\$DTB_ENABLE_UARTS\"" \
			| grep -o 'uart[0-9]-pins' | grep -c .)"
	check "$b enables i2c0 for OLED displays" "1" \
		"$(sh -c ". ./boot/boards/$b.conf; printf '%s' \"\$DTB_ENABLE_NODES\"" \
			| grep -c '/soc/i2c@1c2ac00')"
	# PE12/PE13 are the camera interface, not the GPIO header.
	check "$b leaves the camera-pin i2c2 alone" "0" \
		"$(sh -c ". ./boot/boards/$b.conf; printf '%s' \"\$DTB_ENABLE_NODES\"" \
			| grep -c '/soc/i2c@1c2b400')"
done

check "odroid enables its two header i2c buses" "2" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "$DTB_ENABLE_NODES"' \
		| grep -o '/soc/i2c@[0-9a-f]*' | grep -c .)"
# Exynos serial nodes carry no status at all, which already means enabled.
check "odroid needs no UART enabling" "" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "${DTB_ENABLE_UARTS:-}"')"

check "the build enables status-only nodes" "1" \
	"$(grep -c 'for node in \${DTB_ENABLE_NODES:-}' .github/workflows/build.yml)"
check "the build wires UART pin muxes" "1" \
	"$(grep -c 'for entry in \${DTB_ENABLE_UARTS:-}' .github/workflows/build.yml)"
# Enabling a node whose pins are muxed elsewhere yields a dead device.
check "the build refuses a node with no pin group" "1" \
	"$(grep -c 'would not mux its pins' .github/workflows/build.yml)"
# The phandle differs between trees with identical node paths, so it must be
# read from the tree being patched - a hardcoded one would mux the wrong pins.
check "the build reads the phandle from the tree" "1" \
	"$(grep -c 'fdtget -t x "\$DTB_PATH" "\$pins" phandle' .github/workflows/build.yml)"
check "the drop loop tolerates an enable-only board" "1" \
	"$(grep -c 'for entry in \${DTB_DROP_PROPS:-}' .github/workflows/build.yml)"
# Only the console UART gets a login prompt; the header UARTs are for hats.
check "only one getty line is ever added" "1" \
	"$(grep -c 'respawn:/sbin/getty' .github/workflows/build.yml)"
# Twice: the build writes the line, then asserts it is there afterwards.
check "the getty is bound to the console UART" "2" \
	"$(grep -c '\${CONSOLE_TTY}::respawn:' .github/workflows/build.yml)"

# --- pistar-sd2mmc ships only where it applies, and gates on the hardware -----
SD2MMC=overlay-boards/odroid-xu4/usr/local/bin/pistar-sd2mmc
check "pistar-sd2mmc is in the odroid board overlay" "1" \
	"$( [ -f "$SD2MMC" ] && echo 1 || echo 0 )"
check "it is not in the shared overlay" "0" \
	"$(ls overlay/usr/local/bin/ 2>/dev/null | grep -c 'sd2mmc\|emmc')"
check "no board overlay for nanopi-neo" "0" \
	"$( [ -d overlay-boards/nanopi-neo ] && echo 1 || echo 0 )"
check "no board overlay for orangepi-zero" "0" \
	"$( [ -d overlay-boards/orangepi-zero ] && echo 1 || echo 0 )"
check "the build copies the board overlay in" "1" \
	"$(grep -c 'cp -a "overlay-boards/\$BOARD/\." /mnt/root/' .github/workflows/build.yml)"
# The device tree is the authority: pistar-os.conf can be edited or copied.
check "it gates on the device tree compatible" "1" \
	"$(grep -c 'hardkernel,odroid-' "$SD2MMC")"
check "it refuses to run on another board" "1" \
	"$(grep -c 'only for Odroid XU3/XU4/HC1/HC2' "$SD2MMC")"
# Direction matters: running it from the eMMC would copy eMMC onto a card.
check "it refuses to run from the eMMC" "1" \
	"$(grep -c 'already running from the eMMC' "$SD2MMC")"
check "the source must be an SD card" "1" \
	"$(grep -c 'SRC_TYPE=\$(mmc_type' "$SD2MMC")"

# The three things that stopped a migrated eMMC booting. Each is a one line
# mistake that leaves the migration looking like it worked.
#
# The user area below the first partition keeps a factory U-Boot environment
# unless it is cleared: parted rewrites sector 0 and the first mkfs starts at
# 1 MiB, so nothing else touches the space between.
check "it clears the target's bootloader area" "1" \
	"$(grep -c 'dd if=/dev/zero of="\$TARGET" bs=512 count=2048' "$SD2MMC")"
# Retiring only partitions 2-4 left both disks answering to BOOT.
check "label retirement covers the boot partition" "1" \
	"$(grep -c '1:BOOT 2:rootfs-a 3:rootfs-b 4:data' "$SD2MMC")"
# e2label cannot write a FAT label, and the failure was swallowed.
check "a FAT label is retired with fatlabel" "1" \
	"$(grep -c 'fatlabel "\$dev" "\${lbl}-sd"' "$SD2MMC")"
check "fatlabel is a declared dependency" "1" \
	"$(grep -c 'e2label fatlabel blkid' "$SD2MMC")"
# U-Boot scans mmc2 before mmc0, so the switch alone does not decide.
check "it says the card has to come out" "1" \
	"$(grep -c 'take the card out' "$SD2MMC")"

# The migrated slot.conf has to carry every key the shipped one does. Writing
# only ACTIVE_SLOT left pistar-slot-info reporting "not installed" for a slot
# that was fully populated, and pistar-upgrade reads these to decide what is
# installed where.
for k in ACTIVE_SLOT PREVIOUS_SLOT PENDING BOOT_TRIES SLOT_A_VERSION SLOT_B_VERSION; do
	check "migrated slot.conf carries $k" "1" \
		"$(sed -n '/cat > \/run\/pistar-emmc\/boot\/slot.conf/,/^SLOTCONF$/p' "$SD2MMC" \
			| grep -c "^${k}=")"
done
# Empty bookkeeping is better than a failed migration, so this must not die.
check "a missing version does not abort the migration" "1" \
	"$(grep -c 'slot A recorded without one' "$SD2MMC")"

# --- iomem=relaxed ------------------------------------------------------------
# wiringPi mmaps /dev/mem for the GPIO block and this kernel is built
# CONFIG_IO_STRICT_DEVMEM=y, which refuses a region a driver has claimed. Every
# board here runs that kernel and ships a wiringPi fork that maps registers, so
# every board needs it; without it "gpio readall" fails with EPERM.
for b in nanopi-neo orangepi-zero odroid-xu4; do
	check "${b} passes iomem=relaxed" "1" \
		"$(sh -c ". ./boot/boards/${b}.conf; printf '%s' \"\$EXTRA_BOOTARGS\"" \
			| grep -c 'iomem=relaxed')"
done
# The Odroid had earlycon before this and must still have it: it is the only
# way a silent failure between "Starting kernel" and console init is visible.
check "odroid keeps earlycon alongside it" "1" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "$EXTRA_BOOTARGS"' \
		| grep -c 'earlycon')"
# Two values in one variable only survive if it is quoted.
check "odroid EXTRA_BOOTARGS is quoted" "1" \
	"$(grep -c '^EXTRA_BOOTARGS="earlycon iomem=relaxed"$' boot/boards/odroid-xu4.conf)"

# --- status LED heartbeat -----------------------------------------------------
# The trigger is a module on this kernel and nothing autoloads it, so every
# board needs it listed or its LED stays at trigger=none.
check "ledtrig-heartbeat is installed for every board" "1" \
	"$(grep -c '^        ledtrig-heartbeat$' .github/workflows/build.yml)"
# The Neo and the XU4 carry linux,default-trigger in their own device trees;
# only the Orange Pi needs it added, so only it should carry the property.
check "orangepi sets the LED trigger in its tree" "1" \
	"$(sh -c '. ./boot/boards/orangepi-zero.conf; printf "%s" "$DTB_SET_PROPS"' \
		| grep -c 'linux,default-trigger=heartbeat')"
for b in nanopi-neo odroid-xu4; do
	check "${b} does not duplicate the LED trigger" "0" \
		"$(sh -c ". ./boot/boards/${b}.conf; printf '%s' \"\$DTB_SET_PROPS\"" \
			| grep -c 'default-trigger')"
done
# Every entry has to split into node, property and value or the loop silently
# writes a property named after the whole string.
for e in $(sh -c '. ./boot/boards/orangepi-zero.conf; printf "%s" "$DTB_SET_PROPS"'); do
	case "$e" in
		*:*=*) check "DTB_SET_PROPS entry is node:prop=value ($e)" "ok" "ok" ;;
		*) check "DTB_SET_PROPS entry is node:prop=value ($e)" "ok" "malformed" ;;
	esac
done
# fdtget with a node and no property is a usage error, not an existence check,
# so the -p is what stops the guard failing on every board.
check "the node guard uses fdtget -p" "1" \
	"$(grep -c 'sudo fdtget -p "\$DTB_PATH" "\$node" >/dev/null 2>&1 || {' \
		.github/workflows/build.yml)"
# The step is skipped entirely unless one of the patch variables is set.
check "the patch step is gated on DTB_SET_PROPS" "1" \
	"$(grep -c "env.DTB_SET_PROPS != ''" .github/workflows/build.yml)"

# --- per board modules --------------------------------------------------------
# The setup script sees only what alpine-build-env exports. A variable left out
# of it expands to empty under set -e rather than failing, so the modules would
# simply never be written and the build would still pass.
check "EXTRA_MODULES is exported into the chroot" "1" \
	"$(grep -c 'export EXTRA_MODULES="\${EXTRA_MODULES}"' .github/workflows/build.yml)"
check "EXTRA_MODULES is carried from the board config" "1" \
	"$(grep -c 'echo "EXTRA_MODULES=\${EXTRA_MODULES:-}"' .github/workflows/build.yml)"
# The Odroid LED is PWM driven, so it needs the controller as well as the LED
# class, and leds-pwm alone would defer forever waiting for the PWM.
check "odroid loads the PWM LED modules" "pwm-samsung leds-pwm" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "$EXTRA_MODULES"')"
# Allwinner autoloads leds-gpio, verified on hardware, so these stay empty.
for b in nanopi-neo orangepi-zero; do
	check "${b} needs no extra modules" "" \
		"$(sh -c ". ./boot/boards/${b}.conf; printf '%s' \"\$EXTRA_MODULES\"")"
done

# --- --clear mode -------------------------------------------------------------
# Reflashing the card puts the canonical labels back, so from then on the eMMC
# is the one that has to stand down. Same gates as the migration bar one:
# clearing is allowed from the disk being cleared, which is the state a board is
# in when the eMMC has taken the boot over.
check "there is a --clear mode" "1" \
	"$(grep -c -- '--clear) MODE=clear; shift ;;' "$SD2MMC")"
check "it clears the gap, not just sector 0" "1" \
	"$(grep -c 'count="\$GAP_SECTORS"' "$SD2MMC")"
check "boot0 is only cleared on request" "1" \
	"$(grep -c -- '--bootloader) CLEAR_BOOTLOADER=1; shift ;;' "$SD2MMC")"
# Silently ignoring it would leave someone believing boot0 had been cleared.
check "--bootloader without --clear is rejected" "1" \
	"$(grep -c 'only applies with --clear' "$SD2MMC")"
# The one gate that differs by mode, and the reason the modes share a tool.
check "clearing is allowed from the eMMC" "1" \
	"$(grep -c '\[ "\$MODE" = clear \] || die "this system is already running from the eMMC"' "$SD2MMC")"
check "migrating still refuses to run from the eMMC" "1" \
	"$(grep -c 'MMC) \[ "\$MODE" = clear \]' "$SD2MMC")"
# Type AND boot partition, so a card can never reach the dd calls.
check "the target is proved to be eMMC twice" "1" \
	"$(grep -c 'so it is not an eMMC' "$SD2MMC")"
# Clearing the only bootable medium leaves a board that does not come back.
check "it warns when no card is present" "1" \
	"$(grep -c 'no SD card is present' "$SD2MMC")"
check "no separate clearing tool is shipped" "0" \
	"$(ls overlay-boards/odroid-xu4/usr/local/bin/ 2>/dev/null | grep -c 'emmc-clear')"
check "the target must be real eMMC" "1" \
	"$(grep -c 'is not eMMC' "$SD2MMC")"
check "it will not install onto the booted disk" "1" \
	"$(grep -c 'refusing to install onto the disk we booted from' "$SD2MMC")"
# The whole bootloader trick rests on this offset relationship.
check "odroid declares the eMMC boot partition" "boot0" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "$EMMC_BOOT_PART"')"
check "odroid declares the one-sector shift" "1" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "$EMMC_BOOT_SHIFT"')"
# U-Boot reads its environment from the same sector on both media.
check "odroid declares the env sector" "2015" \
	"$(sh -c '. ./boot/boards/odroid-xu4.conf; printf "%s" "$EMMC_ENV_SECTOR"')"
check "the sunxi boards declare no eMMC boot" "" \
	"$(sh -c '. ./boot/boards/nanopi-neo.conf; printf "%s" "${EMMC_BOOT_PART:-}"')"

# wiringPi reaches the GPIO block by mmap()ing /dev/mem, which the kernel
# refuses for a region a driver already claims, so every board needs
# iomem=relaxed. The Odroid's was silently absent on an upgraded board for want
# of the merge above; this keeps it from going missing in a board file too.
for b in nanopi-neo orangepi-zero odroid-xu4; do
	EB=$(sh -c ". ./boot/boards/$b.conf; printf '%s' \"\${EXTRA_BOOTARGS:-}\"")
	contains "$b declares iomem=relaxed" " $EB " " iomem=relaxed "
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
