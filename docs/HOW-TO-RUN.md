# How to Run WinOma Scan

WinOma Scan is a **read-only** Windows diagnostic script. It checks power settings, display refresh rates, background CPU/DPC load, and hardware configuration without modifying files, registry keys, or services.

## Steps

1. **Download the archive**
   Go to the [Releases](../../releases) page and download the latest `WinOma_Scan_v*.zip` file.

2. **Extract the ZIP file**
   Right-click the downloaded `.zip` file and select **Extract All...**
   > **Important:** Do not run `run.bat` directly from inside the compressed ZIP preview — Windows will not find `WinOma_Scan.ps1` until the archive is extracted.

3. **Run the scan**
   Open the extracted folder and double-click **`run.bat`**.
   - If Windows SmartScreen shows *"Windows protected your PC"*, click **More info** -> **Run anyway**.
   - Leave your mouse and keyboard idle during the 10-second background CPU measurement so the reading stays accurate.

4. **Send your scan code**
   When the scan finishes, a code like `WS-ABCD-EFGH-JKMN-PQ` is shown on screen and copied to your clipboard.
   Send that code to [t.me/omarizzww](https://t.me/omarizzww) to receive your full report.

## Optional: Verify Download Integrity (SHA256)

You can verify that the archive matches the official checksum on the Releases page by running this command in PowerShell:

```powershell
Get-FileHash .\WinOma_Scan_v*.zip -Algorithm SHA256
```
