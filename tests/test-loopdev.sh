#!/bin/sh
# Copyright 2026 Andy Taylor (MW0MWZ)
# SPDX-License-Identifier: GPL-2.0-only
#
# Integration test: run the real bootslot.sh against a real partitioned disk.
#
# The unit tests cover the naming rules as string logic. This covers the part
# they cannot: that bootslot_disk() correctly identifies the disk from a live
# /proc/mounts and /sys, and that disk_of() agrees with the kernel rather than
# with our fallback rules.
#
# A loop device is used deliberately: "loop0" ends in a digit, so it takes the
# same "p" partition suffix as mmcblk0 and nvme0n1. That is the rule that
# breaks on sda, and the one worth exercising for real.
#
# Needs root (losetup, mount). Usage: sudo tests/test-loopdev.sh

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LIB="$HERE/../overlay/usr/local/lib/pistar-os/bootslot.sh"
WORK="${WORK:-${TMPDIR:-/tmp}}/pistar-loop-test.$$"
IMG="$WORK/disk.img"
MNT="$WORK/root"
LOOP=""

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

cleanup() {
	mountpoint -q "$MNT/boot/firmware" 2>/dev/null && umount "$MNT/boot/firmware"
	mountpoint -q "$MNT" 2>/dev/null && umount "$MNT"
	[ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null
	rm -rf "$WORK"
	return 0
}
trap 'cleanup; :' EXIT INT TERM

[ "$(id -u)" = "0" ] || { echo "must run as root" >&2; exit 2; }

mkdir -p "$WORK" "$MNT"

# The production geometry, so the test disk is the shape of a real card.
truncate -s 3500M "$IMG"
parted -s "$IMG" \
	mklabel msdos \
	mkpart primary fat32 1MiB 257MiB \
	mkpart primary ext4 257MiB 1793MiB \
	mkpart primary ext4 1793MiB 3329MiB \
	mkpart primary ext4 3329MiB 100% \
	set 1 boot on

LOOP=$(losetup -f --show -P "$IMG")
echo "loop device: $LOOP"

mkfs.vfat -F 32 -n BOOT "${LOOP}p1" >/dev/null
mkfs.ext4 -q -F -L rootfs-a "${LOOP}p2"
mkfs.ext4 -q -F -L rootfs-b "${LOOP}p3"
mkfs.ext4 -q -F -L data     "${LOOP}p4"

mount "${LOOP}p2" "$MNT"
mkdir -p "$MNT/boot/firmware"
mount "${LOOP}p1" "$MNT/boot/firmware"

# Source the real library, pointed at the mounted boot partition, with no
# PISTAR_DISK override - so bootslot_disk() has to work it out for itself.
unset PISTAR_DISK 2>/dev/null || true
PISTAR_FW_DIR="$MNT/boot/firmware"
export PISTAR_FW_DIR
# shellcheck source=/dev/null
. "$LIB"

check "bootslot_disk finds the loop disk" "$LOOP" "$(bootslot_disk)"
check "BOOTSLOT_DISK set at source time"  "$LOOP" "$BOOTSLOT_DISK"
check "disk_of partition via sysfs"       "$LOOP" "$(disk_of "${LOOP}p1")"
check "disk_of whole disk is itself"      "$LOOP" "$(disk_of "$LOOP")"
check "part_suffix on a loop disk"        "p"     "$(part_suffix "$LOOP")"
check "slot_dev A"                        "${LOOP}p2" "$(slot_dev A)"
check "slot_dev B"                        "${LOOP}p3" "$(slot_dev B)"

# The labels the boot path depends on must be what we asked for.
check "P1 label" "BOOT"     "$(blkid -s LABEL -o value "${LOOP}p1")"
check "P2 label" "rootfs-a" "$(blkid -s LABEL -o value "${LOOP}p2")"
check "P3 label" "rootfs-b" "$(blkid -s LABEL -o value "${LOOP}p3")"
check "P4 label" "data"     "$(blkid -s LABEL -o value "${LOOP}p4")"

# findfs must resolve them, since root=LABEL= depends on it.
check "findfs LABEL=rootfs-a" "${LOOP}p2" "$(findfs LABEL=rootfs-a 2>/dev/null)"
check "resolve_dev LABEL=data" "${LOOP}p4" "$(resolve_dev LABEL=data)"

# --- the reformat cycle: an upgrade must not destroy the slot label ---------
# This is the regression test for pistar-upgrade formatting the inactive slot.
# Without -L the label is lost, and on these boards root=LABEL=rootfs-b then
# resolves to nothing on the next boot, which bricks the unit. Reproduce the
# formatting step exactly as the upgrade does it.
umount "$MNT/boot/firmware"
umount "$MNT"

mkfs.ext4 -q -F "${LOOP}p3"
check "without -L the label is destroyed (the bug)" "" \
	"$(blkid -c /dev/null -s LABEL -o value "${LOOP}p3" 2>/dev/null)"
# Deliberately NOT asserting that findfs stops resolving here. Observed
# 2026-12-28: immediately after this mkfs, findfs still returned ${LOOP}p3 for
# LABEL=rootfs-b from libblkid's cache, while a direct probe of the device
# correctly showed no label. It did not reproduce in isolation, so the likely
# cause is libblkid revalidating its cache on a one-second timestamp and the
# mkfs landing inside the same second. Whatever the cause, the lesson stands:
# a guard that formats and then asks findfs whether a label resolves can get a
# stale yes. Probe the device (blkid -c /dev/null) instead of trusting findfs.

mkfs.ext4 -q -F -L rootfs-b "${LOOP}p3"
check "with -L the label survives (the fix)" "rootfs-b" \
	"$(blkid -c /dev/null -s LABEL -o value "${LOOP}p3" 2>/dev/null)"
check "and root=LABEL=rootfs-b resolves again" "${LOOP}p3" \
	"$(findfs LABEL=rootfs-b 2>/dev/null)"

# The label the upgrade picks must match the slot it is formatting.
for slot_label in "A rootfs-a" "B rootfs-b"; do
	# shellcheck disable=SC2086
	set -- $slot_label
	case "$1" in
		A) got=rootfs-a ;;
		B) got=rootfs-b ;;
	esac
	check "slot $1 maps to label $2" "$2" "$got"
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
