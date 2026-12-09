# Wattson · Keep Awake

[可编辑矢量稿](Keep-Awake.svg) · [生产界面](native/Panel.png) · [倾倒特写](native/Pour.mp4) · [完整弹窗录屏](native/Panel.mp4) · [实机声明与锁屏](validation/README.md)

## 交互与绘制

- 328 × 54 pt 的一行沿用弹窗的分隔线、凹槽、字号和悬停反馈。旧排序尾部追加 Keep Awake，原有模块的隐藏状态及相对顺序不变。
- 点击左侧杯子开始 30 分钟，再点一次停止。中间选择 30 分钟、1 小时、2 小时或持续至手动结束。可重新计时，也可单独停止手动来源。
- 点击右侧硬币开启自动模式或管理 App。首次使用预置 Codex，自动模式默认关闭，避免升级后意外阻止休眠。关闭弹窗或隐藏模块只停止界面动效。
- 杯身、把手和蒸汽与[设置页母版](../settings/module-icons-vector/coffee.svg)共用轮廓。杯内液面由杯身遮罩裁切，倾斜时计算逆向斜率，让液面接近水平。抬杯和回正时叠加短暂的惯性波动，倒完后液位更低。待机轻晃周期为 3.6 秒。
- 倾倒历时 2.52 秒。杯沿、液面、水流首尾和槽内波头共用 Core Animation 时钟，细流末端随液位抬高。先从落点向两侧铺开，再抬升液位。倒完后填充宽度表示时间占比，仅自动保活时显示 Automatic。
- 多个匹配项每 4 秒翻转一次，转动用时 0.72 秒。硬币的前后两面在侧缘交替可见，单一匹配静止。真实图标来自本机应用。若统一应用包提供 Codex 专属深浅色图标则优先使用，其他情况回退到系统图标。
- 系统开启减少动态效果时直接显示结果。退出、锁定或离开外接电源立即释放自身声明，手动计时结束。恢复后根据当前运行列表重新判定自动保活。

## 验证方法

实机探针在独立签名的临时沙盒中运行生产 `CoffeeController` 和 `CoffeeView`。通过 PID、声明名称和声明 ID 核验归属及交接，单独排除正在运行的 CodexAwake。物理拔电、未知供电和 IOKit 申请错误由注入覆盖，锁屏使用一次性 ARM macOS 来宾。详见[原始记录](validation/README.md)。

GUI 验收使用原生 `GlassPopoverPanel`、`PopoverContentViewController` 及 WindowServer 合成。为突出控件，弹窗只开启能量流、负载条和保活模块。GUI 中的电量与匹配列表使用固定输入，Codex 深浅色图标从宿主应用包复制到临时测试包并核对 SHA-256，其他图标由来宾的 NSWorkspace 提供。正常构建不包含这些 App 的图标文件。

[状态截图](native/States.png)从上至下分为浅色、深色两组，依次展示充电、满电、混合供电、电池供电、低电量、低电量模式。最后五行为待机、申请失败、已锁定、未知供电、减少动态效果。截图只裁切和排列。

## 2026-12-09 原生验收

- [倾倒关键帧](native/Pour.png)和[特写视频](native/Pour.mp4)使用生产控件的 Core Animation 时间轴。每次前进 1/60 秒，等待 WindowServer 合成后再截图。4 秒共 240 张不同的画面，实际采集耗时 33.37 秒。杯内水面在抬杯前和回正后都有变化，时间槽在落水前无闪满。另保留同一版倾倒轨迹的[原速特写](native/Pour-Live.mp4)，4 秒采到 112 张画面。
- [完整弹窗](native/Panel.mp4)原速录制 17 秒。右侧依次显示 Codex、音乐、备忘录、访达、Codex，[四次翻转](native/Turns.png)在约 4.06、8.04、12.11、15.97 秒开始。第 6 秒停止手动模式，自动来源保留。早期录屏出现过下一图标提前闪现，给旋转指定本地起点和在开始前保持初始姿态后，四次翻转都没有再出现闪回。
- 全景共获取 439 张现场画面，按最近采样时刻编码为 30 fps，510 帧中有 84 帧重复。第一、第四次翻转在侧缘有短暂的采集停顿。特写不做图像插帧。参见[采样时间与隐藏测量](validation/capture.json)。
- 来宾 UI 探针关闭弹窗后采样 11.12 秒，单核 CPU 约 0.028%，RSS 从 81,182,720 降至 81,051,648 字节，无控件定时器或图层动画。宿主机带真实保活的[独立采样](validation/README.md)包含 10 秒心跳。
- 885 项 Swift 测试通过，222 个临时偏好域全部清理。Python 共 656 项，652 项通过，4 项可选 GUI 测试跳过。渲染器编译、通用 App 和 helper 构建、20,000 轮动画压力测试均通过。
- 一轮先录屏再运行交互回归时，来宾状态项锚点位于屏幕外，相关用例失败。在新克隆中先运行未修改的默认交互套件，557 项检查全部通过。录屏所用 77 份 Swift 源文件与仓库逐一核对 SHA-256 一致。未升级本机已安装的 Wattson。

## 复现

在仓库根目录运行。GUI 命令需要项目指定的 Tart 基础镜像、ffmpeg 与本机 Codex 图标。实机探针需要已解锁的外接电源环境、正在运行的 Codex 和两个普通应用。每次 GUI 取证使用新的输出目录。

```bash
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" MACOSX_DEPLOYMENT_TARGET=12.0
bash scripts/test_swift.sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -v
bash scripts/measure_renderers.sh --compile-only
bash scripts/build_release.sh
bash design/coffee/validation/run.sh
WATTSON_COFFEE_ONLY=1 bash scripts/verify_process_whitelist_vm.sh "dist/coffee-$(uuidgen)"
```
