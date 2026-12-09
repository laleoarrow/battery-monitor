# Wattson 5.0.13

**用一杯咖啡，让 Mac 在需要时保持唤醒。** 点击杯子开始 30 分钟的保活，再点一次即可停止。时间槽可改为 1 小时、2 小时或持续到手动结束。倒入的液体会随剩余时间减少。

点击右侧图标可以开启按应用保活。默认列表包含 Codex，也可以添加或移除其他应用。应用最小化后依然有效。多款应用同时运行时，图标约每 4 秒翻转一次。手动计时结束后，仍有匹配应用就会接续显示带有主题色的 Automatic。

也可以选择「Keep Awake Whenever Plugged In」，即使退出所有应用也能自动保活。两种自动模式默认关闭，任选其一，再点一次即可关闭。

保活只在接电且桌面解锁时生效。拔电或锁屏会结束当前手动计时。恢复条件后，自动模式会重新判断。退出 Wattson 会释放保活声明。功能内置于 Wattson，沿用系统锁屏设置，无需另装常驻程序。

本版还改进了 macOS 27 上的 Liquid Glass 模式选择和进程操作按钮。

![Keep Awake 深色矢量设计预览](https://raw.githubusercontent.com/laleoarrow/battery-monitor/v5.0.13/design/releases/v5.0.13/previews/keep-awake-dark.png)

[明暗设计图集及可编辑 SVG](https://laleoarrow.github.io/battery-monitor/design/v5.0.13/) · [浅色设计预览](https://raw.githubusercontent.com/laleoarrow/battery-monitor/v5.0.13/design/releases/v5.0.13/previews/keep-awake-light.png)

**安装**　已有 PKG 用户请用 [PKG](https://github.com/laleoarrow/battery-monitor/releases/download/v5.0.13/Wattson-v5.0.13-macos-universal.pkg) 升级应用与辅助程序。Homebrew 用户可用 `brew upgrade --cask laleoarrow/tap/wattson`。[DMG](https://github.com/laleoarrow/battery-monitor/releases/download/v5.0.13/Wattson-v5.0.13-macos-universal.dmg) 仅含应用，适合只读监测。

**社区版**　应用和辅助程序采用 ad-hoc 临时签名，PKG 与 DMG 未签名，未经 Apple 公证。支持 macOS 12 及以上的 Apple 芯片和 Intel Mac。
