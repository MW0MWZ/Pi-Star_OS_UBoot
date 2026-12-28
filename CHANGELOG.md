# Changelog

Notable changes to Pi-Star OS for U-Boot boards, newest first, grouped by the
day the work landed rather than by build number. Several builds usually share a
day; this lists what changed, not what was published.

Supported boards: NanoPi Neo, Orange Pi Zero, Odroid XU4 (and the XU3, HC1 and
HC2, which share its device tree family).

## 2026-12-30

- **Boards now know roughly what time it is as soon as they boot.** None of
  these boards has a battery-backed clock, so the time has to come from
  somewhere. A freshly flashed card, or a system that had just been upgraded,
  used to start up several months in the past and stay there until the network
  came up. A new card now starts from the date the image was built, and an
  upgraded system from the moment of the upgrade, so logs read sensibly and
  secure connections work before the clock has been set from the internet.
- **Kernel settings that a release needs now reach boards already in use.**
  Until now a newly added kernel setting only took effect on freshly flashed
  cards, so a board that had been upgraded instead of reflashed could end up
  running without it. The most visible case was GPIO access, which the hat and
  OLED support depends on.
- **`gpio i2cdetect` scans the bus you ask it for, on every board.** It had been
  ignoring the bus number entirely and scanning one that does not exist on
  current kernels, so an attached display or hat was never found. Asking for a
  bus that is not there now says so, and asking for nothing in particular picks
  the right one. All three boards behave the same way.
- **Each board's GPIO library reports its own version.** All three used to claim
  the Raspberry Pi library's version number, because of the way they were
  packaged, so there was no way to tell from a running board which code it
  actually had. Each now publishes its real version, and `gpio -v` says so.
- **Faults fixed in the GPIO libraries themselves**, found by building them with
  every compiler warning turned on. The most significant was a check in the
  NanoPi's software PWM that could never fire, so an out-of-range value was
  accepted and left that pin unable to be stopped afterwards.
- **Upgrades are more reliable.** Release files are fetched from the release
  they belong to rather than through the "latest" shortcut, which could fail
  part way through if a new build was published while an upgrade was running.
- **Update checks no longer leave a file behind** in the persistent data
  partition.

## 2026-12-29

- **Hats and OLED displays work.** Userspace can reach the GPIO pins, and the
  status LED beats steadily as a sign of life.
- **The Odroid XU4 boots its own device tree** rather than the XU3's.
- **Move a working system from SD card to eMMC** on the Odroid, with
  `pistar-sd2mmc`. It copies everything across, makes the eMMC bootable and
  retires the card's filesystem labels so only one disk answers to them. It can
  also do the reverse: stand the eMMC down so a freshly flashed card takes over
  again, optionally so the board can no longer boot from eMMC at all.
- **Settings survive upgrades.** The persistent data area is created properly
  on first boot, so configuration is kept rather than recreated.
- **Wired Ethernet works**, and the images carry WiFi firmware for adapters
  that can actually be plugged into these boards instead of the full set.
- **Published downloads** for all three boards, with current build and download
  information.

## 2026-12-28

- **First working images for the NanoPi Neo, Orange Pi Zero and Odroid XU4.**
- **Router-style A/B updates.** Two root partitions, so an update is written to
  the one that is not running and the board falls back automatically if the new
  one does not come up.
- **SD cards are found by label**, because not every one of these boards calls
  the card the same thing.
- **The header UARTs and I2C buses are enabled**, which is what an MMDVM modem
  and an OLED display need.
- **Boards reboot instead of halting** when asked to restart.
- **One download per build for every board**, published together.

---

<div align="center">

*Maintained by Andy Taylor (MW0MWZ)* · Copyright 2026 Andy Taylor (MW0MWZ)

</div>
