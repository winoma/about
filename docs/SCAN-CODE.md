# WinOma Scan Code Specification (`WS-...`)

The scan code packs the full diagnostic result into a short offline string so a technician can inspect a PC's configuration without remote access or network telemetry.

- **Format example:** `WS-ABCD-EFGH-JKMN-PQ` (14 Base32 characters grouped by 4)
- **Alphabet (`$B32`):** `0123456789ABCDEFGHJKMNPQRSTVWXYZ` (`I`, `L`, `O`, `U` excluded to avoid confusion; decoder normalizes `O -> 0` and `I/L -> 1`)
- **Current format version:** `3` (`v1.3.1+`)

---

## Bit Layout (62 Data Bits + 3 Padding Bits + 5-Bit Check)

| Bit Offset | Width | Field | Encoding |
| :--- | :--- | :--- | :--- |
| `0..2` | 3 bits | `CodeFormat` | `001` = v1 (v1.2.x), `010` = v2 (v1.3.0), `011` = v3 (v1.3.1+) |
| `3` | 1 bit | `IsLaptop` | `0` = Desktop, `1` = Laptop |
| `4` | 1 bit | `IsVM` | `0` = Physical PC, `1` = Virtual machine |
| `5..11` | 7 bits | `HealthScore` | Unsigned integer `0..100` (clamped `0..127`) |
| `12..61` | 50 bits | `CatalogStates` | 25 checks x 2 bits (`00`=OK, `01`=WARN, `10`=FAIL, `11`=SKIP) |
| `62..64` | 3 bits | `Padding` | Padded with `1` so future checks decode as `N/A` (`11`), never `OK` (`00`) |

The 65 bits divide into **13 five-bit symbols**, followed by **1 check symbol** (14 symbols total).

---

## Check Character Algorithm

- **Format 2 & 3 (`v1.3.0+`):** Damm algorithm over GF(32) using quasigroup `r * d = 2r XOR d` with primitive polynomial `x^5 + x^2 + 1` (`0x25`). Detects 100% of single-character typos and adjacent character swaps.
- **Format 1 (`v1.2.x`, legacy):** Weighted sum `sum(v_i * (i + 1)) mod 32`. Still supported by `-Decode`.

---

## Check Catalog Index (Bits `12..61`)

> **Rule:** Never reorder or remove entries in `$Catalog`; append new checks only at the end and increment `$CodeFormat` if an existing entry's meaning changes.

| Index | Bits | Check ID | Area | Kind | Weight | Notes |
| :---: | :---: | :--- | :--- | :--- | :---: | :--- |
| 0 | `12..13` | `PowerPlan` | Power | Tuning* | 10 | Active power scheme GUID (`Health` if Power Saver on desktop) |
| 1 | `14..15` | `PowerThrottle` | Power | Tuning | 4 | Skipped on laptops |
| 2 | `16..17` | `UsbSuspend` | Power | Tuning | 3 | AC USB selective suspend |
| 3 | `18..19` | `FastStartup` | Power | Tuning | 3 | `HiberbootEnabled` |
| 4 | `20..21` | `GameMode` | Gaming | Tuning | 6 | `AutoGameModeEnabled` |
| 5 | `22..23` | `GameDvr` | Gaming | Tuning* | 10 | Background capture (`Health` if always-on recording is `FAIL`) |
| 6 | `24..25` | `Hags` | Gaming | Tuning | 4 | `HwSchMode` |
| 7 | `26..27` | `RefreshRate` | Gaming | Health | 8 | Per-monitor current vs. max Hz at active resolution |
| 8 | `28..29` | `MouseAccel` | Gaming | Tuning | 4 | `MouseSpeed` |
| 9 | `30..31` | `VisualFx` | Gaming | Tuning | 3 | Animations & transparency |
| 10 | `32..33` | `Processes` | Background | Health | 8 | **v3:** 10s (4x2.5s median) idle CPU % (`v2`: process count) |
| 11 | `34..35` | `Startup` | Background | Health | 8 | Active startup items |
| 12 | `36..37` | `RamUse` | Background | Health | 8 | Current physical RAM usage % |
| 13 | `38..39` | `Bloat` | Background | Tuning | 6 | Preinstalled UWP/Appx packages |
| 14 | `40..41` | `BgApps` | Background | Tuning | 3 | Skipped on Win11 unless policy set |
| 15 | `42..43` | `Telemetry` | Background | Tuning | 3 | `DiagTrack` service state |
| 16 | `44..45` | `Disk` | Background | Health | 6 | System drive free space % |
| 17 | `46..47` | `RamChannels` | Hardware | Health | 6 | Channel layout via `DeviceLocator`/`BankLabel` (skips soldered LPDDR) |
| 18 | `48..49` | `RamSpeed` | Hardware | Health | 6 | DDR4/DDR5 base vs. XMP/EXPO speed (skipped on laptops) |
| 19 | `50..51` | `GpuDriver` | Hardware | Health | 8 | Discrete GPU prioritized |
| 20 | `52..53` | `GpuMsi` | Hardware | Tuning | 3 | Explicit `MSISupported = 0` on discrete GPU |
| 21 | `54..55` | `Uptime` | Hardware | Health | 4 | Days since `LastBootUpTime` |
| 22 | `56..57` | `PendingRestart` | Hardware | Health | 3 | CBS / Windows Update reboot flags |
| 23 | `58..59` | `Timer` | Hardware | Health | 6 | `useplatformclock` (requires Administrator) |
| 24 | `60..61` | `Dpc` | Hardware | Health | 4 | Busiest core DPC time % (`<=3%` OK, `<=8%` WARN, `>8%` FAIL) |

---

## Technician CLI Usage

Set `$AllowTechnician = $true` in a local technician copy of `scan/WinOma_Scan.ps1`, then run:

```powershell
# Decode a customer scan code
.\scan\WinOma_Scan.ps1 -Decode "WS-ABCD-EFGH-JKMN-PQ"

# Run full local diagnostic with raw values and fix recommendations
.\scan\WinOma_Scan.ps1 -Technician

# Save JSON report to C:\ProgramData\WinOma\Logs\scan-YYYYMMDD-HHMMSS.json
.\scan\WinOma_Scan.ps1 -Technician -Json
```
