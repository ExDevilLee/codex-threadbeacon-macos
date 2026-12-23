# Changelog

ThreadBeacon 的重要用户可见变更记录在此文件中。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循
[Semantic Versioning](https://semver.org/lang/zh-CN/)。

## [Unreleased]

## [0.1.18] - 2026-12-23

### Fixed

- 修复 Codex 将归档写为 `.jsonl.zst` 后，收藏任务的 Rollout 显示不可用、事件和 Token 详情缺失的问题。
  支持直接读取压缩路径，也支持在原 `.jsonl` 缺失时读取同名压缩包。原文件存在时优先读取原文件。
- 分块解压并复用事件与上下文压缩统计，不生成明文文件。损坏或截断的压缩包仍报告读取失败。
  归档任务保持空闲，不触发完成提示，归档内容不用于确认自动恢复。

### 安装说明

本预览包采用 ad-hoc 签名，未使用 Developer ID 签名，未经 Apple 公证。首次打开可能受到
Gatekeeper 限制，请先核对下载来源和 SHA-256。当前版本不保证登录时启动可用。

## [0.1.17] - 2026-12-23

### Fixed

- 修复 Codex 在 `task_complete` 中返回结构化错误时，任务被误标为“刚完成”并可能触发完成提示的问题。
  失败状态不会沿用上一轮的完成记录，也不会仅凭该错误发送恢复提示。
- 兼容 Codex 的 `turn_started` 和 `turn_complete` 事件别名，保留每轮 Token 增量和恢复确认的双重校验。
- 修复 macOS 15 上恢复确认漏读毫秒时间戳的问题，仍需同时检测到匹配的消息和新的任务开始事件。

### 安装说明

本预览包采用 ad-hoc 签名，未使用 Developer ID 签名，未经 Apple 公证。首次打开可能受到
Gatekeeper 限制，请先核对下载来源和 SHA-256。当前版本不保证登录时启动可用。

## [0.1.16] - 2026-12-23

macOS 15 的恢复确认回归测试未通过，未发布安装包。修复已纳入 0.1.17。

## [0.1.15] - 2026-08-10

### Fixed

- 点击"知道了"后，已确认的外部预报不会在下一次轮询或重启后再次出现。系统现在持久记录
  已确认预报的发布时间作为水位线，只有发布时间更晚的新预报才会再次提醒。

## [0.1.14] - 2026-08-10

### Added

- 底栏新增额度重置信号铃铛：本机确认 PLUS 额度从耗尽回升时显示绿色提醒；处于中转站或无法
  本机确认时，可使用外部预报作为橙色提示。提醒仅辅助人工判断，不会自动切换账号或中转站。

### Changed

- 外部预报弹窗现在完整显示预报正文、支持选中复制，并显示预报发布时间，避免长文本被截断后
  无法核对原始信息。

## [0.1.13] - 2026-07-30

### Added

- 底栏新增实验性的 Codex 账户用量快照：通过本地只读 app-server 每 60 秒读取一次，并在手动刷新
  任务时同步更新；显示剩余百分比、用量窗口与重置时间，不读取或展示认证 token。

### Changed

- 底栏将详细任务更新时间收纳为状态图标的悬浮提示和辅助功能标签，主视图改为紧凑的
  `｜剩余用量：97%/周/MM-dd HH:mm` 形式，避免窄窗口内容重叠。

## [0.1.12] - 2026-07-29

### Added

- 主任务右键菜单新增“复制会话 ID / Copy Task ID”，可将当前任务 ID 写入系统剪贴板，便于日志
  排查和反馈问题时准确引用目标会话。

### Changed

- 移除试验性的实时压缩状态、Hook Bridge 和对 `~/.codex/hooks.json` 的写入配置。Token 详情仍只读
  显示 rollout 中可验证的累计压缩次数和最近压缩时间。
- 隐藏 Settings 中的“登录时启动”公开入口；底层实现暂时保留，待签名与发布条件具备后再重新评估。

## [0.1.11] - 2026-07-29

### Added

- 新增 Codex Desktop `等待审批 / Waiting for Approval` 状态：只读匹配当前 Desktop 进程日志中
  带会话 ID 的审批开始事件，并用同 renderer、同 request ID 的响应精确清除。等待审批使用橙色
  状态和独立色盲安全图标，优先覆盖更早的服务异常；新 turn、完成、中断、更新的服务异常、压缩
  活动或 Codex App 重启会防御性清除陈旧状态。

### Fixed

- 兼容当前 Codex 将 HTTP 客户端完成事件写入 `codex_http_client::client` target 的日志格式，继续
  支持旧版 `codex_http_client::default_client`，避免 400、429、502、503 等服务异常在升级后漏报。

### Documentation

- 更新中英文 README、故障排查、隐私说明和状态设计文档，明确等待审批依赖当前 Codex Desktop
  内部日志格式、Codex CLI 不提供该状态，以及审批命令正文和 decision 不会被读取或持久化。

## [0.1.10] - 2026-07-23

### Added

- 新增按“任务 ID + 异常类型”独立计数的自动恢复熔断保护。每类异常默认最多连续尝试 `3` 次，
  可在 Settings 中输入 `1...20` 或关闭限制持续尝试；计数跨 App 重启保留，并在任务正常完成后
  自动清零。
- 自动恢复记录新增“已熔断”状态和当前熔断列表。达到上限后停止继续控制 Codex App，用户可按
  任务和异常类型单独解除，不影响其他任务或规则。

### Documentation

- 同步 Subagent `活跃数/总数`、压缩可观测性和当前稳定观察期状态；后续新增功能改为由真实问题
  和用户反馈驱动。

## [0.1.9] - 2026-07-23

### Changed

- 色盲安全状态标识改为新安装和尚未保存该偏好的用户默认开启；已有用户主动保存的关闭选择
  继续保留，不执行强制迁移。Settings 开关、状态颜色、图标映射和状态推导保持不变。

### Fixed

- 修复 Codex 重试耗尽日志使用 `last status: 429` 冒号格式时未被监控的问题。SQLite 白名单
  查询和日志解析器现在同时接受 `status=429`、`status 429` 与 `status: 429`，同类终止异常会
  正确显示红色 `HTTP 429`、覆盖误导性的“刚完成”状态，并进入已启用的自动恢复规则。

## [0.1.8] - 2026-07-22

### Added

- 新增任务`已中断 / Interrupted`状态：rollout 出现明确的
  `turn_aborted(reason=interrupted)` 后，主任务和 Subagent 使用灰色停止状态显示；新的
  `task_started`、`task_complete` 或 final 会按事件时序清除或覆盖旧中断。该状态不推断是否由
  用户点击 STOP，不播放提示音，也不生成自动恢复候选。
- 无人值守自动恢复结束后会安全恢复操作前的原前台 App；只有当前前台仍是本次激活的同一 Codex
  进程时才执行。如果用户期间切换到第三个 App，或原 App 已退出、是 Codex、身份不可用，则保持
  当前焦点。Debug 手工发送和双击打开任务的前台行为不变。

### Fixed

- Subagent 展开行优先显示 `agent_path` 中的表意任务名，例如将
  `/root/fix_external_sync` 显示为 `Fix external sync`；旧任务缺少该字段时继续回退到 Agent
  nickname。表意名称获得更高布局优先级，窄窗口下不再被重复的长任务标题压缩到不可见。
- 修复真实 STOP 事件使用数值型 `completed_at` 时被解析器忽略、任务继续误显示为运行中的问题；
  无法解析的可选完成时间现在回退到事件顶层时间。真实 UI 复验已确认任务会显示为灰色
  `已中断 / Interrupted`。
- 调整任务排序优先级，正在执行的任务现在排在已中断任务之前；错误、需要操作和服务异常仍保持
  最高优先级。

## [0.1.7] - 2026-07-22

### Added

- 主任务的 Subagent 标识由历史总数升级为“活跃数/直接 Subagent 总数”，例如 `2/27`；活跃数
  根据近期 rollout 状态推导，归档主任务不会计入活跃数量，展开与刷新行为保持不变。

### Fixed

- 自动恢复改为通过真实键盘事件向 Codex `ProseMirror` 输入提示词，并使用 Return 提交，解决
  直接设置 `AXValue` 或调用发送按钮 `AXPress` 只改变可见内容、却没有创建新 turn 的问题。
  发送前仍要求目标任务身份唯一、输入框无草稿且发送按钮结构唯一；失败清理同样使用真实键盘
  事件。实机验证已确认目标 rollout 新增匹配的 `user_message`、`task_started` 和
  `task_complete`。

## [0.1.6] - 2026-07-22

### Added

- 主任务 info 详情现在显示当前生效的模型和推理强度；SQLite 字段缺失时回退 rollout
  最新有效 `turn_context`，主列表保持原有紧凑宽度。

## [0.1.5] - 2026-07-22

### Added

- 新增连接中断终止状态与自动恢复规则：同一 turn 只有在重新连接达到 `5/5` 且随后出现精确
  最终断流错误时，才显示红色“服务失败 · 连接中断 · 重试 5/5”并生成一次恢复候选；仅看到
  `5/5` 时仍保持黄色重试状态，不与 Codex 最后一次内部重试并发。规则默认开启，但自动恢复
  总开关仍默认关闭，并继续要求用户授予 macOS Accessibility 权限。
- 新增默认关闭的色盲安全状态标识：在固定状态槽位内为七种任务状态使用不同 SF Symbol，
  同时保留语义颜色和本地化状态文字；主任务与 Subagent 即时响应 Settings 开关，不改变标题、
  Token 和持续时间列宽。
- 新增项目自有 Homebrew Tap，可通过
  `brew install --cask ExDevilLee/tap/threadbeacon` 安装技术预览版；Cask 固定校验 GitHub
  Release 的版本和 SHA-256，并通过 CI 验证 style、strict audit、下载及隔离安装／卸载；
  安装后明确提示当前未公证限制和安全的首次打开步骤。

## [0.1.4] - 2026-07-21

### Added

- 新增双击打开 Codex 任务：仅未归档主任务可触发，通过任务 ID deep link 定位并以 rename 标题
  二次确认，同名任务不会按列表位置猜测。该功能需要用户授予 macOS Accessibility 权限；当前
  Codex 输入框有草稿、身份不唯一或其他 Accessibility 操作正在执行时会停止。打开过程不输入、
  不发送消息，Subagent 行和归档任务不触发。

## [0.1.3] - 2026-07-21

### Added

- 新增默认关闭的自动恢复设置：可分别配置 HTTP 400、HTTP 429、HTTP 503、其他终止型 HTTP
  错误和模型容量异常的启用状态与提示词；HTTP 503 默认关闭，活跃重试不会触发恢复。
- 自动恢复只通过用户明确授权的 macOS Accessibility 控制 Codex App 输入框，不使用不可见的
  外部 `codex exec resume`；日志记录未发送、发送中、已发送和发送失败结果。真实新异常触发后的
  端到端效果继续观察，不影响默认关闭的发布边界。
- 新增只读 `AccessibilityProbe`：可按任务 ID 匹配 rename 标题、唯一任务按钮和输入框；只有双确认
  参数才允许切换任务，默认和仅切换模式都不会输入或发送消息。
- 扩展 `AccessibilityProbe` 的受保护注入验证：要求索引标题和 Codex 顶部标题双重唯一，拒绝覆盖
  已有输入，只写入、回读并清空固定提示词，不触发发送或创建新 turn。
- Settings 的“自动恢复”页新增总开关、五类规则、提示词编辑、真实 Accessibility 授权状态、
  用户触发的授权／系统设置入口和恢复记录；不自动申请权限。
- 自动恢复内置提示词跟随 App 语言；用户主动保存的提示词保持原文。旧版配置只在精确匹配历史
  内置文本时迁移为默认来源，语言切换不会覆盖正在编辑但尚未保存的草稿。
- 新增用户触发的 Codex Accessibility 只读诊断：只统计窗口、输入框和访问节点数量，不读取或
  显示任务标题与会话内容，不切换任务、不写输入框。正式 ThreadBeacon 进程已完成授权后实机验证。
- Debug 构建保留用户触发的当前 Codex 输入框验证：只在输入框唯一且没有草稿时短暂写入固定
  提示词，回读后立即清空并再次确认；Release 构建不包含手工诊断、任务 ID 和测试发送入口。
- 新增用户触发的目标任务验证与发送 POC：使用 `codex://threads/<thread-id>` 按 ID 打开任务，
  通过顶部 rename 标题和唯一输入框二次确认；明确确认后发送固定恢复提示，并要求目标 ID 对应
  rollout 出现严格匹配的新消息与 `task_started`。两个同名任务交换列表位置前后均验证仅命中指定 ID。
- 新增目标切换前的输入冲突保护：当前 Codex 输入框存在草稿或输入框数量不唯一时，在 deep link
  前停止；无人值守模式还会在 Codex 保持前台时停止。草稿阻断已完成正式 App 实机验证。

### Documentation

- 补充真实任务现场验证记录：HTTP 400 已确认可被正确关联并显示为红色服务失败状态；验证
  证据脱敏处理，不公开会话 ID、任务标题或日志正文。
- 中英文 README 新增提示音、自动恢复和小屏状态台示意；概念图明确标注为 AI 生成，
  实际界面以真实截图为准。

## [0.1.2] - 2026-07-20

### Added

- 识别白名单结构化日志中的 HTTP 400 Bad Request，将其显示为红色失败状态并沿用服务异常
  提示音；不扫描会话正文或扩大日志 target 范围。

### Fixed

- About 窗口标题现在会随 App 语言即时切换，不再出现英文内容配中文窗口标题。

## [0.1.1] - 2026-07-20

### Added

- 识别 `codex_core::session::turn` 中明确记录的“所选模型容量已满”终止错误，显示红色失败
  状态并沿用服务异常提示音；不读取请求 transport 或会话正文。
- 启动后静默检查最新非 Draft GitHub Release（技术预览阶段包含 prerelease）；发现新版本时
  在主窗口底栏显示更新图标，About 支持手动检查、重试并打开对应下载页。该功能不自动
  下载或安装，失败不影响 Codex 任务监听和数据源健康状态。
- 原生 About 窗口展示 App 图标、运行时版本与构建号、项目说明，以及 GitHub、Releases、
  隐私、License 和外部项目支持入口；支持简体中文和英文。
- 新增中英双语 `SPONSOR.md`，第一版只提供 Star、分享、Issue 和贡献方式，不在 App 内
  嵌入支付渠道、付款二维码或功能解锁。
- 中英文 README 增加 macOS 14+ 系统要求、Release 徽章和 30 秒快速开始。
- 中英文故障排查覆盖首次打开、空列表、状态、提示音、升级、回滚、卸载和安全诊断范围。
- GitHub Bug/Feature Issue Forms、Pull Request 模板和贡献指南，反馈入口明确禁止上传 Codex
  数据文件、会话内容、本机路径或凭据。
- 启用 GitHub 私密漏洞报告，并为仓库添加 Codex、macOS、SwiftUI、开发工具和任务监控
  Topics。
- `v0.1.0` Release notes 增加英文功能摘要、系统要求、预览限制和英文上手入口。

## [0.1.0] - 2026-07-20

### Added

- 原生 macOS 状态窗口，集中展示 Codex Desktop 与 Codex CLI 主任务的红黄绿状态、rename
  后名称、持续时间和运行任务数。
- 会话累计 Token 概览及输入、缓存输入、输出、Reasoning、当前 turn 和缓存率详情。
- 直接 Subagent 数量和行内展开，展示 Agent 别名、状态、最近活动、模型、Reasoning 和
  Token 明细。
- 主任务收藏、仅显示收藏、任务置顶、临时忽略及恢复操作；收藏的归档任务仍可查看。
- 自动监听暂停与恢复、手动刷新，以及 `1 / 2 / 5 / 10 秒`刷新间隔和最大任务数设置。
- 窗口钉在最前面，并记忆窗口所在显示器、位置和尺寸。
- 主任务完成与 HTTP 429/503 服务异常的独立提示音；支持内置声音、自定义本地音频和试听。
- 原生 Settings，支持跟随系统、简体中文和 English，以及 System、Light 和 Dark 主题。
- 本机 Codex 数据源健康状态和不包含任务身份、路径或原始错误的诊断详情。
- 面向 Apple Silicon 和 Intel Mac 的 Universal App 技术预览构建及 SHA-256 校验文件。

### Security

- 以只读方式访问 `~/.codex` 中的 SQLite、session index、rollout 和白名单服务日志，不读取
  会话正文或 reasoning summary，不上传数据，也不请求 Accessibility 权限。
- 429/503 解析仅使用白名单日志 target，不读取完整请求、供应商 URL 或 request ID。

### Known Limitations

- Codex 的本机数据格式不是稳定公开 API，Codex 升级后可能需要适配。
- 授权等待没有可靠的只读数据源，当前不会从正文或静默状态猜测。
- 技术预览包使用 ad-hoc 签名，尚未取得 Developer ID Application 签名或 Apple 公证；
  macOS Gatekeeper 可能要求用户在首次打开时确认来源。
- 登录时启动已经实现，但在当前发布签名条件下不承诺可用。

[Unreleased]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.18...HEAD
[0.1.18]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.17...v0.1.18
[0.1.17]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.15...v0.1.17
[0.1.16]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.15...v0.1.16
[0.1.15]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.14...v0.1.15
[0.1.13]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.12...v0.1.13
[0.1.12]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.11...v0.1.12
[0.1.9]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.8...v0.1.9
[0.1.8]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.7...v0.1.8
[0.1.7]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.6...v0.1.7
[0.1.6]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.5...v0.1.6
[0.1.5]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/ExDevilLee/codex-threadbeacon-macos/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/ExDevilLee/codex-threadbeacon-macos/releases/tag/v0.1.0
