# monitor-switcher

[English README](./README.md)

一个轻量的 **macOS 命令行工具 + 原生 Swift 菜单栏应用**，用于在 **Apple Silicon Mac** 和外部设备（PS5、Nintendo Switch、Xbox、Windows/Linux PC 等）之间一键切换共享显示器。

它不只是切换显示器的 HDMI/DP 输入源，而是按正确顺序协同完成三件事：

1. **DDC/CI 输入源切换**（基于 [`m1ddc`](https://github.com/waydabber/m1ddc)）
2. **双屏镜像与布局恢复**（基于 [`displayplacer`](https://github.com/jakehilborn/displayplacer)）
3. **音频输出自动切换**（可选，基于 [`switchaudio-osx`](https://github.com/deweller/switchaudio-osx)）

### 解决什么痛点？

在 Mac 双屏环境下，如果只通过显示器按键或 DDC 把主屏切到 PS5 / 另一台主机，macOS 通常仍以为那块屏幕处于扩展状态——窗口和鼠标指针会“困”在已经显示游戏画面的屏幕上，音频也可能还留在显示器接口上。

- **切到外部设备（External 模式）**：先将 macOS 音频切到指定设备（如 Mac 扬声器/耳机），再将共享主屏**镜像到副屏**（让所有窗口自动收敛到副屏），最后通过 DDC/CI 切换输入源。
- **切回 Mac（Mac 模式）**：先发 DDC/CI 切回 Mac 输入口，等待 HDMI/DP 重新握手后再自动重试恢复双屏扩展布局（分辨率、刷新率、HiDPI 缩放、坐标位置），并在音频端点重新出现后切回 Mac 音频输出。

---

## 使用范围与支持情况

安装前请确认你的设备满足以下范围：

| 维度 | 支持情况 | 说明与限制 |
| --- | --- | --- |
| **Mac 机型** | Apple Silicon（`arm64`：M1 / M2 / M3 / M4） | **不支持 Intel Mac**（`m1ddc` 依赖 Apple Silicon 的 `IOAVService`）。 |
| **macOS 版本** | macOS 14.0（Sonoma）及以上 | 菜单栏应用基于原生 AppKit 构建（`LSMinimumSystemVersion = 14.0`）。 |
| **显示器协议** | 支持 **DDC/CI** 且响应 VCP `0x60`（输入源切换）的显示器 | 需在显示器 OSD 菜单中开启 DDC/CI。部分电视、OLED 屏或 DisplayLink 扩展坞会拦截 DDC 信号。 |
| **M1 内置 HDMI** | M2 / M3 / M4 内置 HDMI，或 M1–M4 的 USB-C / DP | **M1 Mac mini 的内置 HDMI 口**存在 `m1ddc` 硬件限制，M1 建议使用 USB-C 转 DP/HDMI。 |
| **屏幕数量** | 双屏（共享主屏 + 常驻副屏）**及**单屏 | 单屏用户将 `SECONDARY_DISPLAY_NAME` 留空即可自动跳过镜像步骤。 |
| **外部设备** | 任意连接到同台显示器其他接口的设备 | PS5、Xbox、Switch、Windows/Linux PC、Apple TV 等。 |
| **USB 键鼠切换** | 不在范围内 | 本工具仅切换视频输入、macOS 屏幕布局与音频输出，不负责 USB KVM 键鼠切换。 |

---

## 前置依赖

通过 Homebrew 安装：

```zsh
brew install m1ddc displayplacer
# 可选：需要自动切换音频输出时安装
brew install switchaudio-osx
```

如需本地编译菜单栏应用，需要安装 Xcode Command Line Tools（`xcode-select --install`）。

---

## 快速开始

### 1. 克隆并安装

```zsh
git clone https://github.com/dreamer2q/monitor-switcher.git
cd monitor-switcher
make install
```

默认安装位置：
- CLI：`/opt/homebrew/bin/monitor-switcher`
- 菜单栏 App：`/Applications/MonitorSwitcher.app`

*(仅需 CLI 可执行 `make install-cli`；如需自定义路径可执行 `make install PREFIX=/usr/local`。)*

### 2. 初始化配置并探测设备

```zsh
monitor-switcher init
monitor-switcher detect
```

`detect` 会列出：
- 当前连接的显示器名称与 UUID（`m1ddc display list`）
- 每台显示器当前的 DDC 输入源代码（VCP `0x60`）
- 当前的 `displayplacer` 布局命令
- 可用的音频输出设备名称（`SwitchAudioSource`）

### 3. 编辑 `~/.config/monitor-switcher/config`

将 `detect` 探测到的结果填入配置文件（完整说明见 [`config.example`](./config.example)）。

**双屏示例（如 Mac + PS5）**：

```ini
PRIMARY_DISPLAY_NAME="PG27UQR"
SECONDARY_DISPLAY_NAME="U27U2G6R4B"

EXTERNAL_INPUT="17"   # HDMI-1 (PS5)
MAC_INPUT="18"        # HDMI-2 (Mac)

EXTERNAL_MIRROR="true"
EXTERNAL_MIRROR_MODE="res:1920x1080 hz:60 color_depth:8 scaling:on origin:(0,0) degree:0"

MAC_PRIMARY_MODE="res:1920x1080 hz:144 color_depth:8 enabled:true scaling:on origin:(0,0) degree:0"
MAC_SECONDARY_MODE="res:1920x1080 hz:60 color_depth:8 enabled:true scaling:on origin:(1920,0) degree:0"

EXTERNAL_AUDIO="Mac mini Speakers"
MAC_AUDIO="PG27UQR"

EXTERNAL_LABEL="PS5 Mode (HDMI-1)"
MAC_LABEL="Mac Dual-4K (144Hz)"
```

**单屏最小示例**：

```ini
PRIMARY_DISPLAY_NAME="PG27UQR"
SECONDARY_DISPLAY_NAME=""

EXTERNAL_INPUT="17"
MAC_INPUT="18"
```

### 4. 检查配置与演练（不实际切屏）

```zsh
monitor-switcher doctor
monitor-switcher --dry-run external
monitor-switcher --dry-run mac
```

确认无误后，打开 `/Applications/MonitorSwitcher.app` 或直接运行 `monitor-switcher toggle`。

---

## CLI 命令说明

```text
monitor-switcher [options] [command]

Commands:
  toggle              在 External 与 Mac 之间切换（默认命令）
  external            切到外部设备输入源（别名：ext、ps5、console）
  mac                 切回 Mac 并恢复布局与音频（别名：host）
  status              查看当前模式和 DDC 输入源代码
  detect              探测显示器、DDC 输入源、当前布局与音频设备
  doctor              自检环境、依赖工具、配置文件与显示器解析
  init                生成默认配置文件 ~/.config/monitor-switcher/config
  version             输出版本号
  help                显示帮助

Options:
  -c, --config PATH   指定配置文件路径（也支持环境变量 MONITOR_SWITCHER_CONFIG）
  -n, --dry-run       仅打印将执行的命令，不实际修改屏幕或音频
      --json          配合 status 输出 JSON 格式
      --force         配合 init 强制覆盖已有配置
```

JSON 输出示例（适合 Raycast、SketchyBar、Stream Deck、Hammerspoon 集成）：

```zsh
$ monitor-switcher status --json
{"mode":"mac","input":"18","display":"PG27UQR","uuid":"..."}
```

---

## 菜单栏应用（`MonitorSwitcher.app`）

- **左键点击**：打开菜单（切换 External / Mac、一键 Toggle、刷新状态、打开配置文件、开机自启、退出）。
- **右键点击** 或 **Option + 左键**：不展开菜单，直接一键切换。
- **自定义名称与图标**：自动读取配置文件中的 `EXTERNAL_LABEL`、`MAC_LABEL`、`EXTERNAL_ICON`、`MAC_ICON`（支持任意 macOS SF Symbols 名称）。
- **开机自启**：自动管理 `~/Library/LaunchAgents/com.monitorswitcher.app.plist`。

---

## 常见 DDC/CI 输入源代码（VCP `0x60`）

遵循 VESA MCCS 标准的显示器通常使用以下编码：

| 输入口 | 十进制编码 |
| --- | --- |
| DisplayPort-1 | `15` |
| DisplayPort-2 | `16` |
| HDMI-1 | `17` |
| HDMI-2 | `18` |
| USB-C | `27` *(因厂商而异)* |

> **提示**：部分显示器（如部分 LG / Samsung 型号）会使用厂商自定义编码。建议切到 Mac 画面后运行 `monitor-switcher detect` 读取实际返回值。

---

## 开发与测试

```zsh
make build   # 编译 MonitorSwitcher.app 到 ./build/
make test    # 运行 Mock CLI 单测 + App 编译与产物校验
make clean   # 清理 ./build/
```

测试脚本全部基于隔离的 Mock 二进制文件运行，不会影响你当前正在使用的显示器和音频输出。

---

## 常见问题排查

- **`m1ddc display list` 为空或读不到输入源**：请先在显示器 OSD 设置中打开 **DDC/CI**，避免使用不支持 DDC 透传的转接头或 DisplayLink 扩展坞（以及注意 M1 Mac mini 内置 HDMI 的已知限制）。
- **切回 Mac 后偶发刷新率或双屏位置不对**：适当调大配置文件中的 `RECONNECT_DELAY`（如 `1.8` 或 `2.5`）或 `LAYOUT_RETRIES`，给 HDMI/DP 重连留足时间。
- **切回 Mac 后音频没切回显示器**：在 Mac 模式下运行 `SwitchAudioSource -a -t output` 核对名称是否完全一致，或适当增大 `AUDIO_WAIT_ATTEMPTS`。
- **菜单栏提示找不到 CLI**：运行 `make install-cli` 安装到 `/opt/homebrew/bin/monitor-switcher`，或在配置文件中显式指定 `CLI_PATH`。

---

## License

[MIT](./LICENSE)
