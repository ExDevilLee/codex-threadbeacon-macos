# Codex app-server 集成 POC

## 结论

验证日期：2026-07-17

结论为：**部分可用，但当前不适合作为 ThreadBeacon 的 Desktop 实时状态事件源**。

独立启动的 `codex app-server` 可以从共享状态数据库列出 Codex Desktop 已有任务，
但不能访问 Desktop app-server 实例中已经加载的线程，也没有收到 Desktop 任务的实时
状态、完成、错误或审批事件。因此，现阶段不能据此实现可靠的 `attention`、`warning`
和 `failure` 提示音。

这项结论只否定“独立 app-server 跨实例订阅”路线。后续验证发现，本机
`~/.codex/logs_2.sqlite` 的白名单结构化日志可只读识别 HTTP 400 Bad Request，以及
HTTP 429/503 的自动重试和最终失败，现已作为独立数据源实现；它仍不能识别授权等待。详见
[`service-incident-monitoring.md`](service-incident-monitoring.md)。

这项结论不适用于账户级用量快照。2026-07-30 的新增 POC 已证明：独立 app-server 可以
通过只读的 `account/rateLimits/read` 获得当前 ChatGPT 账户的 Codex 用量桶。因此，
ThreadBeacon 可以把该数据作为**独立的低频底栏信息**，但不能把它误当作 Desktop 任务的
实时状态事件源。

本次验证达到预先设定的停止条件后，没有调用 `thread/resume`、`turn/start`、审批响应
或其他可能改变任务运行时的接口，也没有将错误文本扫描作为替代方案。

## 发送消息最小 POC

当前仓库的 `Tools/AppServerProbe/send-message.mjs` 已提供受保护的最小验证工具：默认只
执行 `thread/resume` Dry Run；只有同时传入 `--send --confirm-send` 才会调用
`turn/start`，并通过 `input: [{ type: "text", text: ... }]` 发送一条消息。

该能力证明的是 Codex CLI 实验性 app-server 协议具备写入接口，不证明它能接入 Codex
Desktop 当前已运行的 app-server。ThreadBeacon 主 App 当前不调用独立 app-server 或
`codex exec resume` 进行自动恢复；外部 CLI 发送仅保留为开发研究 POC，不能把消息注入
并同步到已经运行的 Codex App 进程。要实现可见恢复，需继续验证 Accessibility 方案 A。

## 验证问题与结果

| 验证问题 | 结果 | 判定 |
| --- | --- | --- |
| 独立进程能否获得 Desktop 主任务 ID | 能；`thread/list` 返回的近期 ID 与 SQLite 和当前 Desktop 任务一致 | 可用 |
| 能否获得 Desktop 当前运行状态 | 不能；全部返回 `notLoaded` | 不可用 |
| 能否看到 Desktop 已加载线程 | 不能；`thread/loaded/list` 返回空数组 | 不可用 |
| `thread/read` 能否补足运行状态 | 不能；当前任务仍为 `notLoaded`，且不读取 turns 时 turn 数为 0 | 不可用 |
| 能否收到 Desktop 实时事件 | 不能；30 秒活动窗口内没有线程、turn、错误或审批事件 | 不可用 |
| 是否存在可连接的共享 daemon socket | 不存在；默认 control socket 路径没有文件 | 不可用 |
| 协议是否定义目标事件 | 是；本机生成的 schema 包含完成、错误和多类审批事件 | 协议具备，实例不共享 |

## 环境

- macOS。
- `codex-cli 0.144.1`。
- Codex Desktop 使用其 App bundle 内置的 `codex` 启动 app-server。
- Desktop 启动参数为 app-server 默认 stdio 传输，没有公开 Unix socket 或 WebSocket。
- 本机没有运行受管 app-server daemon，`daemon version` 无法连接默认 control socket。

版本和协议均属于当前机器快照，未来 Codex 版本可能改变结论。

## 证据链

### 1. Desktop app-server 是私有 stdio 子进程

进程检查显示 Codex Desktop 的主进程启动了自己的 app-server 子进程。该进程的
stdin、stdout 和 stderr 是与父进程相连的匿名 Unix FD，没有文件系统 socket 路径可供
ThreadBeacon 连接。

