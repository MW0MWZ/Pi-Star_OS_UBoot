# shellcheck shell=sh
# bootslot.sh - per-slot boot files on the boot partition
# Part of Pi-Star OS. Sourced by pistar-upgrade, pistar-rollback,
# pistar-slot-info, the pistar-boot-layout service and the image build.
#
# Each root slot has its own directory on the boot partition holding its
# kernels, device trees, overlays and cmdline.txt:
#
#   /boot/firmware/slotA/   root=/dev/mmcblk0p2
#   /boot/firmware/slotB/   root=/dev/mmcblk0p3
#
# The firmware picks one through os_prefix in config.txt, so switching
# slots is a single small write and an upgrade never touches the running
# slot's boot files. GPU firmware (start*.elf, fixup*.dat, bootcode.bin)
# stays shared at the root: it is loaded before config.txt is read.

BOOTSLOT_FW_DIR="${PISTAR_FW_DIR:-/boot/firmware}"

# ---------------------------------------------------------------------------
# Working out which disk we are on.
#
# The disk is NOT assumed to be /dev/mmcblk0. On the Odroid the SD card may be
# mmcblk0 or mmcblk1 depending on whether eMMC is fitted, and on a Raspberry Pi
# the same code has to cope with NVMe and USB. Partition naming differs too:
# mmcblk0 + p2, nvme0n1 + p2, loop0 + p2, but sda + 2 - the "p" is only used
# when the disk name ends in a digit.
# ---------------------------------------------------------------------------

# part_suffix DISK - "p" if partitions need one, otherwise empty
part_suffix() {
	case "$1" in
		*[0-9]) echo p ;;
		*) echo "" ;;
	esac
}

# disk_of_name NAME - pure string reduction of a partition name to its disk.
# Kept separate from disk_of so it can be unit-tested without any /sys.
# Only valid for names that really are partitions.
disk_of_name() {
	case "$1" in
		*[0-9]p[0-9]*) echo "${1%p[0-9]*}" ;;
		*[!0-9][0-9]*) echo "${1%%[0-9]*}" ;;
		*) echo "$1" ;;
	esac
}

