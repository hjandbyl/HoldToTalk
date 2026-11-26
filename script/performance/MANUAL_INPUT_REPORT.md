# 手动指定麦克风：性能实测补充 — 2026-10-20

手动选择麦克风的路径现已一起优化。本轮复用一个**已停止、绑定指定设备的
HAL AudioUnit**，没有把指定设备改成系统默认输入。它位于云端与本地识别共用
的采集层；下面的数值来自采集服务，不是识别服务或屏幕出字的端到端收益。

## 采集服务对照

同一 SwiftPM Release 优化二进制，关闭/开启缓存为唯一变量，3 组 ABBA，
每进程 9 次真实采集；每版 6 个进程首次样本、48 个预热样本。未同时运行
构建或 profiler。每次首帧后继续采集 500 ms，随后停止；这 500 ms 不计入
启动/停止耗时。直接调用采集服务，无快捷键派发、协调器尾音或识别等待。

第一批为文件采集形态（本地识别的采集方式，未启用 streaming PCM 转换）。
单位 ms，中位数 [最小值, 最大值]：

| 边界 | 每版 n | 每次重建 | 复用停止的 unit | 结论 |
|---|---:|---:|---:|---|
| 预热 start 请求 → 首个非空 PCM 进入环形队列 | 48 | 123.23 [77.28, 157.58] | 81.86 [69.19, 88.53] | **减少 41.36 ms / 33.6%** |
| 预热 start 请求 → start 返回 | 48 | 112.82 [66.70, 147.90] | 71.81 [58.95, 85.22] | 减少 41.02 ms / 36.4% |
| 预热 stop 调用 → 文件关闭、排空并返回 | 48 | 19.49 [8.10, 259.05] | 19.63 [11.66, 27.29] | 未证实改善 |
| 每进程首次 start → 首帧 | 6 | 542.76 [536.52, 547.88] | 538.47 [519.03, 545.27] | 未证实首次启动改善 |

六组预热首帧中位数：重建 122.37 / 118.92 / 123.32 / 123.77 / 121.45 /
126.32；复用 82.32 / 82.90 / 80.13 / 80.65 / 83.23 / 82.02。
交替关闭缓存后慢路径恢复。另一个先行 ABBA 批次得到 40.79 ms / 32.8%
的首帧收益；随后完善 shutdown 监听清理后独立重测，未合并两批样本。

不报告可靠的 P95/P99 改善。先行批次两版都出现过约 265–269 ms 的停止
样本，因此不能把最终这一批的最大值差异当成可靠的尾延迟收益。

随后又对启用 **16 kHz / PCM16 / mono streaming 转换**的形态做独立对照，
同样 3 组 ABBA、每版 48 个预热样本，发送端用字节计数替代网络。该批每轮
还检查录音文件至少覆盖 450 ms、文件与 streaming 的帧/字节对应关系。
108 次采集全部通过这些断言：

| 边界 | 重建 | 复用 | 结论 |
|---|---:|---:|---|
| 预热 start → 首帧 | 105.68 [102.64, 117.18] | 72.68 [69.54, 76.33] | **减少 33.00 ms / 31.2%** |
| 预热 start → start 返回 | 95.08 [92.04, 106.94] | 62.96 [59.79, 66.68] | 减少 32.12 ms |
| 预热 stop → 排空返回 | 16.53 [9.66, 23.90] | 13.75 [10.52, 22.71] | 点估计减少 2.78 ms；不外推为稳定停止收益 |
| 每进程首次 start → 首帧（每版 n=6） | 337.49 [331.38, 340.97] | 334.77 [323.26, 342.19] | 未证实首次启动改善 |

两批各自内部使用相同二进制和条件；绝对值受测试时段和系统状态影响，
不能横向把两批之差解释为本地/在线引擎的差别。后者没有测量网络、服务端
或实际出字时间，不能把 33 ms 当作云端结果返回的收益。

## 定位、实验与实现

复现场景：在设置中明确选择 Wireless Mic Rx，停止一次听写后再次开始。
旧代码的 `AudioRecorder.configuredCaptureBackend` 每次调用
`AudioUnitInputCapture.init`，逐次创建组件、绑定设备、设置格式并初始化，
停止后再 uninitialize/dispose。代码审查时这是待验证假设；以下 trace 和
单变量实验支持保留复用改动。

独立 Time Profiler 的 signpost 区间：

| 阶段 | 重建 | 复用 |
|---|---:|---:|
| CaptureConfigure | 24 个完整区间，中位数 54.75 ms | 25 个完整区间，中位数 2.29 ms |
| HALConfigure（嵌套在上项中） | 53.61 ms | 采样窗口内没有重复创建区间 |
| HALInitialize（嵌套在上项中） | 13.37 ms | 采样窗口内没有重复初始化区间 |
| HALDispose | 23 个区间，中位数 13.91 ms | 停止后保留对象，不逐轮销毁 |
| CaptureHardwareStart | 60.07 ms | 69.93 ms |