这排除了“ThreadBeacon 直接附加到 Desktop 当前 app-server socket”的路径。

### 2. 协议具备结构化事件

使用当前 CLI 生成 JSON Schema 和 TypeScript bindings 后，确认协议包含：

- `thread/status/changed`
- `turn/completed`
- 带 `threadId`、`turnId`、`willRetry` 和结构化错误信息的 error notification
- 命令执行、文件修改和额外权限 approval request
- 实验性的用户输入 request

协议能力本身成立，但 schema 不代表多个 app-server 进程共享运行时订阅。

### 3. 持久化任务可共享，运行时不可共享

只读探针完成初始化后调用：

```text
thread/list
thread/loaded/list
thread/read(includeTurns=false)
```

结果显示：

- `thread/list` 能列出近期 Desktop 和 CLI 任务，当前 Desktop 主任务位于结果首位。
- 返回任务均为 `notLoaded`。
- `thread/loaded/list` 为空。
- 对当前任务执行 `thread/read` 后，状态仍为 `notLoaded`。

这说明独立进程能够读取共享磁盘数据，但没有加入 Desktop app-server 的内存运行时。

### 4. 真实活动窗口没有跨实例通知

探针持续监听 30 秒。在同一时间窗口内：

- 当前 Desktop 线程的 SQLite `updated_at` 前进，证明任务仍有活动。
- 独立 app-server 只产生自身的配置警告和 remote-control 状态通知。
- 没有收到 `thread/status/changed`、`turn/completed`、error notification、approval
  request 或其他当前 Desktop 线程事件。

这个对照排除了“只要保持独立 app-server 连接，就会自动广播所有 Desktop 事件”的
假设。

## 未执行的高风险实验

没有对当前 Desktop 任务调用 `thread/resume`。协议说明该操作会把线程加载或重新加入
调用方 app-server 的运行时，还可以改变审批路由、Sandbox 和模型配置。它不属于只读
观察，可能造成双实例竞争或改变任务行为。

也没有启动或 bootstrap 受管 daemon。即使创建新的 daemon socket，当前 Desktop 仍在
使用自己的 stdio app-server；除非 Codex Desktop 官方支持切换到同一受管实例，否则它
不能证明现有任务事件会共享。

## 账户用量只读 POC

验证日期：2026-07-30

### 问题与结论

问题：使用 ChatGPT Plus 登录 Codex Desktop 后，ThreadBeacon 能否不依赖界面自动化、
不读取认证 token，在底栏显示“剩余用量”和重置时间？

结论：**可以作为实验性、只读、低频数据源实现。** 当前安装的 Codex CLI app-server
schema 定义了 `account/rateLimits/read` 请求及 `account/rateLimits/updated` 通知；独立进程
完成 JSON-RPC `initialize` 后，以 `params: null` 请求快照，成功返回当前账户的用量数据。

这条路径不需要连接 Desktop 的私有 stdio app-server，也不读取 `~/.codex/auth.json` 中的
token。ThreadBeacon 只负责启动自己的本地 `codex app-server --stdio` 子进程，通过其受控
stdin/stdout 获取结构化响应。

### 本机实测结果

为保护账户隐私，以下仅记录实现所需字段，不记录认证材料、账户标识或完整原始响应：

| 字段 | 2026-07-30 实测 | 用途 |
| --- | --- | --- |
| `planType` | `plus` | 可选地显示套餐；不作为权限判断 |
| `limitId` | `codex` | 锁定 Codex 用量桶 |
| `primary.usedPercent` | `1` | 底栏显示剩余 `99%`，即 `100 - usedPercent` |
| `primary.windowDurationMins` | `10080` | 格式化为“周” |
| `primary.resetsAt` | 2026-08-06 10:57:41 CST | 格式化为下一次重置时间 |
| `credits` | 无可用余额 | 可选的详情字段；不在紧凑底栏默认显示 |

用户截图只证明 Desktop 当前能显示该类用量信息；上表的 JSON-RPC 实测才证明
ThreadBeacon 可以通过独立的只读协议取得同类账户快照。读取时账户仍处于 `plus` 套餐，
截图的 `100%` 与实测的 `99%` 不同是两次读取时点不同，不应用截图覆盖实时结果。

