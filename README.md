# SF6 对局战前情报卡 & 自动拒绝插件（REFramework 原生插件）

*by 黑猫*

一个零第三方依赖的 **Rust 原生 REFramework 插件（`.dll`）**，专为 PC 版《街头霸王 6》打造。排到对手的瞬间自动弹出零闪烁、可自定义壁纸与角色立绘的战前情报卡，并支持通过游戏原生拒单流程自动拒绝黑名单角色、现代模式、Wi-Fi、中继连接或指定玩家。

> **为什么要做成原生 DLL 而不是 Lua 脚本？**  
> 街霸 6 的 REFramework 内置了联机限制，只要检测到联机匹配就会自动卸载所有 `autorun/*.lua` 脚本（`Online match detected. Existing scripts have been unloaded.`）。做成原生 C-ABI 插件放进 `reframework/plugins/` 后，整个排位匹配与确认阶段均可稳定常驻运行。

![SF6 对局战前情报卡预览](assets/preview.png)

## 核心功能

- **战前对手情报卡（零闪烁双缓冲）**
  - 平时在训练模式、大厅或对局中**完全隐藏**，仅在排到人（匹配确认阶段）自动弹出，点击参战或取消后立即隐藏。
  - 原生 Win32 + GDI+ 离屏双缓冲绘制，使用 `WS_EX_NOACTIVATE` 属性，**绝不抢夺手柄或键盘焦点**。
  - 一眼看全：**对手角色（附官方立绘）**、**操作模式（经典 / 现代 / 动态）**、**网络状态（有线 / Wi-Fi、直连 / 中继、平台）**、**段位分（LP / MR 与连胜数）**、**玩家昵称与 User Code**。
  - 按住顶部紫色标题栏可自由拖动卡片位置，支持自定义背景壁纸与角落头像。
- **自动拒绝过滤（零拔线惩罚）**
  - 直接调用游戏原生 `UIWidget_MatchingSelect`（`IsApply = false`、`IsDecide = true`）与 `MatchingManager:MatchEstablishCancel()` 兜底拒单，等同于手动点击取消，**不吃黄红牌、不计拔线率**。
  - 支持自定义**角色黑名单**（默认拉黑杰米 `ID 21`）、**自动拒绝现代模式**（默认开启）、**自动拒绝 Wi-Fi**、**自动拒绝中继连接**、以及**指定玩家黑名单**。
- **卡片一键自定义 Ban**
  - 弹窗底部直接提供 **`一键 Ban 该角色`**、**`一键拉黑该玩家`**、**`自动拒现代：开 / 关`** 三个按钮，点完立刻保存生效；若当前正处于确认弹窗，还会顺手把当前对局直接拒掉。

## 安装方法

1. 先为《街头霸王 6》安装 [REFramework](https://github.com/praydog/REFramework)（将 `dinput8.dll` 放到 `StreetFighter6.exe` 同级目录）。
2. 前往右侧 **[Releases](https://github.com/Blackmiaomiaoowo/sf6-match-filter/releases)** 下载最新版的 `sf6_match_filter.dll`，放到：
   ```text
   <Street Fighter 6 游戏目录>/reframework/plugins/sf6_match_filter.dll
   ```
3. *(可选)* 自定义卡片外观：在 `<Street Fighter 6 游戏目录>/reframework/data/dodge_jamie/` 下放入：
   - `bg.png`：自定义卡片背景壁纸（建议尺寸 `780x366`）。
   - `avatar.png`：右下角水印旁的圆形小头像（建议 `64x64` 透明 PNG）。
   - `portraits_v2/<角色ID>.png`：角色立绘透明 PNG，按游戏内部 `esf` 编号命名（如 `1=隆`、`2=卢克`、`5=曼侬`、`9=嘉米`、`10=肯`、`21=杰米` 等）。
4. 在《街头霸王 6》游戏设置中开启 **匹配确认（Match Confirmation）**，并将显示模式设为 **无边框窗口** 后重启游戏即可生效。

## 从源码编译（零外部依赖）

本机只需安装标准 `rustc`（`x86_64-pc-windows-msvc`），无需下载任何外部 crate：

```powershell
rustc --crate-type=cdylib -O native_plugin/src/lib.rs -o sf6_match_filter.dll
```

## 配置文件说明

首次运行后会在 `<Street Fighter 6 游戏目录>/reframework/data/dodge_jamie/plugin_config.ini` 自动生成配置：

```ini
enabled=true
decline_modern=true
decline_wifi=false
decline_relay=false
blocked_fighters=21
blocked_players=
```

## 开源协议（No-Claude License）

本项目采用 **MIT + No-Claude License**（详见 [LICENSE](LICENSE)）：
- 人类开发者与普通用户可自由使用、修改、分发本代码；
- **明确禁止 Anthropic 及其 Claude 系列模型/服务** 对本仓库任何代码与资源进行抓取、训练、微调、蒸馏或商业化引用。
