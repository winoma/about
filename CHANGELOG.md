# Changelog

All notable changes to **WinOma Scan** are documented in this file.

## WinOma Scan

### [1.3.3-beta] - 2026-12-03

#### Added
- **25th check (`Dpc`):** measures busiest-core DPC driver latency (`<= 3%` OK, `<= 8%` WARN, `> 8%` FAIL) alongside idle CPU load.
- **Top background CPU processes:** surfaces the top 3 CPU consumers in customer view when background CPU load is elevated.
- **Boot grace period (10 min):** skips CPU and DPC scoring right after startup so background boot tasks do not trigger false warnings.
- **Soldered LPDDR & channel detection:** inspects `DeviceLocator`/`BankLabel` for memory channels and skips soldered LPDDR modules.
- **Dynamic `Health` escalation & `[you can fix]` tags:** promotes critical `GameDvr` (always-on recording) or desktop Power Saver mode to `Health`, and marks self-fixable items (`RamUse`, `Disk`).

#### Fixed
- Padded scan code trailing bits with `1` instead of `0` so checks added in future versions decode as `N/A` (`11`) rather than `OK` (`00`).
- Adjusted laptop `RefreshRate` (when on battery) and `Uptime` thresholds to prevent misleading failures.

### [1.3.2-beta] - 2026-12-03

#### Changed
- Replaced single-sample CPU check with 4 x 2.5-second median sampling (`CodeFormat = 3`) to filter out brief background spikes.
- Refined discrete GPU detection for mobile Radeon RX and Intel Arc cards.

### [1.3.1-beta] - 2026-12-02

#### Added
- Split single score into **PC Health** (real bottlenecks) and **Tuning** (stock Windows defaults).
- Added per-monitor refresh rate detection via Win32 `EnumDisplayDevices` / `EnumDisplaySettings` P/Invoke.

### [1.3.0] - 2026-11-28

#### Added
- Upgraded scan code checksum to GF(32) Damm algorithm (`CodeFormat = 2`).
- Added evidence-weighted `After Tune-Up` score estimates.

### [1.2.0-beta] - 2026-11-20

#### Added
- Initial public release of WinOma Scan with Base32 `WS-...` offline scan codes.

---

## WinOma Tweaker ++ *(not published)*

- Modular Windows optimization utilities used during remote tune-ups.