### 建议的最小产品形态

在主窗口底栏中央（任务状态图标与数据源健康图标之间）显示：

```text
状态图标 ｜剩余用量：99%/周/08-06 10:57
```

- 启动时读取一次；随后每 60 秒刷新，并提供一次与现有刷新按钮合并的手动刷新。任务详细更新时间
  收纳到状态图标的悬浮提示和辅助功能标签中。
- 成功时显示“剩余百分比、窗口、重置时间”；失败、未登录、字段缺失或协议不兼容时显示
  `用量不可用`，不显示旧值为当前值。
- 底栏只用于快速判断；信用余额、多个 `limitId` 桶和可兑换 reset credit 若后续需要，放入
  详情 popover，不挤占小屏主信号。

### 实现边界与风险

- app-server 命令在 CLI 中明确标为 experimental；schema 和字段可能随 Codex 升级改变。
- `account/rateLimits/updated` 是独立 app-server 连接上的稀疏更新，当前没有证据证明它能
  广播 Desktop 实例的实时变化；正式实现应以定时 `read` 快照为准，不能只订阅通知。
- 当前返回已支持 `rateLimitsByLimitId`，不能假设永远只有一个桶；优先选择 `codex`，未知桶
  只在详情中呈现。
- 不调用 `account/rateLimitResetCredit/consume`，不触发购买、自动充值、升级或任何账户写操作。
- OpenAI 官方说明 Plus/Pro 的 Codex 用量、可用 credits 和可见字段会随套餐与账户而变；
  因此 UI 只能展示实际响应，不把固定额度写死。

官方产品边界可参见 [Using Codex with your ChatGPT plan](https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan)
及 [Codex rate card](https://help.openai.com/en/articles/20001106-codex-rate-card)。

## 对产品设计的影响

### 可以保留

- 当前 rollout + SQLite 的只读主任务列表。
- 基于 `task_complete` 的可靠 `done` 提示音。
- app-server schema 中的事件分类可继续作为未来数据契约参考。

### 当前不能实现

- 通过独立 app-server 实时识别 Codex Desktop 的授权等待。
- 根据 `willRetry` 区分自动重试和重试耗尽。
- 通过 `turn/completed.failed` 或结构化错误生成可靠失败音。

以上限制针对独立 app-server。ThreadBeacon 当前改由白名单日志证据识别 400/429/503，不把
该实现描述成 app-server 能力，也不据此扩展到授权或其他错误。

### 不采用的回退

- 不扫描会话正文猜测 `400`、`429`、`503` 或授权状态；HTTP 状态只接受白名单 target 中
  明确的结构化日志形状。
- 不让 ThreadBeacon `resume` Desktop 任务来换取订阅。
- 不要求用户把全部 Codex 任务迁移到 ThreadBeacon 自己启动的 app-server。

## 后续选择

推荐暂时关闭 app-server 正式集成路线，等待以下任一条件出现后重新验证：

1. Codex Desktop 提供受支持的共享 daemon、control socket 或只读订阅接口。
2. app-server 增加跨实例只读 runtime status/event API。
3. Codex 提供稳定 hook，能在不读取正文、不接管任务的情况下输出完成、授权和错误事件。

近期产品开发回到低风险的日常使用闭环：任务级置顶、忽略与恢复，以及状态数据源健康
诊断。它们不依赖未公开的跨实例运行时。

## 复现

探针位于 `Tools/AppServerProbe/`，仅输出必要元数据：

```bash
node Tools/AppServerProbe/probe.mjs
node Tools/AppServerProbe/probe.mjs --watch-seconds 30
```

探针不输出任务标题、cwd、消息正文、turn items 或工具参数。

## 来源边界

本次证据来自当前 CLI 自生成 schema、当前机器进程与 FD、SQLite 更新时间和探针输出。
官方 Codex 手册与页面在验证时返回 HTTP 403；官方 Developer Docs MCP 已加入本机配置，
但需要新线程或重启后才能在 Codex App 中暴露，因此本报告没有把未读取的官方网页当作
证据。GitHub raw 同期也不可达，未完成 prior-art 源码交叉检查。
