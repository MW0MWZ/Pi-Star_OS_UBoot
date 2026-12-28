#!/bin/sh
# Copyright 2026 Andy Taylor (MW0MWZ)
# SPDX-License-Identifier: GPL-2.0-only
#
# Unit tests for the disk and partition naming helpers in bootslot.sh.
#
# These are the rules that decide what goes in root= and in fstab, so a mistake
# here produces a box that does not boot. The partition suffix in particular is
# easy to get wrong: mmcblk0 + p2 and nvme0n1 + p2 take a "p", sda + 2 does not.
#
# Run with no arguments. Exits non-zero on the first failing assertion count.

set -u

LIB="${LIB:-$(CDPATH= cd -- "$(dirname -- "$0")/../overlay/usr/local/lib/pistar-os" && pwd)/bootslot.sh}"

# Make sourcing deterministic: without this, bootslot.sh probes the real
# /proc/mounts of whatever machine the tests run on.
PISTAR_DISK=/dev/mmcblk0
export PISTAR_DISK
# shellcheck source=/dev/null
. "$LIB"

PASS=0
FAIL=0

check() { # check DESCRIPTION EXPECTED ACTUAL
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL: %s\n      expected: %s\n      actual:   %s\n' "$1" "$2" "$3"
	fi
}

# --- part_suffix: "p" only when the disk name ends in a digit ---------------
check "part_suffix mmcblk0" "p"  "$(part_suffix /dev/mmcblk0)"
check "part_suffix nvme0n1" "p"  "$(part_suffix /dev/nvme0n1)"
check "part_suffix loop0"   "p"  "$(part_suffix /dev/loop0)"
check "part_suffix sda"     ""   "$(part_suffix /dev/sda)"
check "part_suffix sdb"     ""   "$(part_suffix /dev/sdb)"
check "part_suffix vda"     ""   "$(part_suffix /dev/vda)"

# --- disk_of_name: partition name back to its disk --------------------------
check "disk_of_name mmcblk0p2" "mmcblk0" "$(disk_of_name mmcblk0p2)"
check "disk_of_name mmcblk1p4" "mmcblk1" "$(disk_of_name mmcblk1p4)"
check "disk_of_name nvme0n1p2" "nvme0n1" "$(disk_of_name nvme0n1p2)"
check "disk_of_name loop0p1"   "loop0"   "$(disk_of_name loop0p1)"
check "disk_of_name sda2"      "sda"     "$(disk_of_name sda2)"
check "disk_of_name sdb3"      "sdb"     "$(disk_of_name sdb3)"
check "disk_of_name vda2"      "vda"     "$(disk_of_name vda2)"
# Two digits: the Odroid can present mmcblk1, and a tenth partition is legal
check "disk_of_name sda10"     "sda"     "$(disk_of_name sda10)"
check "disk_of_name mmcblk0p10" "mmcblk0" "$(disk_of_name mmcblk0p10)"

# --- slot_dev: the composition that actually lands in root= -----------------
for disk_expect in \
	"/dev/mmcblk0 /dev/mmcblk0p2 /dev/mmcblk0p3" \
	"/dev/mmcblk1 /dev/mmcblk1p2 /dev/mmcblk1p3" \
	"/dev/nvme0n1 /dev/nvme0n1p2 /dev/nvme0n1p3" \
	"/dev/sda /dev/sda2 /dev/sda3" \
	"/dev/sdb /dev/sdb2 /dev/sdb3" \
	"/dev/loop0 /dev/loop0p2 /dev/loop0p3"
do
	# shellcheck disable=SC2086
	set -- $disk_expect
	BOOTSLOT_DISK="$1"
	check "slot_dev A on $1" "$2" "$(slot_dev A)"
	check "slot_dev B on $1" "$3" "$(slot_dev B)"
done
BOOTSLOT_DISK=/dev/mmcblk0

# --- slot_part / other_slot -------------------------------------------------
check "slot_part A" "2" "$(slot_part A)"
check "slot_part B" "3" "$(slot_part B)"
check "other_slot A" "B" "$(other_slot A)"
check "other_slot B" "A" "$(other_slot B)"
if slot_part Z >/dev/null 2>&1; then
	FAIL=$((FAIL + 1)); echo "FAIL: slot_part Z should fail"
else
	PASS=$((PASS + 1))
fi

# --- resolve_dev ------------------------------------------------------------
check "resolve_dev passes a device through" "/dev/sda2" "$(resolve_dev /dev/sda2)"
check "resolve_dev rejects junk"            ""          "$(resolve_dev wibble)"
check "resolve_dev empty spec is empty or a real root" \
	"" "$(resolve_dev '' | grep -c '^/dev/root$' | sed 's/^0$//')"

# --- running_slot must cope with a label in root= ---------------------------
# U-Boot boards boot root=LABEL=rootfs-a, because the busybox mount in Alpine's
# initramfs cannot resolve PARTUUID. Comparing that label against slot_dev's
# /dev/mmcblkXp2 never matches, so this returned empty on every such board, and
# pistar-upgrade quietly fell back to slot.conf - losing the ground truth it
# relies on to never reformat the slot it is running from.
BOOTSLOT_PLATFORM=uboot
root_spec() { echo "LABEL=rootfs-a"; }
check "running_slot from a label (A)" "A" "$(running_slot)"
root_spec() { echo "LABEL=rootfs-b"; }
check "running_slot from a label (B)" "B" "$(running_slot)"
root_spec() { echo "/dev/mmcblk0p2"; }
check "running_slot from a device path" "A" "$(running_slot)"
root_spec() { echo "/dev/mmcblk0p3"; }
check "running_slot from a device path (B)" "B" "$(running_slot)"
# A disk whose name differs from the one slot_dev builds - a migrated eMMC read
# while the source card is still plugged in - still resolves by partition.
root_spec() { echo "/dev/mmcblk2p3"; }
check "running_slot on a different disk" "B" "$(running_slot)"
# And it must still say "I do not know" rather than guess.
root_spec() { echo ""; }
check "running_slot with no root=" "" "$(running_slot)"
root_spec() { echo "LABEL=not-ours"; }
check "running_slot on a foreign label" "" "$(running_slot)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
