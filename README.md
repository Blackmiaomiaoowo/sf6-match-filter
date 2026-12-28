# SF6 Match Filter & Custom Ban (REFramework Lua)

A lightweight, open-source **REFramework** Lua plugin for *Street Fighter 6* (PC) that previews opponent matchmaking details before you accept a match and automatically declines customizable character, control-type, connection-route, or player blacklists using native game confirmation flows.

## Features

- **Pre-Accept Match Preview Overlay**: Reads opponent Fighter, Player Name, User Code, Control Type (Classic / Modern / Dynamic), and Direct/Relay status directly from `app.network.FGBattleSession:GetEnemyMemberInfo()` during matchmaking confirmation (`FG_Confirm`).
- **Auto-Decline Filters**:
  - **Custom Character Ban List**: Check any character in the roster (Jamie ID `3` is enabled by default).
  - **Auto-Decline Modern Controls**: Enabled by default; toggleable in menu.
  - **Auto-Decline Relayed Connections**: Optional toggle.
  - **Custom Player Ban List**: Block specific opponents by Player Name or User Code.
- **One-Click Custom Ban**:
  - Click **One-Click Ban [Fighter]** or **One-Click Ban Player** directly on the floating preview overlay (or from the REFramework menu for the last seen opponent).
  - Immediately saves to `config.json` and declines the active confirmation popup if currently matching.
- **Zero Rage-Quit Penalty**: Uses the game's native `UIWidget_MatchingSelect` (`IsApply = false`, `IsDecide = true`) with `MatchingManager:MatchEstablishCancel()` fallback before entering the match.

## Installation

1. Install [REFramework](https://github.com/praydog/REFramework) for *Street Fighter 6* (`dinput8.dll` placed next to `StreetFighter6.exe`).
2. Copy `reframework/autorun/sf6_dodge_jamie.lua` into your game folder:
   ```text
   <Street Fighter 6>/reframework/autorun/sf6_dodge_jamie.lua
   ```
3. Launch the game and enable **Match Confirmation** in Street Fighter 6's matchmaking settings.
4. Press `Insert` to open the REFramework menu -> **Script Generated UI** -> **SF6 Match Filter & Custom Ban (v1.1)**.

## Configuration

Settings and ban lists are automatically saved to:
```text
<Street Fighter 6>/reframework/data/dodge_jamie/config.json
```
Match decline logs are written to:
```text
<Street Fighter 6>/reframework/data/dodge_jamie/match_history.log
```

## License

MIT License. Provided as-is for educational and local REFramework scripting reference.
