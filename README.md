# BF6 Server Picker

Pick matchmaking locations in Battlefield 6, compare latency to AWS, and find Portal servers with open slots. This portable Windows app covers **24 locations across 7 regions**.

**[↓ Download for Windows](https://github.com/nukyro/bf6-server-picker/releases/latest/download/BF6-Server-Picker-Windows.zip)** &nbsp; · &nbsp; [v1.0.0](https://github.com/nukyro/bf6-server-picker/releases/tag/v1.0.0) &nbsp; · &nbsp; [Troubleshooting](#troubleshooting) &nbsp; · &nbsp; [Build from source](#build-from-source)

> [!IMPORTANT]
> **Closing the app leaves the filter active.** To restore normal matchmaking, choose **Disable filter** and approve the Windows prompt. Do this before deleting the app. You can remove the rules offline, even after uninstalling BF6.

## Quick start

1. Extract the ZIP and run `BF6 Server Picker.exe`. No installation is required.
2. In **Locations**, pick a region. Click **Only** beside one city or check several cities across regions.
3. Leave **Strict filter** off for your first match. Click **Apply to BF6**, approve the administrator prompt and locate `bf6.exe` if asked.
4. Check the status in the upper right. Restart BF6 if it was running.

**Clear** changes your selection without touching the active filter. To switch locations, make a new selection and click **Apply to BF6** again.

## Choose a filter

The picker uses Windows Firewall to control outbound UDP traffic from `bf6.exe`. It leaves TCP, other apps, system routing and proxy settings unchanged. Applying or removing rules requires administrator approval.

| Mode | Effect |
| --- | --- |
| Locations | Blocks known EC2 networks for unselected cities in the list. Unlisted networks remain reachable. |
| Strict filter | Allows external UDP traffic only to the EC2 networks of selected cities. |
| IP filter | Replaces the location filter with 1–16 IPv4 or IPv6 addresses. Omit port numbers and separate addresses with commas or line breaks. |

EA assigns each match. A city in the AWS data may have no active BF6 servers.

<details>
<summary><strong>All 24 locations</strong></summary>

| Region | Locations |
| --- | --- |
| Europe | Dublin · Frankfurt · London · Madrid · Paris · Stockholm · Warsaw |
| North America | Ashburn, VA · Atlanta · Chicago · Columbus · Dallas · Oregon · San Jose · Seattle |
| South America | São Paulo |
| Asia | Hong Kong · Mumbai · Seoul · Singapore · Tokyo |
| Middle East | Bahrain |
| Oceania | Sydney |
| Africa | Cape Town |

</details>

## Find a Portal server

Open **Servers** and search by name, map or mode. Use **Open slots** to hide full servers and **All locations** to include servers without a listed city. Save a server with **Add to favorites**.

To join, select **Copy name and switch to BF6**. Paste the name into the in-game server browser and join manually. Saving a favorite leaves your matchmaking filter unchanged.

| Ping reading | What it measures |
| --- | --- |
| **Test ping** in Locations | HTTPS latency to an AWS endpoint. Some cities share one endpoint, including Warsaw and Frankfurt. Actual match latency can differ. |
| **BF6 ping** in Servers | Ping shown in the in-game browser. Leave **Servers** open and bring BF6 to the foreground. If readings stay blank, try borderless mode. |

## Troubleshooting

<details>
<summary><strong>Matchmaking times out or voice chat stops working</strong></summary>

Choose **Disable filter** and restart BF6. Check that matchmaking works, then select several nearby cities with **Strict filter** off. Click **Apply to BF6** and restart the game.

</details>

<details>
<summary><strong>Two cities show the same ping</strong></summary>

Warsaw and Frankfurt have separate matchmaking ranges but share an AWS test endpoint. **Test ping** shows the same estimate for both. To compare actual server pings, open **Servers** and bring the in-game browser to the foreground.

</details>

<details>
<summary><strong>The filter is still active after I closed the app</strong></summary>

Open the picker again and choose **Disable filter**. Approve the Windows prompt, then restart the game. If you already deleted the app, [download it again](https://github.com/nukyro/bf6-server-picker/releases/latest) and run it from the extracted folder.

</details>

[Report a bug](https://github.com/nukyro/bf6-server-picker/issues/new/choose) with your app version, Windows version and active filter. Remove IP addresses and personal file paths before posting.

## Data and privacy

- The [GameTools API](https://api.gametools.network/) supplies the Portal catalog. If the service is unavailable, the app can show cached results. The catalog does not expose server IP addresses.
- While **Servers** is open and BF6 has focus, Windows OCR reads the game window locally. The app does not save or upload captured frames.
- The app keeps your selections, favorites and cache in `%LOCALAPPDATA%\BF6ServerPicker`.
- The bundled [AWS address ranges](https://ip-ranges.amazonaws.com/ip-ranges.json) are dated **December 21, 2026**. Allocations can change over time.

## Build from source

Close any running copy. From the repository root, run these commands in **Windows PowerShell 5.1** on 64-bit Windows. The build uses the .NET Framework compiler included with Windows.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Build.ps1
& '.\BF6 Server Picker.exe' --version | Out-String
```

The filter tests use in-memory rules. The interface self-test queries the live Portal catalog and requires internet access. Neither test modifies Windows Firewall.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Test-Filter.ps1
& '.\BF6 Server Picker.exe' --self-test | Out-String
```

<details>
<summary><strong>Verify a download</strong></summary>

Download `SHA256SUMS.txt` from [the same release](https://github.com/nukyro/bf6-server-picker/releases/latest). Compare the ZIP entry with the output of this command in your downloads folder.

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '.\BF6-Server-Picker-Windows.zip'
```

The second entry is for the extracted executable.

</details>

---

<sub>Independent community project. No affiliation with EA, DICE or Amazon.</sub>