CPU 栈可见 AudioComponentInstanceNew、AudioUnitInitialize、HAL 属性读取/
设置及 AudioComponentInstanceDispose。这里没有把 CPU 样本数当作完整等待
耗时：阶段区间含同步等待，系统服务细项仍未知。配置阶段省下约 52 ms，
硬件启动阶段在该 trace 中反而更慢；未挂 profiler 的首帧净收益约 41 ms。
没有通过持续打开麦克风消除硬件启动，也没有宣称停止阶段提速。

本轮 System Trace 附加尝试未开始有效录制并在 180 秒后超时，原因未确定；
保留失败日志，不把其目录当作证据。Time Profiler 则正常完成，基线进程
70 次、候选进程 40 次真实采集，阶段数据只取录制窗口内完整区间。

最小修改：

- `AudioInputUnitPool.swift`：一个停止的 unit，独占租约；按设备 UID、
  Core Audio device ID、采样率、声道和缓冲帧数校验。设备通知、权限变化、
  暂停及 shutdown 清空并使未归还租约失效；后台销毁，shutdown 移除监听。
- `AudioUnitInputCapture.swift`、`AudioCallbackGate.swift`、`AudioQueueState.h`：
  硬件停止后等待已进入的回调退出，才清除旧会话 handler；下次启动前绑定
  新 handler。音频回调只做有界原子操作，不加锁或等待。渲染/停止失败的
  unit 不复用。
- `AudioRecorder.swift`、`AudioCaptureBuffer.swift`、`AppEnvironment.swift`：
  注入缓存；只有成功启动、停止、排空且无采集错误的 unit 可归还。文件、
  PCM 环形队列、转换器、频谱及业务会话仍逐轮创建和清理。

代价：空闲保留一个已初始化且停止的 HAL unit、PCM 渲染缓冲与设备监听；
归还时还会重新校验设备配置。原默认路径的缓存继续独立存在。

## 资源与正确性

正式每组末尾 3 秒空闲，CPU 以 100% 为一核：重建 0.174–0.230%，复用
0.183–0.251%。RSS 为 32.69–35.84 / 32.83–35.86 MiB；进程寿命峰值 RSS
最大 36.72 / 36.70 MiB。每组第 2→9 次 RSS 增量为 -3.00–0.17 /
-2.67–0.19 MiB。没有测到明显短期资源代价，不证明长期驻留无增长。
这些是进程 RSS，不是缓冲队列字节数或物理 footprint。

最终打包的 Release 应用启动后另观察约 19 秒：`ps` 的百分之一秒 CPU 计时
未显示可分辨增长，RSS 稳定在 35.39 MiB。该次尚未通过 GUI 录音、缓存为空；
热缓存状态的资源数据仍以上述独立采集进程短测为准。

另行各做 30 次真实采集，在停止间隔用 `leaks --noContent` 扫描：两版均
3 项、512 字节，根为 Swift 字符串字典，来源未确定；没有新增泄漏证据，
也没有声称零泄漏。`leaks` 因报告泄漏而退出 1；采集测试本身均退出 0。

- 真实硬件回归：明确选择 Wireless Mic Rx，切换到内置麦克风再切回；
  采集中清空缓存后拒绝迟到归还；不存在的指定设备明确失败、不回退。
  六轮均关闭文件、排空、校验帧数/格式和 streaming PCM，shutdown 后弱引用
  确认缓存 unit 释放。文件时长折算 PCM 与 streaming 字节数相差 11.3–12
  字节，测试阈值为 64 字节；没有把格式转换称为逐采样无损。
  最后用两个 ABBA 块启动 8 个新进程（缓存开/关各 4），共 48 轮均通过，
  原始结果在 `final-integrity/`。没有延长 220 ms 的检查窗口或放松阈值。
- 受控 PCM 回归：固定 1,024 帧数据在两轮会话中逐样本比较，关闭期间仍
  排空已进入回调的最后一帧，拒绝迟到回调。另做 200 次并发回调/会话替换，
  检查不能访问已退休的会话。
- 缓存回归：独占取用、换设备、device ID 改变、采样率/声道/缓冲大小变化、
  未知配置、清空后的迟到归还和 shutdown 释放。格式变化为受控单测，未
  实际修改系统采样率；物理热拔插仍未验证。
- 识别与插入：本轮未修改识别、尾音、文本处理和按序插入，也未重新下载
  模型跑 ASR 质量集。前轮固定中英文/真实云端与 TextEdit 回读的范围见
  `REPORT.md`；不能用那些回放替代这条硬件路径的固定声学输入质量验证。

### 保留的首轮短录音异常

一次最终回归曾失败：首帧后等待约 220 ms，首轮文件只有 512 帧，低于
8,640 帧断言；后续五轮正常。随后缓存关闭/开启的 8 个新进程都复现了
首轮 512–1,536 帧，临时撤掉实时回调 gate 的 4 个对照也复现。因此不能
把它归因于缓存复用分支，但也不能称首轮音频连续性已完全验证。

