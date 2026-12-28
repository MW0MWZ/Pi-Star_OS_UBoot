#!/bin/sh
# Copyright 2026 Andy Taylor (MW0MWZ)
# SPDX-License-Identifier: GPL-2.0-only
#
# Detect changes to the files vendored from the Raspberry Pi repository since
# they were copied here, so that fixes to the shared A/B upgrade logic and to
# the release pruning are not silently missed.
#
# This does NOT compare our copies against upstream's. They diverge on purpose:
# they carry the U-Boot platform implementation. What matters is whether
# UPSTREAM has changed since we last looked, because that is a fix we may need
# to port. So we compare upstream-now against the hashes recorded in
# vendor/vendored.sha256 at vendoring time.
#
# Usage:
#   check-upstream-drift.sh [--update] [path-to-Pi-Star_OS-checkout]
#
#   --update   re-record the manifest and upstream commit after the changes
#              have been reviewed and ported (or judged not to apply)
#
# Exits 0 when upstream is unchanged, 1 when it has moved, 2 on a usage or
# environment error.

set -eu

UPSTREAM_REPO="https://github.com/MW0MWZ/Pi-Star_OS.git"
VENDOR_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MANIFEST="$VENDOR_DIR/vendored.sha256"

# Everything vendored from upstream. A path may be a directory or a single file.
WATCH_PATHS="overlay .github/scripts/prune-releases.sh"
COMMIT_FILE="$VENDOR_DIR/upstream-commit"

UPDATE=0
CHECKOUT=""
for arg in "$@"; do
	case "$arg" in
		--update) UPDATE=1 ;;
		-*) echo "unknown option: $arg" >&2; exit 2 ;;
		*) CHECKOUT="$arg" ;;
	esac
done

[ -f "$MANIFEST" ] || { echo "missing $MANIFEST" >&2; exit 2; }

TMP=""
# Must return 0: an EXIT trap whose last command fails overrides the script's
# own exit status, which made a clean run report failure.
cleanup() { [ -n "$TMP" ] && rm -rf "$TMP"; return 0; }
trap cleanup EXIT INT TERM

if [ -z "$CHECKOUT" ]; then
	TMP=$(mktemp -d)
	git clone --quiet --depth 1 "$UPSTREAM_REPO" "$TMP/upstream" \
		|| { echo "could not clone $UPSTREAM_REPO" >&2; exit 2; }
	CHECKOUT="$TMP/upstream"
fi

for w in $WATCH_PATHS; do
	[ -e "$CHECKOUT/$w" ] || { echo "no $w in $CHECKOUT" >&2; exit 2; }
done

NOW=$(mktemp)
# shellcheck disable=SC2064
trap "rm -f '$NOW'; cleanup; :" EXIT INT TERM
( cd "$CHECKOUT" && for w in $WATCH_PATHS; do find "$w" -type f; done \
	| sort | xargs sha256sum ) > "$NOW"

if diff -u "$MANIFEST" "$NOW" > /dev/null 2>&1; then
	echo "vendored files: upstream unchanged since $(cat "$COMMIT_FILE" 2>/dev/null)"
	exit 0
fi

echo "vendored files: UPSTREAM HAS CHANGED since it was vendored here."
echo "Recorded at: $(cat "$COMMIT_FILE" 2>/dev/null || echo unknown)"
echo "Upstream now: $(git -C "$CHECKOUT" rev-parse HEAD 2>/dev/null || echo unknown)"
echo
echo "Files differing (recorded vs upstream now):"
diff -u "$MANIFEST" "$NOW" | sed -n 's/^[-+][0-9a-f]\{64\}  /  /p' | sort -u
echo
echo "Review each change and decide whether it applies to the U-Boot boards."
echo "A fix to the shared A/B logic almost certainly does. When done, re-record:"
echo "  $0 --update ${CHECKOUT}"

if [ "$UPDATE" -eq 1 ]; then
	cp "$NOW" "$MANIFEST"
	git -C "$CHECKOUT" rev-parse HEAD > "$COMMIT_FILE" 2>/dev/null || true
	echo
	echo "Manifest re-recorded at $(cat "$COMMIT_FILE" 2>/dev/null)."
	exit 0
fi

exit 1