# disk_of DEV - whole-disk device for a partition device. Uses sysfs where it
# can, because that is authoritative, and falls back to the string rules.
disk_of() {
	name=${1#/dev/}
	sysfs="${PISTAR_SYSFS:-/sys}/class/block/$name"
	if [ -e "$sysfs" ]; then
		if [ -f "$sysfs/partition" ]; then
			parent=$(readlink -f "$sysfs/..") || parent=""
			[ -n "$parent" ] && { echo "/dev/$(basename "$parent")"; return 0; }
		else
			echo "/dev/$name"
			return 0
		fi
	fi
	echo "/dev/$(disk_of_name "$name")"
}

# resolve_dev SPEC - canonical device path for a root=/fstab style spec,
# understanding PARTUUID=, UUID=, LABEL= and PARTLABEL= as well as a path.
# Empty output means it could not be resolved.
resolve_dev() {
	case "$1" in
		PARTUUID=*|UUID=*|LABEL=*|PARTLABEL=*)
			findfs "$1" 2>/dev/null || echo ""
			;;
		/dev/root|"")
			awk '$2 == "/" { print $1; exit }' /proc/mounts 2>/dev/null \
				| grep -v '^/dev/root$' || echo ""
			;;
		/dev/*)
			echo "$1"
			;;
		*)
			echo ""
			;;
	esac
}

# root_spec - the raw root= value the kernel was given, else the mounted /
root_spec() {
	spec=$(tr ' ' '\n' < /proc/cmdline 2>/dev/null | sed -n 's/^root=//p' | head -1)
	[ -n "$spec" ] || spec=$(awk '$2 == "/" { print $1; exit }' /proc/mounts 2>/dev/null)
	echo "$spec"
}

# bootslot_disk - the disk carrying our four partitions, at runtime.
# Prefers whatever backs the boot partition, since that is P1 of our disk by
# definition; falls back to the root device, because pistar-data-resize runs
# before localmount and so runs with the boot partition not yet mounted.
bootslot_disk() {
	d=$(awk -v m="$BOOTSLOT_FW_DIR" '$2 == m { print $1; exit }' /proc/mounts 2>/dev/null)
	[ -n "$d" ] || d=$(root_spec)
	d=$(resolve_dev "$d")
	if [ -n "$d" ]; then
		disk_of "$d"
	else
		echo /dev/mmcblk0
	fi
}

BOOTSLOT_DISK="${PISTAR_DISK:-$(bootslot_disk)}"

# ---------------------------------------------------------------------------
# Which boot mechanism this board uses.
#
#   rpi    the GPU firmware reads os_prefix from config.txt before the kernel
#          loads, so switching slots is one write to config.txt.
#   uboot  there is no such firmware. U-Boot runs boot.scr, which reads
#          ACTIVE_SLOT from slot.conf and loads that slot's kernel from the FAT
#          partition. slot.conf is therefore the real boot selector here, not
#          just bookkeeping, and must be written atomically.
#
# Detected from config.txt, which only exists on a Raspberry Pi.
# ---------------------------------------------------------------------------
bootslot_platform() {
	if [ -f "$BOOTSLOT_FW_DIR/config.txt" ]; then
		echo rpi
	else
		echo uboot
	fi
}

BOOTSLOT_PLATFORM="${PISTAR_PLATFORM:-$(bootslot_platform)}"

# Device tree for this board, e.g. sun8i-h3-nanopi-neo.dtb. Required on uboot;
# set in /etc/pistar-os.conf by the image build.
BOOTSLOT_DTB="${PISTAR_DTB:-}"

# Other device trees for boards this image also supports. The Odroid image
# covers XU3, XU3-Lite, XU4, HC1 and HC2, which upstream Linux describes with
# four separate trees (HC2 uses HC1's), so every one of them has to be on the
# boot partition for the claim to be true.
BOOTSLOT_DTB_EXTRA="${PISTAR_DTB_EXTRA:-}"

# slot_label SLOT - filesystem label for a slot's root partition
slot_label() {
	case "$1" in
		A) echo rootfs-a ;;
		B) echo rootfs-b ;;
		*) return 1 ;;
	esac
}

# slot_root_spec SLOT - what belongs in root= for this slot.
# On uboot this is a LABEL, not a device: Alpine's initramfs hands root=
# straight to busybox mount, which cannot resolve PARTUUID, and the device name
# is not stable across boards (mmcblk0 vs mmcblk1 on the Odroid).
slot_root_spec() {
	case "$BOOTSLOT_PLATFORM" in
		uboot) echo "LABEL=$(slot_label "$1")" ;;
		*) slot_dev "$1" ;;
	esac
}

# slot_boot_src ROOTDIR - where a freshly extracted rootfs keeps its boot files.
# The Raspberry Pi kernel packages install into /boot/firmware; Alpine's install
# into /boot.
# slot_boot_dir SLOT - where the bootloader loads this slot's kernel from, or
# empty on a Raspberry Pi still using the old shared layout. On the U-Boot
# boards the layout is always per slot: boot.scr reads slot.conf and loads from
# slot<X>/, and there is no config.txt or os_prefix to consult.
slot_boot_dir() {
	case "$BOOTSLOT_PLATFORM" in
		uboot)
			echo "$BOOTSLOT_FW_DIR/slot$1" ;;
		*)
			p=$(boot_prefix)
			[ -n "$p" ] && echo "$BOOTSLOT_FW_DIR/$p" || echo "" ;;
	esac
}

slot_boot_src() {
	case "$BOOTSLOT_PLATFORM" in
		uboot) echo "$1/boot" ;;
		*) echo "$1/boot/firmware" ;;
	esac
}

# slot_extras_src ROOT - where a release states the extra kernel arguments it
# needs, inside the root filesystem ROOT ("/" for the running one).
#
# Deliberately NOT derived from slot_boot_src, which differs per platform and
# would be wrong on the Raspberry Pi: there the FAT partition is mounted over
# /boot/firmware, so a file the rootfs carries at that path is shadowed and
# cannot be read on a running system at all. /boot is the root filesystem's own
# directory on both platforms, so one path serves both and the file stays per
# slot, which is the point - each slot must be able to state its own.
slot_extras_src() {
	echo "${1%/}/boot/cmdline-extra"
}

# seed_swclock ROOT - give the root filesystem ROOT ("/" for the running one) a
# swclock stamp, so that a boot from it starts near the present rather than at
# the openrc package's build date.
#
# These boards have no real-time clock, so the clock is always wrong at boot and
# the only question is by how much. swclock sets it from the mtime of
# /var/lib/misc/openrc-shutdowntime, which OpenRC writes at shutdown, so an
# ordinary reboot is out only by the downtime - a second, in practice. A root
# filesystem that has never been shut down, because it was just built or just
# extracted by an upgrade, carries no stamp at all, and the init script then
# falls back to the mtime of /sbin/openrc-run: the APK's build date, which is
# months stale and grows staler with every image built on the same openrc. That
# is the gap this closes, and what makes the documented "a new or replaced
# system starts at the image's date" true rather than aspirational.
#
# Never moves a stamp backwards. An automatic rollback is run by
# pistar-boot-watchdog in early boot, when this system's own clock is wrong -
# that is usually why the slot failed - so writing the current time onto the
# target slot there would replace a good stamp with a bad one. Monotonic means
# the call can only ever reduce the error, never add to it, which is the only
# guarantee worth having on a machine that cannot tell the time.
seed_swclock() {
	root="${1%/}"
	dir="$root/var/lib/misc"
	stamp="$dir/openrc-shutdowntime"

	# "/" leaves root empty, which is right for building the paths below but
	# names nothing to test, so check the root itself with the slash restored.
	[ -d "${root:-/}" ] || return 1
	mkdir -p "$dir" || return 1

	now=$(date +%s) || return 1
	if [ -e "$stamp" ]; then
		stamped=$(date -r "$stamp" +%s 2>/dev/null) || stamped=0
		[ "$now" -gt "$stamped" ] || return 0
	fi

	touch "$stamp" || return 1
}

# slot_conf_set KEY VALUE - change one key in slot.conf atomically, preserving
# every other line and the file's order. Atomic because on uboot a truncated
# slot.conf is an unbootable board, not merely lost bookkeeping.
slot_conf_set() {
	conf="$BOOTSLOT_FW_DIR/slot.conf"
	tmp="$conf.new"
	[ -f "$conf" ] || {
		echo "bootslot: $conf not found" >&2
		return 1
	}
	awk -v k="$1" -v v="$2" '
		$0 ~ "^[ \t]*" k "=" { print k "=" v; seen = 1; next }
		{ print }
		END { if (!seen) print k "=" v }
	' "$conf" > "$tmp" || return 1
	sync
	mv "$tmp" "$conf"
	sync
}

# slot_conf_get KEY - read one key from slot.conf without sourcing it
slot_conf_get() {
	sed -n "s/^[[:space:]]*$1=//p" "$BOOTSLOT_FW_DIR/slot.conf" 2>/dev/null \
		| tail -1 | tr -d '"\r' | sed 's/[[:space:]]*$//'
}

# slot_part SLOT - partition number for slot A or B
slot_part() {
	case "$1" in
		A) echo 2 ;;
		B) echo 3 ;;
		*) return 1 ;;
	esac
}

# slot_dev SLOT - block device for slot A or B
slot_dev() {
	echo "${BOOTSLOT_DISK}$(part_suffix "$BOOTSLOT_DISK")$(slot_part "$1")"
}

# other_slot SLOT - the other slot
other_slot() {
	case "$1" in
		A) echo B ;;
		B) echo A ;;
		*) return 1 ;;
	esac
}

# running_slot - the slot whose rootfs is mounted as / right now, i.e. the one
# the firmware actually booted. Ground truth from the kernel command line, with
# the mounted / device as a fallback; "" if it cannot be told. This is
# deliberately NOT active_slot(): after an install, config.txt points at the
# new slot while this still reports the one that is running - the slot an
# upgrade must never reformat.
running_slot() {
	spec=$(root_spec)
	[ -n "$spec" ] || { echo ""; return 0; }

	# Compare the spec as given first. On a U-Boot board the kernel is handed
	# root=LABEL=rootfs-a, so comparing that against slot_dev's /dev/mmcblkXp2
	# never matches and this used to return empty on every one of these boards -
	# which silently cost pistar-upgrade the ground truth it uses to avoid
	# reformatting the slot it is running from.
	for s in A B; do
		[ "$spec" = "$(slot_root_spec "$s")" ] && { echo "$s"; return 0; }
	done

	# Then by resolved device, which covers a root= that names the device
	# directly, a PARTUUID, or a label resolved through findfs.
	dev=$(resolve_dev "$spec")
	if [ -n "$dev" ]; then
		for s in A B; do
			[ "$dev" = "$(slot_dev "$s")" ] && { echo "$s"; return 0; }
		done
	fi

	# Last resort: the partition number the root device actually sits on, for a
	# disk whose name does not follow from the one in slot_dev (a migrated eMMC
	# being read while the card is still present, for instance).
	if [ -n "$dev" ]; then
		n=$(echo "${dev#/dev/}" | sed -n 's/.*[^0-9]\([0-9][0-9]*\)$/\1/p')
		for s in A B; do
			[ -n "$n" ] && [ "$n" = "$(slot_part "$s")" ] && { echo "$s"; return 0; }
		done
	fi

	echo ""
}

# root_dev - the real block device mounted as /, resolving the /dev/root alias
# (the kernel often lists / as /dev/root in /proc/mounts rather than the real
# partition). "" if it cannot be determined.
root_dev() {
	dev=$(awk '$2 == "/" { print $1; exit }' /proc/mounts 2>/dev/null)
	if [ "$dev" = "/dev/root" ]; then
		dev=$(readlink -f /dev/root 2>/dev/null || echo "$dev")
	fi
	echo "$dev"
}

# boot_prefix - os_prefix currently set in config.txt ("" if none)
boot_prefix() {
	sed -n 's/^[[:space:]]*os_prefix[[:space:]]*=[[:space:]]*//p' \
		"$BOOTSLOT_FW_DIR/config.txt" 2>/dev/null | tail -1 | tr -d '\r' | sed 's/[[:space:]]*$//'
}

