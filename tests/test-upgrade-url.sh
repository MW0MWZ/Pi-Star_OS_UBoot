#!/bin/sh
# test-upgrade-url.sh - pistar-upgrade's release asset URLs
#
# Copyright 2026 Andy Taylor (MW0MWZ)
# SPDX-License-Identifier: GPL-2.0-only
#
# A manifest names a version-stamped file, so that file must be fetched from
# the release it belongs to and never through the mutable "latest" alias, which
# resolves to whatever is newest at the moment of each separate request.
set -u

PASS=0
FAIL=0

check() { # check NAME EXPECTED ACTUAL
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		echo "FAIL: $1"
		echo "  expected: $2"
		echo "  actual:   $3"
	fi
}

SCRIPT="$(dirname "$0")/../overlay/usr/local/bin/pistar-upgrade"
[ -r "$SCRIPT" ] || { echo "cannot read $SCRIPT"; exit 1; }

# The script cannot be sourced: its preamble demands root and a real
# slot.conf before the functions are even defined. Take the two functions
# under test from the real source instead, so the test reads production
# code rather than a copy of it. If either is renamed this fails loudly.
EXTRACT=$(sed -n '/^die() {*/p;/^asset_url()/,/^}/p' "$SCRIPT")
case "$EXTRACT" in
	*asset_url*) ;;
	*) echo "could not extract asset_url from $SCRIPT"; exit 1 ;;
esac
case "$EXTRACT" in
	*die*) ;;
	*) echo "could not extract die from $SCRIPT"; exit 1 ;;
esac
eval "$EXTRACT"

GH="https://github.com/MW0MWZ/Pi-Star_OS_UBoot/releases"

# The asset comes from its OWN release, not from "latest".
UPDATE_URL="$GH/latest/download"
VERSION="2026.12.30.1"
check "rootfs is addressed by its release tag" \
	"$GH/download/2026.12.30.1/Pi-Star_OS-odroid-xu4-2026.12.30.1.rootfs.tar.xz" \
	"$(asset_url Pi-Star_OS-odroid-xu4-2026.12.30.1.rootfs.tar.xz)"
check "checksum follows the same release" \
	"$GH/download/2026.12.30.1/x.sha256" "$(asset_url x.sha256)"

# This is the regression: the live failure of 2026-12-30 was a .30.1 filename
# fetched while "latest" had become .30.2. Pinning to the tag makes the two
# requests self-consistent whatever "latest" does in between.
case "$(asset_url Pi-Star_OS-odroid-xu4-2026.12.30.1.rootfs.tar.xz)" in
	*/latest/*) FAIL=$((FAIL + 1)); echo "FAIL: asset still routed through latest" ;;
	*) PASS=$((PASS + 1)) ;;
esac

VERSION="2026.12.30.2"
check "a later version points at its own release" \
	"$GH/download/2026.12.30.2/r.tar.xz" "$(asset_url r.tar.xz)"

# A mirror or self-hosted directory keeps working exactly as before.
UPDATE_URL="https://mirror.example.org/pistar"
check "an unrecognised UPDATE_URL is used as-is" \
	"https://mirror.example.org/pistar/r.tar.xz" "$(asset_url r.tar.xz)"

# Asking for an asset before the manifest has been read is a bug, not a
# silently wrong URL.
UPDATE_URL="$GH/latest/download"
VERSION=""
if (asset_url r.tar.xz) >/dev/null 2>&1; then
	FAIL=$((FAIL + 1)); echo "FAIL: should refuse when the version is unknown"
else
	PASS=$((PASS + 1))
fi

# die must not use exit 1: a caller would read that as "up to date".
UPDATE_URL="$GH/latest/download"
VERSION=""
(asset_url r.tar.xz) >/dev/null 2>&1
check "refusal exits 2, not 1" "2" "$?"

# --- the manifest must not be left in /data ---------------------------------
# --check runs unattended from crond, so a manifest it leaves behind is a file
# on every hotspot that nothing ever removes.

check "an EXIT trap removes the manifest" "1" \
	"$(grep -c '^trap .rm -f "\$TMP_DIR/\$MANIFEST_FILE". EXIT$' "$SCRIPT")"

# Order matters: MANIFEST_FILE comes from pistar-os.conf. A trap set before
# that source would expand to a bare directory and delete nothing at all.
TRAP_LINE=$(grep -n '^trap .rm -f "\$TMP_DIR/\$MANIFEST_FILE". EXIT$' "$SCRIPT" | cut -d: -f1)
CONF_LINE=$(grep -n '^\. "\$OS_CONF"$' "$SCRIPT" | cut -d: -f1)
check "the trap is set after pistar-os.conf is sourced" "yes" \
	"$([ -n "$TRAP_LINE" ] && [ -n "$CONF_LINE" ] && \
	   [ "$TRAP_LINE" -gt "$CONF_LINE" ] && echo yes)"

# The install path must no longer claim the manifest, or removing the trap
# would silently restore the leak on the one path that still worked.
check "install cleanup leaves the manifest to the trap" "0" \
	"$(grep -c 'rm -f "\$TMP_DIR/\$ROOTFS_FILE" "\$TMP_DIR/\$SHA_FILE" "\$TMP_DIR/\$MANIFEST_FILE"' "$SCRIPT")"

# And the mechanism itself: an EXIT trap of this shape must actually fire in
# the shell the board runs, including when the script dies partway.
TRAPDIR="${TMPDIR:-/tmp}/pistar-trap-test.$$"
mkdir -p "$TRAPDIR"
TMP_DIR="$TRAPDIR" MANIFEST_FILE=manifest.txt sh -c '
	trap '"'"'rm -f "$TMP_DIR/$MANIFEST_FILE"'"'"' EXIT
	: > "$TMP_DIR/$MANIFEST_FILE"
	exit 2
' 2>/dev/null
check "the trap fires even on a failing exit" "gone" \
	"$([ -e "$TRAPDIR/manifest.txt" ] && echo present || echo gone)"
rm -rf "$TRAPDIR"

echo ""
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
