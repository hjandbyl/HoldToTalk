# HoldToTalk 性能实测报告 — 2026-10-20

后续补齐的**手动指定麦克风优化**、独立 ABBA 对照与新包验证见
[MANUAL_INPUT_REPORT.md](MANUAL_INPUT_REPORT.md)。下文为默认输入路径的首轮记录。
首轮大型 trace/二进制目录目前已不在工作区；随源码保留的轻量样本仍可审计。
后续手动路径使用新的独立证据目录，不依赖这些已缺失的首轮文件推导结论。

## 结论与改动

本次只优化一个已证实的瓶颈：**默认输入路径每次听写都重新创建、配置
AVAudioEngine 输入图**。复用一个已经停止的引擎后，真实硬件的预热首帧
中位数减少 **47.4 ms / 16.8%**，停止采集中位数减少 **12.7 ms / 64.6%**。
首次启动没有稳定改善；没有声称物理快捷键到屏幕显示的端到端延迟改善。

修改位置：

- `Services/DefaultAudioEnginePool.swift`：一个停止状态的引擎，独占取用；
  设备 UID 不匹配时丢弃，配置变化使缓存及未归还的租约失效。
- `Services/AudioRecorder.swift`、`AudioCaptureBuffer.swift`：只有成功启动、
  停止并排空且无采集错误的默认引擎可以归还。移除旧 tap，每次重新安装
  当前会话回调；文件、环形缓冲、转换器和频谱状态仍按会话释放。
- `App/AppEnvironment.swift`：拥有缓存，权限变化/暂停时清空，退出时等待释放。
  Core Audio 对象销毁放到后台，避免清理阻塞主线程。
- `Support/PerformanceTrace.swift` 及调用点：少量 OSSignposter 阶段边界，
  不记录语音、文本、凭据或目标应用内容。`DiagnosticsStore` 明确指标注释。

代价是空闲保留一个停止的音频图，以及一段需要处理失效的生命周期代码。
没有保持麦克风录音，没有切换到不同的 AudioUnit 处理路径，没有改模型、
线程数、采样率、尾音等待、音频切片、识别策略、插入顺序或签名配置。

## 环境与方法

- 起点提交：`590623c4730399b81531eae9c89df166ca6f9d07`，开始时工作区干净。
- MacBook Pro / M2 Pro / 10 核 / 16 GB；arm64；macOS 27.0.1 (26A434)；
  Xcode 27.1 (27A9275)，Swift 6.4。接交流电；检查时无系统热/性能警告。
  未关闭用户其他应用，因此保留波动，使用 ABBA 顺序抵消时间趋势。
- 正式对比：**同一个 SwiftPM Release 优化二进制**，注入缓存开/关为唯一变量；
  关缓存重现原来的每会话重建路径，两边埋点、测试、PCM 处理完全相同。
  3 个 ABBA 块，每进程 9 次；每版 6 个进程首次样本 + 48 个预热样本。
  每次首帧后继续采集 500 ms，再停止；每组末尾观察 3 秒空闲。
  这 500 ms 是测试持有时间，不计入启动/停止耗时；采集测试直接调用服务，
  无协调器尾音等待。协调器回放固定 `tailPadding=0`；Bluetooth 的 350 ms
  尾音只覆盖了可取消单测，未混入实机数字或声称已实测。
- 硬件固定：系统默认 `Wireless Mic Rx`，48 kHz、双声道，系统麦克风模式
  “语音突显”。硬件测试测启动/停止，输入是现场环境声，**不是固定声源的
  声学端到端质量测试**。首帧定义是首个非空缓冲进入环形队列。
- 固定回放：SenseVoice 2024-07-17 int8，CPU、4 线程、greedy、auto、ITN=1；
  官方 `zh.wav` 5.592 s / 89,472 帧与 `en.wav` 7.152 s / 114,432 帧，
  都为 16 kHz 单声道 PCM16。模型和音频 SHA-256 见证据目录。
  云端为实际 Volcengine，中文音频每次发出 178,944 字节，约 100 ms 一包。
- 所有正式数值来自**未挂 profiler**的运行。另采 Time Profiler、System Trace
  定位。Release 二进制和原始 trace 保留在下述本地证据目录。

## 数值与因果证据

单位 ms，表示中位数 [最小值, 最大值]。不报告 p95/p99；进程数、设备数和
输入种类不足以支持可靠的尾延迟或跨设备结论。

| 边界 | 每版 n | 重建 | 复用 | 中位数绝对收益 |
|---|---:|---:|---:|---:|
| 预热 start 请求 → 首帧 | 48 | 281.26 [257.19, 336.78] | 233.88 [207.15, 241.79] | 47.38 |
| 预热 start 请求 → start 返回 | 48 | 174.13 [150.58, 229.78] | 127.60 [100.88, 135.22] | 46.53 |
| 预热 stop 调用 → 文件关闭/排空返回 | 48 | 19.68 [12.49, 31.96] | 6.96 [2.34, 15.56] | 12.72 |
| 每进程首次 start → 首帧 | 6 | 723.55 [641.94, 740.58] | 719.13 [639.56, 790.15] | 未证实改善 |