# active_slot - the slot that will be booted next (A or B), or "" if it cannot
# be told. On rpi that is whatever os_prefix in config.txt points at; on uboot
# it is ACTIVE_SLOT in slot.conf, which is what boot.scr reads.
active_slot() {
	case "$BOOTSLOT_PLATFORM" in
		uboot)
			case "$(slot_conf_get ACTIVE_SLOT)" in
				A) echo A ;;
				B) echo B ;;
				*) echo "" ;;
			esac
			;;
		*)
			case "$(boot_prefix)" in
				slotA/) echo A ;;
				slotB/) echo B ;;
				*) echo "" ;;
			esac
			;;
	esac
}

# make_cmdline TEMPLATE SLOT [EXTRAS] - print TEMPLATE's kernel command line
# with root= pointing at SLOT, plus panic=10 (a panicking kernel reboots rather
# than hangs) and fsck.repair=yes. EXTRAS, if given, is a file of extra kernel
# arguments the installed release asks for; any whose key the line does not
# already set are merged in.
make_cmdline() {
	line=$(head -1 "$1" | tr -d '\r')
	# On uboot the file is consumed by "env import", which needs key=value, so
	# it is stored as "bootargs=...". Strip the prefix, work on the bare line,
	# and put it back at the end, so the logic below is identical on both
	# platforms and regenerating from a previous slot's file is idempotent.
	line=${line#bootargs=}

	# Extra arguments the release being installed asks for. An upgrade
	# regenerates the command line from the PREVIOUS slot's cmdline.txt, so
	# without this a parameter introduced by a later release would never reach
	# a board that was upgraded rather than rewritten - it would appear only on
	# a freshly flashed card, and silently be missing everywhere else. That is
	# how a board ended up running without iomem=relaxed while its own board
	# configuration set it.
	#
	# Merged by key, and only when absent: anything the line already sets is
	# left exactly as it stands, so a value deliberately changed on the box
	# still wins and nothing is ever removed here. Keys are kernel parameter
	# names, so they are safe to use unquoted as case patterns.
	if [ -n "${3:-}" ] && [ -f "$3" ]; then
		for arg in $(tr -d '\r' < "$3"); do
			key=${arg%%=*}
			case " $line " in
				*" $key="*|*" $key "*) continue ;;
			esac
			line="$line $arg"
		done
	fi

	dev=$(slot_root_spec "$2")
	case "$line" in
		*root=*) line=$(echo "$line" | sed "s|root=[^ ]*|root=$dev|") ;;
		*) line="$line root=$dev" ;;
	esac
	case " $line " in *" panic="*) ;; *) line="$line panic=10" ;; esac
	case " $line " in *" fsck.repair="*) ;; *) line="$line fsck.repair=yes" ;; esac
	# Alpine's initramfs mounts root with -o ${rootflags:-ro}, so without this
	# the system comes up read-only and OpenRC fails part way through. The
	# Raspberry Pi has no initramfs and mounts rw by default, which is why its
	# cmdline template does not carry this.
	if [ "$BOOTSLOT_PLATFORM" = "uboot" ]; then
		case " $line " in *" rootflags="*) ;; *) line="$line rootflags=rw" ;; esac
		# ext4 is a MODULE in Alpine's generic kernel, and nothing loads it
		# before the root mount. nlplug-findfs loads device drivers, not
		# filesystem drivers, and blkid reads the superblock raw, so the label
		# resolves perfectly well without ext4 being available. initramfs-init
		# only modprobes $KOPT_modules and $rootfstype, and we pass neither, so
		# busybox mount is called with no -t, has no filesystem type to try, and
		# fails with ENOENT.
		#
		# That failure reads as "mounting /dev/mmcblk0p2 on /sysroot failed: No
		# such file or directory", which looks exactly like a missing device and
		# sent the first NanoPi Neo bring-up chasing the MMC driver. The device
		# was there all along.
		#
		# rootfstype=ext4 fixes both halves: initramfs-init modprobes it, and
		# mount is given an explicit -t.
		case " $line " in *" rootfstype="*) ;; *) line="$line rootfstype=ext4" ;; esac
	fi
	# A quiet, graphical boot: no scrolling kernel log, no Pi logos, no
	# console cursor, and the screen never blanks. The Pi-Star logo and the
	# "connect here" screen run on tty7; Ctrl+Alt+F1 still gives a console.
	#
	# None of it applies to the U-Boot boards. They are headless - the NanoPi
	# Neo has no video output at all - so their console is the serial port and
	# there is no framebuffer to tidy up. Worse, "quiet" suppresses the kernel
	# messages that are the only diagnostics available on a board whose sole
	# output is that serial port: it hid the MMC probe during bring-up.
	if [ "$BOOTSLOT_PLATFORM" != "uboot" ]; then
		case " $line " in *" quiet "*) ;; *) line="$line quiet" ;; esac
		# logo.nologo is a Raspberry Pi kernel parameter; on a mainline kernel
		# it is an unknown parameter and only produces a warning.
		case " $line " in *" logo.nologo "*) ;; *) line="$line logo.nologo" ;; esac
		case " $line " in *" vt.global_cursor_default="*) ;; *) line="$line vt.global_cursor_default=0" ;; esac
		case " $line " in *" consoleblank="*) ;; *) line="$line consoleblank=0" ;; esac
	fi
	line=$(echo "$line" | sed 's/^ *//')
	if [ "$BOOTSLOT_PLATFORM" = "uboot" ]; then
		echo "bootargs=$line"
	else
		echo "$line"
	fi
}

