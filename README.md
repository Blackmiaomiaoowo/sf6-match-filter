# SF6 Match Filter & Opponent Card (Native REFramework Plugin)

*by 黑猫*

A zero-dependency **Rust native REFramework plugin** (`.dll`) for *Street Fighter 6* (PC) that displays a zero-flicker, customizable Win32 + GDI+ opponent preview card during matchmaking confirmation and automatically declines blacklisted characters, Modern controls, Wi-Fi, relayed routes, or specific players using native confirmation flows.

> **Why Native DLL instead of Lua?**  
> REFramework for *Street Fighter 6* automatically unloads all `autorun/*.lua` scripts when an online match is detected (`Online match detected. Existing scripts have been unloaded.`). Native C-ABI plugins placed in `reframework/plugins/` stay active throughout online matchmaking and confirmation.

![SF6 Opponent Card Preview](assets/preview.png)

## Features

- **Pre-Accept Opponent Card Overlay (Zero-Flicker)**
  - Completely hidden during training, menus, and battles; automatically pops up only when a match is found and hides the instant you accept or cancel.
  - Native Win32 + GDI+ double-buffered rendering with `WS_EX_NOACTIVATE` (never steals controller/keyboard focus).
  - Displays **Fighter (with official portrait)**, **Controls (Classic / Modern / Dynamic)**, **Network (Wired / Wi-Fi, Direct / Relay, Platform)**, **Rank Points (LP / MR & Win Streak)**, and **Player Name / User Code**.
  - Draggable header bar and custom wallpaper background (`bg.png`).
- **Auto-Decline Filters (Zero Rage-Quit Penalty)**
  - Uses native `UIWidget_MatchingSelect` (`IsApply = false`, `IsDecide = true`) with `MatchingManager:MatchEstablishCancel()` fallback before entering the match.
  - Supports custom **Character Ban List** (Jamie `ID 21` banned by default), **Auto-Decline Modern Controls** (enabled by default), **Auto-Decline Wi-Fi**, **Auto-Decline Relay**, and **Custom Player Ban List**.
- **One-Click Custom Ban**
  - Click **一键 Ban 该角色** (One-Click Ban Fighter), **一键拉黑该玩家** (One-Click Ban Player), or **自动拒现代：开/关** directly on the popup card. Changes take effect immediately and persist to `plugin_config.ini`.

## Installation

1. Install [REFramework](https://github.com/praydog/REFramework) for *Street Fighter 6* (`dinput8.dll` placed next to `StreetFighter6.exe`).
2. Copy `sf6_match_filter.dll` into:
   ```text
   <Street Fighter 6>/reframework/plugins/sf6_match_filter.dll
   ```
3. *(Optional)* Customize card visuals in `<Street Fighter 6>/reframework/data/dodge_jamie/`:
   - `bg.png`: Custom background image (`780x362` recommended).
   - `portraits_v2/<fighter_id>.png`: Fighter portrait PNGs mapped by SF6 internal `esf` ID (`1=Ryu`, `2=Luke`, `5=Manon`, `9=Cammy`, `10=Ken`, `21=Jamie`, etc.).
4. Enable **Match Confirmation** in Street Fighter 6's matchmaking settings and launch the game (Borderless Windowed mode recommended for topmost overlay).

## Build from Source (Zero External Crates)

Requires only `rustc` (`x86_64-pc-windows-msvc`):

```powershell
rustc --crate-type=cdylib -O native_plugin/src/lib.rs -o sf6_match_filter.dll
```

## Configuration

Automatically generated at `<Street Fighter 6>/reframework/data/dodge_jamie/plugin_config.ini`:

```ini
enabled=true
decline_modern=true
decline_wifi=false
decline_relay=false
blocked_fighters=21
blocked_players=
```

## License

MIT License. See [LICENSE](LICENSE) for details.
