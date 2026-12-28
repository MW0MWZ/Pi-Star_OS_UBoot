# Vendored overlay

`overlay/` is vendored from [Pi-Star_OS](https://github.com/MW0MWZ/Pi-Star_OS),
which is the Raspberry Pi build and the origin of the shared A/B upgrade logic:
`pistar-upgrade`, `bootslot.sh`, `pistar-rollback`, the boot watchdog and the
pending/boot-tries state machine.

Our copy **diverges on purpose** — it carries the U-Boot platform implementation
(`slot.conf` read by `boot.scr` in place of `os_prefix` in `config.txt`, boot
artefacts staged to the FAT partition, `root=LABEL=` instead of
`root=PARTUUID=`). So there is no question of keeping the two identical.

The risk this guards against is the other direction: a bug fixed in the shared
A/B logic upstream and never carried across here. That logic decides whether a
hotspot comes back after an update, so a missed fix is expensive.

`check-upstream-drift.sh` therefore compares **upstream now** against the
hashes recorded in `overlay.sha256` when the overlay was vendored, and fails if
upstream has moved. It never compares upstream against our copy.

When it fails:

1. Read the upstream change.
2. Decide whether it applies here. A fix to the shared A/B logic almost
   certainly does; a change to Raspberry Pi firmware handling almost certainly
   does not.
3. Port it if it applies.
4. Re-record: `vendor/check-upstream-drift.sh --update [path-to-checkout]`

`upstream-commit` records the commit the manifest was taken from.

The long-term fix is to extract the shared logic into an apk package built from
one source and installed into every image, so it exists once rather than twice.
