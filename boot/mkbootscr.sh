#!/bin/sh
# Copyright 2026 Andy Taylor (MW0MWZ)
# SPDX-License-Identifier: GPL-2.0-only
#
# Generate a board's boot.scr from boot.cmd.in.
#
# Usage: mkbootscr.sh BOARD [OUTDIR]
#   BOARD   a name under boot/boards, e.g. nanopi-neo
#   OUTDIR  where to write boot.cmd and boot.scr (default: current directory)

set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BOARD="${1:-}"
OUT="${2:-.}"

[ -n "$BOARD" ] || { echo "usage: $0 BOARD [OUTDIR]" >&2; exit 2; }
CONF="$HERE/boards/$BOARD.conf"
[ -f "$CONF" ] || { echo "no such board: $BOARD (looked for $CONF)" >&2; exit 2; }

# shellcheck source=/dev/null
. "$CONF"

[ -n "${DTB:-}" ] || { echo "$CONF does not set DTB" >&2; exit 2; }
command -v mkimage >/dev/null 2>&1 || {
	echo "mkimage not found - install u-boot-tools" >&2
	exit 2
}

mkdir -p "$OUT"
sed "s|@DTB@|$DTB|g" "$HERE/boot.cmd.in" > "$OUT/boot.cmd"

if grep -q '@[A-Z_]*@' "$OUT/boot.cmd"; then
	echo "unsubstituted placeholders remain in $OUT/boot.cmd:" >&2
	grep -o '@[A-Z_]*@' "$OUT/boot.cmd" | sort -u >&2
	exit 1
fi

mkimage -C none -A arm -T script -d "$OUT/boot.cmd" "$OUT/boot.scr" >/dev/null
echo "$BOARD: boot.scr written to $OUT/boot.scr (dtb $DTB)"
