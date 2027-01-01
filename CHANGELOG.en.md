<!-- SPDX-License-Identifier: BSD-2-Clause-Patent -->
# Changelog

[中文](CHANGELOG.md)

## 1.3.0

2027-01-02

- Update in the release notes window now downloads the platform's new version on the desktop, shows the progress, and restarts to install it; before, it only restarted into the boot menu. `update` in device profiles is therefore an object now: the command that downloads, its directory and what to say.
- When the installed version of the platform did not start and the previous one runs, the panel and the release notes window say so; `fallback` in device profiles names where to read it.
- The release notes window shows tables, pictures and links as GitHub does, and of notes in Chinese and English only the part in the system's language. Its head names the author, the project's address and the other pages the profile lists under `links`, a line each. It is larger and no longer hides when the app goes to the background.
- The panel has a Temperature card: CPU, GPU, body and battery side by side. The Customize page can turn it off. They used to be in several places, some only in the expanded panel.
- The panel has the CPU and GPU temperatures and the fans' speeds of an Apple silicon Mac, and on any Mac the temperature, the health and the space of every NVMe drive; with several displays, each has its own row. Thanks to [@osyduck](https://github.com/osyduck) ([#10](https://github.com/yzddmr6/ErhaiStatus/pull/10)).
- With `report` in the device profile, the More menu has Collect Problem Report. It puts the versions, the device's readings, what its drivers logged in the last hour and the last day's crashes of the graphics driver and the like into a text file on the desktop, strikes out the user's and the computer's name, the serial number and hardware addresses, and opens the file for you to read. The app does not send it.
- An `iokit-level` control with a single level in the device profile is a plain switch. The example profile of the OnePlus Pad 2 Pro uses it for Bypass Power: while plugged in, the charger powers the tablet directly and the battery stays at its level, until it is unplugged. Thanks to [@janezhcn](https://github.com/janezhcn) for the idea ([#11](https://github.com/yzddmr6/ErhaiStatus/pull/11)).
- The example profile of the OnePlus Pad 2 Pro can restart into the boot menu.
- The panel stays open until a click elsewhere or on its icon. It used to close at once when another application took the front, as Steam does.

## 1.2.1

2026-12-27

- Storage is shown in powers of 1000, as System Settings does. It was in powers of 1024, so 474.5 GB read 442 GB. Memory stays in powers of 1024, as in Activity Monitor.

## 1.2.0

2026-12-26

- Boot targets in device profiles have a new key, `update`, for a platform that is updated by restarting to that target: while there is a new version, the release notes window offers Restart and Update, which first says what to do after the restart.
- On a display scaled so large that the panel does not fit, its title row is no longer pushed off the screen: the row stays and what is below it scrolls. Thanks to [@cyq1017](https://github.com/cyq1017) ([#5](https://github.com/yzddmr6/ErhaiStatus/pull/5)).

## 1.1.0

2026-12-24

- A new kind of switch in device profiles, `iokit-level`, controls a driver's quantity that has levels, such as a flashlight. A click turns it on and off, and the panel offers the brightness while it is on; when the device lowers the strength itself, for heat for example, the panel shows the actual value.
- The interface is now also in Traditional Chinese. Thanks to [@SovietBall](https://github.com/SovietBall) ([#1](https://github.com/yzddmr6/ErhaiStatus/pull/1)).

## 1.0.1

2026-12-21

- In Dark Mode, the panel's cards could draw in light colors. Fixed.
- The credits in About overflowed their box and were cut off. Fixed.
- Snapshot mode (`-SnapshotPath`) renders at 2× with the panel's own background, corners and shadow; `-SnapshotAppearance light|dark` is new.

## 1.0.0

2026-12-21

The first release on its own. ErhaiStatus shipped with [onepluspad-2pro-macos](https://github.com/yzddmr6/onepluspad-2pro-macos) until now; from this version it is released separately and runs on any Mac.

- **Menu bar**: CPU usage, memory usage, live network throughput and charging power. Throughput shows on one line or as upload and download in two rows; on battery, the power item can show the system's draw instead.
- **Panel**: CPU (usage graph, cluster frequencies, load), memory (pressure, app, wired and compressed memory, swap), network (link type, rates and graph, session totals, interface address, packet counts), power (charge, time remaining, charger and fast charging, input voltage and current, battery and system power, battery health, cycle count, temperature, thermal state), and hardware and system (GPU, display, storage, uptime, system version). All parameters expand or collapse with one click.
- **Quick controls**: Keep Awake, and reversed scrolling for mice and for trackpads separately. Each can sit in the panel or as its own menu bar item.
- **Device profiles**: a JSON5 file adds a device's own readings (cluster frequencies, temperatures, GPU clock, display refresh rate and brightness, and more), its own switches, and buttons that restart into other operating systems. See [Device profiles](docs/PROFILE.en.md).
- **Customizing**: which items the menu bar shows, which modules the panel shows, whether it opens expanded, the refresh interval (1, 2, 5 or 10 seconds) and opening at login are all set in the panel; Reset Defaults clears only what you changed.
- **Update check**: at most once a day against GitHub Releases; a new version shows in the More menu with its release notes. Requests carry no cookies and nothing is cached on disk.
- **Languages**: English and Simplified Chinese.