六组预热首帧中位数，重建为 271.96 / 286.21 / 282.51 / 279.67 /
281.47 / 283.67；复用为 234.95 / 226.40 / 233.61 / 228.54 / 232.63 /
234.31。ABBA 后重新关闭缓存，慢路径恢复；不是仅比较一次“冷”与一次“热”。

**定位证据**：附加式 System Trace 中，重建的 25 个完整 `CaptureConfigure`
区间中位数 112.62 ms，复用的 20 个区间 65.33 ms，差 47.28 ms。
`CaptureHardwareStart` 则为 59.59 / 63.03 ms，没有改善。
重建配置区间累计 96.0% 是该后台线程的 Blocked 状态。CPU 栈中同时可见
`configuredDefaultEngine → AVAudioEngine inputNode / UpdateInputNode →
allocateRenderResources / AudioUnitInitialize`。这支持“消除重复输入图配置
及相关系统等待”的解释，不支持把问题归咎于 SwiftUI 或增加计算线程。

另一个单变量试验把 tap 请求从 2048 改为 512 帧，预热首帧仍为
283.2 / 297.4 ms（此前 289.2 / 274.1 ms）；start 返回到首帧仍约
106–107 ms。**无可测收益，已撤回**。显式 AudioUnit 路径虽更快，但麦克风
处理语义不同，未拿它替换默认路径。

## 整体基线与正确性

| 检查 | 证据及解释 |
|---|---|
| 空闲应用 | 现有应用 15 秒 CPU 累计约 50 ms；RSS 37.5–46.1 MiB。Time Profiler 约 16 秒仅 4 个运行采样；3 秒 `sample` 主线程主要等待事件。仅作为初步调查，未证明该已运行二进制与源码完全一致。 |
| 改动的空闲代价 | 正式测试进程每组结束 3 秒 CPU：重建 0.108–0.246%，复用 0.139–0.249%；RSS 分别 34.25–37.77 / 34.50–37.70 MiB。进程寿命峰值 RSS 最大 40.12 / 40.03 MiB。没有测得持续忙循环或明显内存代价。 |
| 多轮增长 | 每组第 2→9 次 RSS 增量重建 -2.86–0.80 MiB、复用 -2.34–0.77 MiB；负值可来自系统回收。短样本不证明长期无增长。 |
| 本地固定中文 | 每版 12 次实际识别；预热中位数 70.44 / 70.69 ms，全部输出“开放时间早上9点至下午5点。”。模型预载 543.7 / 452.7 ms，首次解码 114.0 / 101.1 ms；这些未交替的加载差异不归为优化收益。 |
| 本地英文 | 基线 10 次输出一致，修改版另做 20 次 Time Profiler 回放并断言输出相同；把参考中的 gold 识别成 code。保留这项既有质量缺陷，不能把重复输出一致称为零识别错误。 |
| 本地排队与计算 | 上述独立 trace 中，22 个工作队列等待中位数 0.011 ms，范围 0.008–0.123 ms；20 次解码中位数 86.89 ms。该串行回放没有证实调度为主导瓶颈；不能外推重负载积压。 |
| 云端实际回放 | 修改前后各 3 次。`sendAudio` await 累计 28.0–42.5 / 37.9–42.1 ms；finish→结果 549.9–674.8 / 546.7–795.8 ms。字词完整，后组有两次多了逗号。没有云端提速结论；等待混合了客户端、网络与服务端，服务端耗时未知。 |
| 连续协调器会话 | 每版 8 次，固定文件替代采集、真实本地识别、模拟插入。首对会话在识别期间重叠，全部完成和清理；独立回归测试用不同文本验证顺序、失败释放、取消及积压上限。 |
| 真实目标应用 | 6 次本地固定中文识别后插入专用空 TextEdit 文档，逐次读回完整 AX 文本值。文件就绪→AX 值首轮 1052.0 ms（含首次识别与目标激活），其余 75.35–81.15 ms；预热插入调用 1.53–6.11 ms。插入返回后才开始 AX 轮询，因此记录的是可读回时刻上界，非像素出现时刻。 |
| 泄漏对照 | 每版独立连续 30 次真实采集后用 `leaks --noContent` 检查，均为相同 4 项、592 字节（Swift 字符串字典及 CFString）。未观察到新增泄漏；来源未确定，不声称零泄漏。缓存对象释放另由 weak 引用单测验证。 |

本地回放不同进程的峰值 RSS 波动较大（约 590–781 MiB），连续协调器测试
约 789–796 MiB。这里只使用真实进程指标报告，不拿云端缓冲峰值替代内存，
也不把这组未交替的 RSS 差异归为改善。

## 验证与边界

新增缓存测试覆盖独占取用、设备不匹配、
未知设备、配置通知失效、clear 后迟到归还和 shutdown 释放。原有测试覆盖
取消、启动/录音失败、尾音取消、按序插入、溢出、环形缓冲完整性、100 会话
清理及云端超时。真实采集批次的写入失败均为 0。