仅前移转换器创建未改善，已撤回。独立软件转换预热一度使 4 个新进程通过，
但按新旧二进制交替复测时，未预热的旧版也恢复，因果关系未得到确认；该预热
也已撤回。其后旧版又连续 4 次通过，最终未预热的交付版通过上述 8 个
新进程和 108 次 streaming 对照。保留严格断言与全部失败样本，未隐藏问题。

这项异常的根因仍未知，可能涉及进程/设备启动状态，但没有足够 trace
归因于硬件、系统或首次转换。它是本次**未解决的验证边界**。最小补测是
在可稳定复现时同步记录输入回调 host time/帧数、首次转换区间与 System
Trace；另用完全未改动的采集实现对照。当前没有为重现而重启系统音频服务。

## 检查与复现

- `./script/test.sh`：79 项，73 通过、6 个 opt-in 入口跳过，0 失败。
- `./script/test.sh -c release -Xswiftc -strict-concurrency=complete`：同上，
  无编译警告。硬件性能及生命周期入口分别实际执行。
- `./script/test.sh --sanitize=thread --filter 'AudioInputUnitPoolTests|ConcurrencyPrimitiveTests'`：
  13 项通过，无 Thread Sanitizer 报告。
- `python3 script/performance/replay_integrity.py "$PERF_BUNDLE" OUTPUT`：
  8 个新进程 / 48 轮通过；此前失败实验独立保留，不计作通过。
- 原生 Release ad-hoc 构建、启动冒烟、签名及 ZIP 检查见证据中的最终日志。
  `--verify` 只证明启动进程存活。
  交付仍为 0.2.5（build 40），已重新生成 ZIP 并逐字节核对归档内应用二进制。
- Xcode MCP 检查新增缓存、回调 gate 及 AudioUnit 文件，IDE 诊断为 0。
  Shell/Python 脚本检查与 `git diff --check` 通过。未单独再跑项目结构/资源
  检查命令：没有改 pbxproj、资源、签名设置或 runtime 版本；原生构建已运行。

```bash
./script/test.sh -c release
PERF_BIN="$(swift build -c release --show-bin-path --disable-sandbox --cache-path .build/cache/swiftpm --manifest-cache local)"
ditto "$PERF_BIN" .build/performance/manual-replay
PERF_BUNDLE="$PWD/.build/performance/manual-replay/HoldToTalkTests.xctest"
script/performance/compare_capture.sh "$PERF_BUNDLE" .build/performance/manual-ab explicit
python3 script/performance/summarize.py .build/performance/manual-ab
HTT_PERF=explicit-lifecycle xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testExplicitCaptureLifecycle "$PERF_BUNDLE"
python3 script/performance/replay_integrity.py "$PERF_BUNDLE" .build/performance/manual-integrity
HTT_PERF_CAPTURE_STREAM=1 script/performance/compare_capture.sh "$PERF_BUNDLE" .build/performance/manual-stream-ab explicit
python3 script/performance/profile_capture.py "$PERF_BUNDLE" .build/performance/manual-profile 1 explicit 'Time Profiler'
```

环境：M2 Pro / 16 GiB，macOS 27.0.1，Xcode 27.1 / Swift 6.4，接电；实测
设备为 Wireless Mic Rx、48 kHz、双声道，固定为手动指定路径。现场环境声
不是可重复的固定声源。若换设备，用 `HTT_PERF_DEVICE_UID` 明确指定，不能
直接把此处收益外推到 Bluetooth 或其他硬件。

原始证据根：
`/Users/hanjian/Desktop/HoldToTalk/.build/performance/manual-2026-10-20/`

其中 `final-formal/` 为最终 12 组日志；`formal/` 为独立先行批次。
`stream-formal/` 为启用 streaming 转换的另外 12 组，使用 `delivery-release/`
快照；`final-integrity/` 为最终严格回归。`failed-lifecycle-175653.log`、
`integrity-gate-*`、`integrity-no-gate-*`、`integrity-eager-*`、`integrity-warmed-*`、
`warmup-causality-*`、`old-settle-*` 保留异常复现与已撤回的实验。
`baseline-time-profiler.trace`、`candidate-profile.trace`、对应 signpost XML、
采样栈及精确 Release 快照保留在此。基线开关关闭后，仍运行相同的回调安全
代码；另保留优化前 12 次独立基线（首帧中位数 122.91 ms）供核对。

轻量样本、环境、哈希、泄漏扫描和验证日志随源码保存在
[evidence/manual-input-2026-10-20/](evidence/manual-input-2026-10-20/)。
正式测量快照之后仅完善测试的设备参数校验和退出清理，采集实现未改变；
二进制及相关生产源文件哈希均保留。大型文件在忽略目录中，清理前需另存。

仍未验证：物理快捷键→完整固定语音→云/本地识别→屏幕像素的一体化端到端、
Bluetooth 设备、真实热拔插、系统采样率动态切换及长期资源趋势。最小补测
是用同一固定声源/硬件回环重复输入 Release 应用，关联快捷键事件、采集
signpost、目标 AX 内容与同步屏幕帧，并逐字核对参考文本；设备切换和故障
清理另列，不混入正常延迟分布。
