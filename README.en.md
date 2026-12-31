# BF6 Server Picker

**[↓ Download ZIP](https://github.com/nukyro/bf6-server-picker/releases/latest/download/BF6-Server-Picker-Windows.zip)** · [v1.0.0](https://github.com/nukyro/bf6-server-picker/releases/tag/v1.0.0) · [Русский](README.md)

Compare latency to AWS endpoints, narrow down matchmaking locations in Battlefield 6, or browse Portal servers by name, map, game mode and available slots. This portable Windows app covers **24 locations in 7 regions**. The interface is in Russian, so each step below includes the exact button label.

> [!IMPORTANT]
> **Closing the app leaves the filter active.** To restore normal matchmaking, open the app, select **Отключить фильтр** (Disable filter) and approve the Windows prompt. Do this before deleting the app.

## Quick start

1. Extract the ZIP and run `BF6 Server Picker.exe`.
2. Open **Локации** (Locations), select a region, and pick one city with **Только** (Only) or select several checkboxes. You can combine regions.
3. Choose **Применить в BF6** (Apply to BF6). Approve the administrator prompt and locate `bf6.exe` if asked.
4. Check the status at the top right. Restart the game if it was already running.

Leave **Строгий фильтр** (Strict filter) off for your first match. **Очистить** (Clear) only clears the selection.

## Filtering modes

| Mode | Effect on outbound game traffic |
| --- | --- |
| Locations | Blocks known EC2 networks for the other locations in the list. Unlisted networks remain reachable. |
| Strict filter | Restricts external UDP traffic to the EC2 networks of the selected locations. |
| **По IP** (By IP) | Replaces the location filter with 1–16 IPv4 or IPv6 addresses. Omit port numbers and separate addresses with commas or newlines. |

The app uses Windows Firewall rules for outbound UDP traffic from `bf6.exe`. It leaves TCP traffic, other programs, routing and system proxy settings alone. Applying and removing rules requires administrator approval.

EA assigns matches. A location in the EC2 data does not guarantee an active BF6 server. If matchmaking times out or voice chat stops working, disable the filter, restart BF6 and try the regular mode with several cities selected.

## Joining a specific server

Open **Серверы** (Servers) and search by name, map or mode. Select **Есть места** to show servers with available slots. Pick a row and click **Копировать и перейти в BF6** to copy its name and switch to BF6. Paste the name into the in-game browser and join manually.

- **Все локации** includes servers without a known city.
- **Избранное** saves favorites for later. Favorites do not affect matchmaking.
- **Пинг AWS** measures HTTPS latency to regional AWS endpoints. Some cities share an endpoint, including Warsaw and Frankfurt, despite having different network ranges.
- **Пинг BF6** shows values read from the visible in-game server list. Keep the Servers tab open and focus the game. Try borderless mode if no values appear.

## Data and privacy

The [GameTools API](https://api.gametools.network/) supplies the Portal catalog. If the feed is down, the app falls back to cached entries. This feed does not expose server IP addresses.

While the Servers tab is open and BF6 is in the foreground, the app uses Windows OCR to read the game window locally. It neither stores nor uploads the captured frames. Settings, favorites and cached entries live in `%LOCALAPPDATA%\BF6ServerPicker`.

The bundled [AWS network data](https://ip-ranges.amazonaws.com/ip-ranges.json) is dated **21 December 2026**. Network allocations can change. You can disable the filter offline, even after uninstalling the game.

## Build and test

Close any running copy. From the repository root in **Windows PowerShell 5.1**, use the bundled scripts and the .NET Framework compiler included with Windows.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Исходники\Build.ps1
& '.\BF6 Server Picker.exe' --version | Out-String
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Исходники\Test-Filter.ps1
& '.\BF6 Server Picker.exe' --self-test | Out-String
```

The filter tests use in-memory rules. The UI self-test queries the live catalog and requires internet access. Neither test changes Windows Firewall rules.

To verify the downloaded ZIP, compare the following output with `SHA256SUMS.txt` from [the same release](https://github.com/nukyro/bf6-server-picker/releases/latest).

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '.\BF6-Server-Picker-Windows.zip'
```

[Report a bug](https://github.com/nukyro/bf6-server-picker/issues/new/choose) &nbsp; · &nbsp; [Battlefield 6 server browser guide](https://www.ea.com/games/battlefield/battlefield-6/news/server-browser-explained-guide)

<sub>Independent community utility. Unaffiliated with EA, DICE or Amazon.</sub>