| 命令/检查 | 结果、范围及原始日志 |
|---|---|
| 修改前 `./script/test.sh` | 61 项通过；`baseline-tests.log`。 |
| 最终 `./script/test.sh` | 71 项中 66 通过、5 个性能入口按设计跳过，0 失败；`final-debug-tests.log`。 |
| 最终 `./script/test.sh -c release` | 同样 66 通过、5 跳过，0 失败；`final-release-tests.log`。 |
| 五个 opt-in 入口 | local、coordinator、cloud、capture、target 均单独实际运行；上表标明模拟与真实边界，逐样本见证据。 |
| `./script/build_and_run.sh build` | 原生 Xcode Debug 应用构建、打包及现有签名通过；`native-build.log`。不用于正式性能比较。 |
| `./script/build_and_run.sh --verify` | 构建并启动，进程存活；`native-verify.log`。仅启动冒烟。 |
| Xcode MCP | 检查工作区、scheme、target/build settings；新增缓存、AudioRecorder、StreamingRecognitionSession 的 IDE 诊断均为 0，见 `xcode-diagnostics.json`。 |
| 静态检查 | `bash -n script/performance/compare_capture.sh`、三个 Python 脚本编译、`git diff --check` 通过。 |
| 复现工具自检 | 实际运行交付的 `profile_capture.py`，24 次真实采集并生成有效 trace；重新运行 `summarize.py` 与保存汇总逐字一致。日志见 `reproduction-script.log`，退出状态见 `checks.json`。 |

未单独再跑 `swift build`：Debug/Release XCTest 已编译同一可执行目标，原生
脚本也完成构建。未运行额外的项目结构/资源检查命令（`plutil`、
`xcodebuild -list` 和独立 asset/signing 构建）：没有改 pbxproj、资源、签名、
链接设置或 runtime；脚本本身已验证原生目标。没有用这些构建结果替代音频
与插入的实测。

代码审查阶段的待验证假设：24 Hz 频谱更新是否使录音期间的 SwiftUI 更新
或主线程出现明显成本。本次没有录音界面的相应 trace，因此没有把它写成
瓶颈结论，也没有为它扩大视图重构范围。

仍缺少：物理快捷键→硬件完整固定语音→云/本地→目标屏幕显示的一次统一
时钟测量；Bluetooth 350 ms 尾音及设备热拔插的实机回归；多机型、长语音、
其他本地模型及千问路径；SwiftUI 录音动画成本和长期驻留趋势。
这些没有用模拟测试或 `--verify` 代替。

最小补测：将固定 WAV 经可重复声学/硬件回环输入同一麦克风，用 Release
应用执行 ABBA 快捷键会话，保留 `ShortcutTransition.eventUptime`、会话
signpost、目标 AX 内容变化（若要像素边界需同步屏幕帧）和每次录音，再
逐字比较参考文本。Bluetooth 单列配置尾音 350 ms 和超出它的额外耗时；
拔插/权限撤销单列失败清理，不混入正常延迟分布。

## 原始证据与复现

运行命令、指标边界及脚本入口见 [README.md](README.md)。

完整本地证据根：
`/Users/hanjian/Desktop/HoldToTalk/.build/performance/2026-10-20/`

- `formal-complete/r*-pool*.log`：12 组原始样本；`samples.jsonl` 是逐行提取，
  `formal-summary.txt` 为汇总。早先 `formal/` 批次被会话中断，未纳入结果。
- `capture-attached-pool0.trace` / `capture-attached-pool1.trace`：有效的真实
  硬件 System Trace，含 signpost、CPU 栈和线程状态；对应 XML 可直接审计。
- `initial-idle.trace`、`initial-idle.sample.txt`、`initial-idle-ps.json`：
  空闲调查。`capture-baseline.trace`、`capture-system-pool0.trace` 是
  Instruments 启动导致权限不足而跳过录音的尝试，**不作为硬件证据**。
- `capture-tap512.log`：已撤销试验；`local-*.log`、`cloud-*.log`、
  `coordinator-*.log`、`target-local-zh.log`：其他路径、质量和插入原始结果。
- `local-candidate.trace`：固定英文 Time Profiler；`leaks-clean-pool*.txt`：
  两版各 30 次后的泄漏扫描（禁用内存内容输出）。
- `baseline-release/`、`candidate-release/`、`replay-binary-sha256.txt`：
  测量二进制；`fixture-sha256.txt`：固定输入；`existing-metrics.ndjson`
  为空调查结果（没有历史会话指标可用）。

轻量原始样本、哈希及汇总随源码放在 `evidence/2026-10-20/`；
大型 trace、二进制和模型未加入版本控制，清理 `.build` 前请另行保存。
正式采集使用保留的 `candidate-release/` 快照及其哈希；随后只完善了测试
环境变量过滤和云端埋点连接 ID，没有更改被测采集实现。
