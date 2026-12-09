# Coffee 实机保活验收

2026-12-09 在 Apple silicon、macOS 27.2.1 上运行 `bash design/coffee/validation/run.sh`。需要外接电源、桌面解锁、Codex 与另外两个普通应用正在运行。脚本用 Wattson 的沙盒权限编译、签名并校验临时测试包，运行真实控制器、IOKit 和 AppKit 单行控件。测试包没有显示窗口，未替换或重启已安装的 Wattson 5.0.12。

## 结果

- `pmset -g assertions` 只统计测试 PID 且名称以 `Wattson Coffee:` 开头的记录。独立的 CodexAwake（PID 6533）始终保留其自己的三条记录。未使用全系统的防休眠总数推断本功能生效。
- 使用本机运行中的 `com.openai.codex` 验证单一匹配，确认硬币显示的 Bundle ID，并在沙盒中读取、区分该应用包内的浅色和深色 Codex 图标。随后增加两个正在运行的主应用。通过杯子按钮启动 30 分钟，再次点击停止。手动结束后显示 Automatic。时长菜单切换至 Until Stopped，再关闭自动保活。两条防休眠声明的 ID 在切换中保持不变。
- 两次真实启动并退出自有无窗口应用。第一次退出时手动保活仍在，第二次只开自动模式，退出后归零。初测发现菜单栏应用不发常规启动通知，加上运行应用列表观察后复测通过。参见 [Apple 的通知说明](https://developer.apple.com/documentation/appkit/nsworkspace/didlaunchapplicationnotification)。
- 进程内发送会话失活通知，随后立即补查，两种来源仍全部释放。恢复通知只重启自动模式。另一次故意不发送恢复通知，2.1 秒后重新读取实际会话，自动模式恢复，手动计时保持结束。另行注入电池、未知供电、锁定、时间到期和用户活跃声明错误，核验真实 IOKit 释放与恢复。没有物理拔电或锁定用户桌面。
- 主动停止控制器、重新启动后用 `NSApplication.terminate` 退出，两次均观察到三条声明归零。

## 临时虚拟机真实锁屏

在独立的 Tart 克隆中用最新控制器复测真实锁屏。来宾为 macOS 26.6.1（25G76，VirtualMac2,1），`pmset -g batt` 报告 AC Power。临时应用采用 Wattson 沙盒权限，使用下列两份生产源码。Finder 自动匹配与手动 30 分钟同时生效后，从来宾系统发起锁屏。下表时间以初次读取为零点，包含读取 `pmset` 和请求锁屏的耗时。

| 相对时间 | 检查环节 | 系统会话 | Finder 匹配 | 手动保活 | PID 859 的声明数 |
| --- | --- | --- | --- | --- | ---: |
| 0.000 s | 锁屏前 | 已解锁 | 是 | 开启 | 3 |
| 0.268 s | 控制器自动响应 | 已锁定 | 是 | 已结束 | 0 |
| 3.861 s | 超过 2 秒保护期后主动补查 | 已锁定 | 是 | 已结束 | 0 |
| 32.926 s | 超过 30 秒补查周期 | 已锁定 | 是 | 已结束 | 0 |

四次检查时测试进程都存活。系统锁定状态来自 `CGSessionCopyCurrentDictionary`。首次释放由控制器自行触发，其后调用一次 `recheck()`，继续观察至锁屏超过 32 秒。控制器在此期间没有再次进入保活状态。

测试没有注入会话通知或输入事件，未解锁来宾，也未改变密码与锁屏设置。来宾资源审计在 37.805 秒内完成 172 次检查，进程、应用注册、偏好及目录检查均通过。临时克隆随后销毁，两个既有虚拟机保持停止状态。恢复自动模式由上方进程内通知测试覆盖。

```text
2cd1d679ce49d317acd5600218692bb47f6304aa76204d63bf660f1c7b4ca2b5  Core/CoffeeController.swift
af931f77e3c3c930c8845a64da1c2f7280e8bfb0f538e9adae21de4f2a1e239a  Core/CoffeeEngine.swift
before t=0.000 locked=false availability=ready manual=true active=true finder=true
before pid 859 assertions 3 processAlive True
pid 859(WattsonLockProbe): [0x0000003d000181b6] 00:00:00 PreventUserIdleSystemSleep named: "Wattson Coffee: keep system awake"
pid 859(WattsonLockProbe): [0x0000003d000581b5] 00:00:00 PreventUserIdleDisplaySleep named: "Wattson Coffee: keep display awake"
pid 859(WattsonLockProbe): [0x0000003d000981b7] 00:00:00 UserIsActive named: "Wattson Coffee: keep session active"
Guest-only lock result 0
observed t=0.268 locked=true availability=locked manual=false active=false finder=true
observed pid 859 assertions 0 processAlive True
rechecked t=3.861 locked=true availability=locked manual=false active=false finder=true
rechecked pid 859 assertions 0 processAlive True
sustained t=32.926 locked=true availability=locked manual=false active=false finder=true
sustained pid 859 assertions 0 processAlive True
```

## 隐藏时的开销

在倒咖啡动画已启动且三款应用匹配时调用实际隐藏与停动画接口。等待 0.4 秒后采样 22 秒，用 `getrusage` 累计进程用户态和内核态 CPU 时间，以 `ps` 读取起止 RSS。两次检查均无控件计时器或图层动画，包含遮罩。第 12 秒与第 21 秒读取用户活跃声明，显示分别在 2 秒和 1 秒前刷新。重新显示时倒计时已进入 29 分钟区间。

| 测试进程 PID | 采样时间 | CPU 时间 | 单核占比 | 起止 RSS（KiB） |
| --- | ---: | ---: | ---: | ---: |
| 24892 | 22.000 s | 25.594 ms | 0.1163% | 46720 → 46848 |
| 27603 | 22.000 s | 12.543 ms | 0.0570% | 46640 → 46544 |
| 35996 | 22.000 s | 63.636 ms | 0.2893% | 49136 → 49376 |
| 45422 | 22.001 s | 19.939 ms | 0.0906% | 49088 → 46304 |
| 50227 | 22.001 s | 21.049 ms | 0.0957% | 49072 → 49184 |

数据描述运行该控件和控制器的独立测试进程。样本不包含完整 Wattson 的电量采集、弹窗宿主或窗口合成，无法据此推断长期内存走势或整机节电量。

前两次使用初版动效。后三次包含杯内波动、修订后的倾倒轨迹和 Codex 图标。最后一次还包含翻转开始时防止图标提前切换的修改。下方为最后一次的源码 SHA-256 与实际采样。

## 复测的 PID 记录

```text
2cd1d679ce49d317acd5600218692bb47f6304aa76204d63bf660f1c7b4ca2b5  Core/CoffeeController.swift
af931f77e3c3c930c8845a64da1c2f7280e8bfb0f538e9adae21de4f2a1e239a  Core/CoffeeEngine.swift
18d202edd75625aed4e49232863a2362b7738ec0bb75a862cef06fe542ab81a5  Popover/CoffeeCoin.swift
da06b44c396d795b17a64121e6951252d841b7e7eed54c8464031f26663f6ae4  Popover/CoffeePour.swift
6377314c36b7c884854e477e93a636d64c6b2505f601a3144fcebffcf77e02b8  Popover/CoffeeView.swift
baseline 0 assertions
pid 50227(WattsonProbe): [0x000c794e000198a7] 00:00:00 PreventUserIdleSystemSleep named: "Wattson Coffee: keep system awake"
pid 50227(WattsonProbe): [0x000c794e000598a6] 00:00:00 PreventUserIdleDisplaySleep named: "Wattson Coffee: keep display awake"
pid 50227(WattsonProbe): [0x000c794e000998a8] 00:00:00 UserIsActive named: "Wattson Coffee: keep session active"
Separate CodexAwake records excluded: 3
codex 3 assertions
both 3 assertions
hidden 3 assertions
heartbeat1 user activity age 2 s
heartbeat1 3 assertions
heartbeat2 user activity age 1 s
heartbeat2 3 assertions
elapsed 3 assertions
wall=22.001s cpu=21.049ms core=0.0957% rowScheduledWork=0 rowAnimations=0 rssKiB 49072 -> 49184
automatic 3 assertions
manual 3 assertions
disabled 0 assertions
unmatched 0 assertions
launched 3 assertions
beforeQuit 3 assertions
afterQuit 3 assertions
relaunch 0 assertions
fixtureOnly 3 assertions
lastQuit 0 assertions
beforeSessionResign 3 assertions
injected-session-resign 0 assertions
injected-session-resume 3 assertions
missed-resume 0 assertions
rechecked-session 3 assertions
disabledAfterResume 0 assertions
before-battery 3 assertions
injected-battery 0 assertions
before-unknown 3 assertions
injected-unknown 0 assertions
before-locked 3 assertions
injected-locked 0 assertions
before-expiry 3 assertions
injected-expiry 3 assertions
injected-error 0 assertions
recovered 3 assertions
released 0 assertions
beforeStop 3 assertions
shutdown 0 assertions
beforeExit 3 assertions
exited 0 assertions
```
