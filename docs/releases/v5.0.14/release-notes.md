# Wattson 5.0.14

**续杯时，咖啡从原来的位置继续上涨。** 比如 30 分钟的计时还剩 15 分钟，改选 1 小时后，槽里会先保留半杯，等细流落下再逐渐补满。调整系统日期或时间也不会改变剩余时长。

- **应用识别**　新加入的应用首次启动后，硬币会更新为真实图标。扩展名为 `.APP` 或其他大小写组合的应用也能正常识别。
- **启动时管理保活**　如果首次电池读数还没到，已开启自动保活的用户可以点击菜单栏上的横线，查看保活状态或关闭自动保活。
- **滚动时暂停动画**　咖啡行完全滚出可见区域后，杯内波动和硬币翻转会暂停。保活与计时照常运行，滚回来就能看到当前状态。

![Keep Awake 深色矢量设计预览](https://raw.githubusercontent.com/laleoarrow/battery-monitor/v5.0.14/design/releases/v5.0.14/previews/keep-awake-dark.png)

[明暗设计图集及可编辑 SVG](https://laleoarrow.github.io/battery-monitor/design/v5.0.14/) · [浅色设计预览](https://raw.githubusercontent.com/laleoarrow/battery-monitor/v5.0.14/design/releases/v5.0.14/previews/keep-awake-light.png)

**安装**　已有 PKG 用户请用 [PKG](https://github.com/laleoarrow/battery-monitor/releases/download/v5.0.14/Wattson-v5.0.14-macos-universal.pkg) 同步升级应用和辅助程序。Homebrew 用户可运行 `brew upgrade --cask laleoarrow/tap/wattson`。[DMG](https://github.com/laleoarrow/battery-monitor/releases/download/v5.0.14/Wattson-v5.0.14-macos-universal.dmg) 仅含应用，适合只读监测。

**社区版**　应用和辅助程序采用 ad-hoc 临时签名。PKG 与 DMG 未签名，未经 Apple 公证。支持 macOS 12 及以上的 Apple 芯片和 Intel Mac。