# install_slot_boot SRC SLOT CMDLINE_TEMPLATE [EXTRAS] - (re)build SLOT's boot
# directory from the kernels, device trees and overlays in SRC (a
# /boot/firmware tree). Built as slotX.new and renamed into place, so an
# interruption leaves the previous copy intact.
#
# EXTRAS names a file of extra kernel arguments; it defaults to cmdline-extra
# beside the kernels in SRC, which is where a release states its own. Pass it
# explicitly to apply a different release's - pistar-boot-layout passes the
# running system's, so a board upgraded before this existed picks its arguments
# up on the next boot instead of needing a reflash.
install_slot_boot() {
	src="$1"
	slot="$2"
	template="$3"
	extras="${4:-$src/cmdline-extra}"
	[ -f "$extras" ] || extras=""
	dest="$BOOTSLOT_FW_DIR/slot$slot"
	new="$dest.new"

	rm -rf "$new"
	mkdir -p "$new"
	if [ "$BOOTSLOT_PLATFORM" = "uboot" ]; then
		# One kernel, one initramfs, one device tree - staged onto the FAT
		# partition. U-Boot deliberately never reads the ext4 slot: mkfs runs
		# on the device during an upgrade, so coupling bootability to
		# e2fsprogs' default feature set could brick a unit mid-upgrade.
		for f in vmlinuz-lts initramfs-lts; do
			if [ ! -f "$src/$f" ]; then
				rm -rf "$new"
				echo "bootslot: $src/$f not found" >&2
				return 1
			fi
			cp "$src/$f" "$new/"
		done
		if [ -z "$BOOTSLOT_DTB" ]; then
			rm -rf "$new"
			echo "bootslot: no device tree configured (PISTAR_DTB)" >&2
			return 1
		fi
		if [ ! -f "$src/dtbs-lts/$BOOTSLOT_DTB" ]; then
			rm -rf "$new"
			echo "bootslot: $src/dtbs-lts/$BOOTSLOT_DTB not found" >&2
			return 1
		fi
		cp "$src/dtbs-lts/$BOOTSLOT_DTB" "$new/"
		# Sibling boards. Missing one is a build error rather than something
		# to skip: the image claims to support them, and a board whose tree
		# is absent would fall back to another board's and misbehave in ways
		# that are hard to trace.
		for d in $BOOTSLOT_DTB_EXTRA; do
			if [ ! -f "$src/dtbs-lts/$d" ]; then
				rm -rf "$new"
				echo "bootslot: $src/dtbs-lts/$d not found" >&2
				return 1
			fi
			cp "$src/dtbs-lts/$d" "$new/"
		done
	else
		found=0
		for f in "$src"/kernel*.img; do
			[ -f "$f" ] || continue
			cp "$f" "$new/"
			found=1
		done
		if [ "$found" -eq 0 ]; then
			rm -rf "$new"
			echo "bootslot: no kernel*.img in $src" >&2
			return 1
		fi
		for f in "$src"/*.dtb; do
			[ -f "$f" ] && cp "$f" "$new/"
		done
		if [ -d "$src/overlays" ]; then
			cp -r "$src/overlays" "$new/overlays"
		fi
	fi
	make_cmdline "$template" "$slot" "$extras" > "$new/cmdline.txt"
	sync

	rm -rf "$dest.old"
	[ -d "$dest" ] && mv "$dest" "$dest.old"
	mv "$new" "$dest"
	rm -rf "$dest.old"
	sync
}

# sync_slot_cmdline SLOT [EXTRAS] - merge the RUNNING release's extra kernel
# arguments into SLOT's own cmdline.txt, in place. Prints the new line when it
# changed something and nothing when it did not.
#
# install_slot_boot applies a release's arguments when that release is
# installed - but the code doing the installing belongs to the PREVIOUS
# release, so the release that introduces an argument can never apply it. That
# would leave the argument waiting for a second upgrade, and a user cannot be
# relied on to perform one: in practice it would never arrive at all. This
# closes the gap on the running slot, at boot, once the slot has been marked
# good.
#
# Deliberately narrow. It rewrites one file, never restages kernels or device
# trees, writes nothing at all when the result is unchanged - so an ordinary
# boot does not touch the FAT partition - and refuses any result that has lost
# console= or root=. On these boards that file IS the boot: a line without a
# console leaves a headless board with no diagnostics, and one without a root
# leaves it unbootable.
sync_slot_cmdline() {
	slot="$1"
	extras="${2:-$(slot_extras_src /)}"
	cur="$BOOTSLOT_FW_DIR/slot$slot/cmdline.txt"

	[ -f "$cur" ] || { echo "bootslot: $cur not found" >&2; return 1; }
	# A release older than cmdline-extra states nothing; nothing to do.
	[ -f "$extras" ] || return 0

	new=$(make_cmdline "$cur" "$slot" "$extras") || return 1
	[ "$new" = "$(head -1 "$cur" | tr -d '\r')" ] && return 0

	case "$new" in
		*console=*) ;;
		*) echo "bootslot: refusing a command line with no console=" >&2
		   return 1 ;;
	esac
	case "$new" in
		*root=*) ;;
		*) echo "bootslot: refusing a command line with no root=" >&2
		   return 1 ;;
	esac

	# Write and rename rather than truncate in place: a half-written
	# cmdline.txt is a board that does not come back.
	printf '%s\n' "$new" > "$cur.new" || return 1
	sync
	mv "$cur.new" "$cur" || return 1
	sync
	echo "$new"
}

# set_active_slot SLOT - point config.txt's os_prefix at SLOT. The managed
# block is replaced by writing a temp file and renaming it over config.txt.
set_active_slot() {
	slot="$1"
	[ -d "$BOOTSLOT_FW_DIR/slot$slot" ] || {
		echo "bootslot: $BOOTSLOT_FW_DIR/slot$slot does not exist" >&2
		return 1
	}

	# uboot: boot.scr reads ACTIVE_SLOT from slot.conf. One atomic key change.
	if [ "$BOOTSLOT_PLATFORM" = "uboot" ]; then
		slot_conf_set ACTIVE_SLOT "$slot"
		return $?
	fi

	cfg="$BOOTSLOT_FW_DIR/config.txt"
	tmp="$cfg.tmp"
	# Drop any previous managed block and stray os_prefix lines
	awk '
		/^# >>> Pi-Star OS boot slot/ { skip = 1; next }
		/^# <<< Pi-Star OS boot slot/ { skip = 0; next }
		skip { next }
		/^[[:space:]]*os_prefix[[:space:]]*=/ { next }
		{ print }
	' "$cfg" > "$tmp"
	# os_prefix must apply to every model, so it needs an [all] filter -
	# unless the section in force at the end of the file already is one.
	filter=""
	last=$(sed -n 's/^[[:space:]]*\(\[[^]]*\]\).*/\1/p' "$tmp" | tail -1)
	if [ -n "$last" ] && [ "$last" != "[all]" ]; then
		filter="[all]
"
	fi
	cat >> "$tmp" <<EOF
# >>> Pi-Star OS boot slot (managed by pistar-upgrade / pistar-rollback)
# The active slot's kernels, device trees, overlays and cmdline.txt live
# under os_prefix. If this slot won't boot, edit this file on a PC and
# change slot$slot/ to slot$(other_slot "$slot")/.
${filter}os_prefix=slot$slot/
# <<< Pi-Star OS boot slot
EOF
	sync
	mv "$tmp" "$cfg"
	sync
}
