# LiteTab

一个替代 AltTab 的轻量级方案 —— 原生 macOS 窗口切换器（Swift + AppKit + ScreenCaptureKit），仿 Windows `Alt + Tab` 缩略图网格，主打**空闲零占用**与**瞬间响应**。

## 核心特点

- **空闲零开销**：无后台定时器、无轮询、无后台持续截图；仅常驻一个轻量的 `CGEventTap` 与菜单栏图标。
- **即刻响应**：窗口列表通过 `CGWindowListCopyWindowInfo` 结合事件驱动的 AX 索引毫秒级同步获取；快速按一下 `Option + Tab`（120ms 内松开）直接切到上一个窗口，不闪面板。
- **按需并发截图**：仅在触发切换器时使用 `ScreenCaptureKit` 按缩略图实际显示分辨率并发抓取，缓存最近 40 张，面板先展示缓存图或应用图标再逐个更新。
- **支持台前调度（Stage Manager）**：能列出被挪到屏幕外的分组窗口，自动丢弃倾斜截图，并使用切换应用时缓存的平直缩略图。

## 系统要求

- macOS 14+（Apple Silicon / Intel）
- 构建仅需 Command Line Tools（`xcode-select --install`），无需安装 Xcode

## 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Option + Tab` | 在所有窗口间切换（按最近使用顺序） |
| `Option + Shift + Tab` | 反向切换窗口 |
| ``Option + ` `` | 仅在当前应用的窗口间切换 |
| 方向键 `←` `→` `↑` `↓` | 在缩略图网格中移动选中项 |
| `Return` / `Enter` 或松开 `Option` | 切换到选中窗口 |
| `Esc` | 取消切换 |
| 鼠标悬停 / 点击 | 选中 / 立即切换 |

## 构建与运行

```bash
# 1. 创建本地自签名证书（仅首次运行，避免每次重新编译后 TCC 权限失效）
./scripts/make-cert.sh

# 2. 编译并打包为 build/LiteTab.app
./scripts/build.sh

# 3. 启动
open build/LiteTab.app
```

### 自检模式

```bash
open -n -W --stdout /tmp/litetab-selftest.log --stderr /tmp/litetab-selftest.log build/LiteTab.app --args --selftest
cat /tmp/litetab-selftest.log
```

## 权限说明

首次使用需要在 **系统设置 › 隐私与安全性** 中为 `LiteTab` 授予：
1. **辅助功能**（监听全局快捷键、枚举真实窗口与置顶切换）
2. **屏幕录制**（抓取窗口实时缩略图）

授权后在菜单栏图标中点击 **退出** 再重新打开即可生效。

## 已知限制

- 开启台前调度时，侧边条带里的窗口要在台上出现过一次后才有缩略图，否则显示应用图标。
- 其他桌面（Space）上的窗口不会显示在当前列表中。
- 已最小化或隐藏的窗口没有实时缩略图，仅展示应用图标与标题。
- macOS 可能会定期再次确认屏幕录制权限。

## 许可证

MIT
