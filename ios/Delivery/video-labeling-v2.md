# iOS 视频获取与逐帧标注改版交付

工作起点：2026-12-31，干净工作树 `0973c44`。功能分支 `Aholic/ios-download-labeling-v2`，未回退既有代码，不涉及此前已结束的 DNS 调查。改版功能提交为 `7670e8815b294414d05c7ec7f2872bbb8d6c96da`；2027-01-01 通过标准 Git 核对，远端该功能分支与本地提交一致。下述交付资料修订不改变 App 或 extension 源码。目标无签名 IPA 供用户自行重签，必须同时保留并签名主 App 与实时活动 extension；与功能提交匹配的实包尚待取得。

## Apple design 精简审阅与布局计划

本轮应用 [apple-design 技能](/root/.codex/skills/apple-design/SKILL.md) 的 improvement 流程，审阅对象为原生 SwiftUI 代码。受众是反复核对授权录像、记录可见事实的标注者：获取页的单一任务是准备片源，标注页的单一任务是始终对照当前截图编辑。识别特征是“固定的原帧证据”，不新增与截图竞争的装饰或动画。

旧版的 High 问题是获取/诊断/导出与全部标注字段共用长 Form，截图随内容离屏，已保存结果的重标入口不明显。保留原有原比例图像、系统导航、中文标签、未知值与稀疏标注契约。

已读取技能内 11 份 HIG 正文及 code-audit：

| 依据 | 实施 |
| --- | --- |
| accessibility.md › Vision：“Support larger text sizes.” | 系统字体、语义颜色、按钮以 44 pt 为常规触达目标，状态同时含文字与图标；大字号与键盘场景纳入模拟器验证。 |
| layout.md › Visual hierarchy：“Use progressive disclosure to make layouts cleaner and easier to interact with.” | 场景/阶段/视角优先；棋子、观测、区域及校准折叠；导出留在获取页。 |
| typography.md › Using system fonts：“Consider using the built-in text styles.” | body 17、headline 17 semibold、subheadline 15、footnote 13、caption 12 pt，均为动态系统样式；时间与字节用 monospacedDigit。 |
| color.md › Best practices：“Make sure all your app’s colors work well” | 优先 primary/secondary、system grouped/secondary system background 与原生 tint，适配深浅色和增加对比度；不写死外观。 |
| designing-for-ios.md › Best practices | 使用 NavigationStack 返回和底部常用操作，少量控件服务当前任务。 |
| scroll-views.md › Best practices：“Avoid putting a scroll view inside another scroll view with the same orientation.” | 图片在 Form 外；只有下方 Form 垂直滚动，保持系统滚动行为。 |
| entering-data.md › Best practices：“When possible, offer choices instead of requiring text entry.” | Picker 菜单、稀疏字段选择与可搜索名录；不把推测或未填项变成真值。 |
| progress-indicators.md › Best practices：“When possible, use a determinate progress indicator.” | 直接使用 URLSession 的已写入/预计字节；未知总量显示不确定进度，阶段与错误原位呈现。 |
| live-activities.md › Starting, updating, and ending a Live Activity：“Update a Live Activity only when new content is available.” | 短任务进度、锁屏及 Dynamic Island 四种呈现、过期提示、任务深链；结束时结束活动，重连去重。 |
| undo-and-redo.md › Best practices：“Help people predict the results of undo and redo as much as possible.” | 明确“撤销清空本帧”“恢复本帧已保存标注”“恢复本帧上一版”，只操作该帧。 |
| toolbars.md › Best practices：“Choose items deliberately to avoid overcrowding.” | 底部上一帧/保存/完成/下一帧，低频本帧操作进入菜单；获取操作不进入标注工具栏。 |

紧凑布局与宽布局均保留图片在顶部，按可用高度控制图片占比，宽度不依赖设备型号：

```text
紧凑 / 竖屏                  宽屏 / 横屏
[返回    第 n/m 帧   更多]     [返回        第 n/m 帧        更多]
[    当前帧，原比例      ]     [     当前帧，原比例/受高度约束       ]
[时间                状态]     [时间                            状态]
[场景                  ]     [表单独立滚动，保留编辑高度          ]
[棋子/观测/高级   滚动表单]     [常用字段、渐进展开                  ]
[上一帧 保存 完成 下一帧]     [上一帧       保存 完成        下一帧]
```

颜色预算以 5 个语义角色规划。依用户要求，运行时使用系统动态颜色；以下 HEX 是设计参考快照，并非对模拟器实际混合色的采样或固定覆盖。对比度为参考色对的 WCAG 计算值，辅助文本的实际值仍由系统外观/对比度设置决定。

| 角色 | 浅色参考 / 深色参考 | 参考内容对比度 |
| --- | --- | --- |
| 画布 surface | #F2F2F7 / #000000 | 黑字 18.82:1 / 白字 21:1 |
| 面板 raised surface | #FFFFFF / #1C1C1E | 黑字 21:1 / 白字 17.01:1 |
| 主要内容 content | #000000 / #FFFFFF | 面板上 21:1 / 17.01:1 |
| 辅助内容 secondary | #595959 / #B0B0B5 | 面板上 7.00:1 / 7.88:1（仅设计参考） |
| 操作 accent | #0066CC / #64AAFF | 面板上 5.57:1 / 7.08:1（仅设计参考；运行用系统 tint） |

取舍复核：这套结构以“同一帧证据固定、独立草稿可恢复”为中心，与普通上传表单不同；原生导航和控件承担交互。删去标注页的下载、导出和重复诊断说明，仅将核对所需的 PTS/CID 收进帧信息。没有新增装饰动画，减少动态效果和透明度继续由原生组件响应。

## 模块与持久化契约

- `LabelStore / Workspace` 持有任务、帧位置、正式标注与本帧草稿/上一版。草稿绑定来源、请求时间与实际 PTS/尺寸/像素摘要；保存前核对，和正式结果在同一工作文件内原子写入。v1–v5 的对外 JSON 不增加本机编辑字段。
- `FrameEditorView` 只消费当前帧及其编辑操作，不下载或导出。异步解码沿用 token 防串帧；切帧先清预览再开放新帧编辑。棋子/观测面板同样显示固定截图，可放大。
- `DownloadManager / DownloadLedger` 拥有每个视频/分 P 的单份传输，多个任务只登记消费者。固定后台会话标识，持久化 job/attempt/system task id/CID/候选/文件与真实字节进度。恢复先枚举系统任务，再处理持久化 incoming 文件，不依据当前界面重下。
- `BackgroundTransport` 在串行 delegate 队列把系统临时文件同步移入带首次解锁后保护的持久目录，再返回回调；sidecar 回执可跨进程恢复。恢复校验后复制正式缓存，先提交账本再移除 incoming，避免在提交间隙丢失文件。系统回调结束前等待本轮本地校验和实时活动收尾。
- `DownloadActivities` 只消费进度快照。只在 App 活跃且允许时请求，在现有系统活动中按 job 认领、去重和结束无效项；记住已请求/被移除活动，不因每次进度反复创建。进度更新节流，不编造后台计时或下载百分比。
- `DownloadWidget` 为独立 WidgetKit extension，与主 App 只共享 ActivityAttributes/ContentState 类型，通过 URL 深链回获取任务；不读标注数据库，也不承担传输。

## 后台 URLSession 的验证边界

2026-12-31 已核对 Apple 官方文档：

- [Downloading files in the background](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)：后台传输由独立进程负责；重建同标识会话、保留系统 completion handler；临时文件必须在 download delegate 返回前移走；后台重定向总会跟随。
- [URLSessionTaskDelegate 重定向回调](https://developer.apple.com/documentation/foundation/urlsessiontaskdelegate/urlsession(_:task:willperformhttpredirection:newrequest:completionhandler:))：回调只用于 default/ephemeral，会话换成 background 不能继承同样的逐跳控制。
- [Displaying live data with Live Activities](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)：前台请求，后台可更新/结束，恢复时认领现有活动；活动通常最多 8 小时，不使进程常驻。

因此媒体候选先沿原有前台 BilibiliRedirects 进行 Range GET 直达预检，仅等响应头即取消探测，保留公网 DNS、HTTPS/TLS、身份/登录路径、最多五跳和 API/页面隔离规则；只把直达地址与公共 UA/Referer 交给系统后台下载，禁用 cookies、凭据和缓存。后台返回必须与预检 URL 完全一致，已观测到的重定向计数必须为零，再核对公网 DNS、HTTP、MIME、单条可解码无音频且非保护视频。失败按原候选/单次播放 API 刷新规则回退；TLS/访问等硬错误不会被当成可用媒体。

这里没有声称后台逐跳策略与前台等价：若服务端在预检后改变响应，系统可能已请求后续 HTTPS 目标，App 只能拒收。后台度量缺失时不虚构计数，仍要求最终 URL 一致；绕回同 URL 的不可观测跳转不能仅凭最终 URL 证明不存在。原有 DNS 预检和系统 ATS 保留，没有新增 HTTP 例外。用户可见影响与系统强退/进度刷新边界放在 [README](../README.md#后台下载与实时活动)。

## 公开视频端点兼容性复核

2026-12-31，本机对既有授权片源 BV1MZ2zzZEmz / CID 44905204107 的公开 API 获取候选。upos-hz-mirrorakam.akamaized.net 的 HEAD 为 403、upos-sz-mirrorcosov.bilivideo.com 的 HEAD 为 567；相同地址的 Range GET 均为 206、video/mp4，完整视频页 Referer 与通用公开 Referer 均可用。因此直达探测使用 Range GET 流，仅等响应头后取消，不把 HEAD 拒绝当作下载鉴权失败。这是当前网络/端点的检查，不替代 iOS 后台完整传输实测，不记录签名 URL。

## 验证与交付状态

**代码已经推送；新版实包与完整原生 UI 验收尚未完成。** 这两项状态不能混用。获取页、帧列表、固定截图编辑页、自动草稿、逐帧重标/撤销、实际字节进度、系统后台传输和独立 ActivityKit extension 均已实现。没有新增 DNS 放行策略，也没有用展示样例替代真实下载进度。

本机为 Linux，没有 Xcode；已使用本机现存 Swift 6.1.2 在 `7670e88` 执行 `ios/Verification/verify.sh`，结果成功。覆盖旧契约、共享下载、账本/文件恢复、未知总量、取消/失败后迟到回调、重标前保留正式结果、清空撤销、邻帧隔离及截图身份核对；本次整理复用该结果，不重复跑相同检查。Linux 检查不代表 SwiftUI/ActivityKit 的原生构建或系统锁屏传输实测。

### 已有构建记录

以下来自本机已保存的 Actions 日志、下载清单和真实截图，没有重新访问在线 Actions。

| 提交 / 构建 | 已确认 | 尚未确认 |
| --- | --- | --- |
| `7670e88` / [run 53057369749](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53057369749) | 本地与 Git 远端功能提交一致 | 缺该 run 的完成日志、IPA 与模拟器证据，不能报告成功或失败 |
| `b7b221a` / 1.1 (1.20) / [run 53056848537](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53056848537) | 缓存 checkout 日志核对提交；Xcode 26.6 主 App、Widget 和 UI tests 模拟器编译、arm64 设备归档、打包及原生临时文件落盘/回执/重建/清理验证成功 | UI 步骤在模拟器 `bootstatus` 300 秒超时，尚未执行本轮 UI 断言；IPA 上传日志存在，但本机未保存该实包 |
| `02b1c0e` / 1.1 (1.17) / [run 53055755564](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53055755564) | 实际获取页、固定截图、表单滚动后和最大辅助字号画面；大字号 UI 用例通过 | 切帧身份断言与键盘焦点步骤曾失败，后续已有修订，仍缺成功重跑；Home 截图未见活动，不能宣称 ActivityKit 展示通过 |

`b7b221a` 的[无签名 IPA 下载入口](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53056848537/artifacts/18368276045)由缓存上传日志确认，尚未重新下载复核。相较该构建，`7670e88` 修改的是 DEBUG 活动展示样例、UI 测试、模拟器启动配置和说明，未改变 Release 下载与标注逻辑；构建身份仍不相同，不能把该链接当作 `7670e88` 的实包。已完成帧的稳定 ID 断言及点击前把文字框滚离底部浮动工具栏的修订在 `b7b221a`；`7670e88` 进一步把展示样例与生产活动恢复分开，并明确显示请求结果。

### 已整理的真实界面证据

以下四张原始运行截图均为 **`02b1c0e`，1.1 (1.17)，iPhone 17 Pro**，使用自制无声视频及隔离验证目录。画面没有重新绘制；[来源清单与 SHA-256](evidence-02b1c0e/manifest.json)记录原始附件名称和用例。原始[模拟器证据 artifact](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53055755564/artifacts/18367277494)由本机缓存的上传日志关联。

| 获取视频 | 标注当前帧 |
| --- | --- |
| ![独立获取页](evidence-02b1c0e/01-acquisition.png) | ![截图在表单外的标注页](evidence-02b1c0e/02-annotation.png) |

| 表单滚动后，同一截图仍固定 | 最大辅助字号 |
| --- | --- |
| ![滚动表单后仍显示同一截图](evidence-02b1c0e/03-form-scrolled.png) | ![大字号下截图和可滚动表单](evidence-02b1c0e/09-accessibility-largest-text.png) |

这些图不能证明 `7670e88` 的键盘、横屏、切帧、重标或实际活动展示已经通过。原生后台文件持久化验证手动驱动 URLSession delegate，没有进行系统后台网络传输；锁屏/进程被系统终止后的传输恢复、ActivityKit 生产请求/更新/结束/去重与深链，以及用户重签工具能否保留 extension 仍需具备正确签名的真机验证。

### 本机可交付的旧 IPA

2027-01-01 检查本机现存 5 个 IPA 和一份历史 xcarchive，均为 **1.0 (1)**，只有主 App，没有 WidgetKit extension、实时活动支持键或内嵌构建提交。5 个 IPA 的 ZIP CRC、arm64 Mach-O 和 iOS 平台检查通过，没有签名 load command、`_CodeSignature` 或 provisioning；详细身份见[本机 IPA 检查清单](local-ipa-inspection.json)。这些包均不含本轮独立页面、后台下载及实时活动改版。

保留的较新历史包为本机 `/tmp/bv-dns-frame-ipa.upHRCA/FrameLabeler-UNSIGNED.ipa`，350,322 字节，SHA-256：

```text
9f714ab53bcf6a60ecce98af1b6630cf6c14acf6ecceaf68d0a0deba02684372
```

历史下载记录关联 [run 53038367217](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53038367217) / [artifact 18360820427](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53038367217/artifacts/18360820427)，构建 head 为 `0d011ab30daca248dbc314f9c7b93b88f44fc695`；本轮未重新查询在线状态或可用期限。旧包没有内嵌提交，身份应结合原始下载记录与上述文件摘要核对，不能用同为 1.0 (1) 区分历史包。此包可供用户沿用旧功能并自行重签，不能作为新版验收包，也不能未经签名直接安装。没有把 IPA 推入 Git 或另建 artifact 分支。

### 完成新版核验所缺的外部输入

当前唯一阻碍原生交付闭环的是：**本机缺与功能提交 `7670e88` 对应的原生构建输出文件**。标准 Git 已确认源码推送成功；Git 不读取 Actions artifact。本轮未把 `gh` 登录作为 Git 的先决条件，也未提取 Git 凭据调用 API、改用其他下载服务或重复索要登录。

需要能够访问该运行产物的一方，将 run `53057369749` 的以下文件放入此工作区或本机可读目录：

1. `FrameLabeler-unsigned-ipa` 原始 artifact ZIP，内含 `FrameLabeler-UNSIGNED.ipa`。
2. `FrameLabeler-simulator-evidence` 原始 artifact ZIP，保留 `build.txt`、截图和附件清单。
3. 同一 run 的完成日志 ZIP 或 Xcode 结果，能够核对 checkout 提交、各构建步骤和 UI 用例结果；若未产出 IPA，应提供失败日志以便修复和重建。

取得这些文件后，可离线核对主 App 与 extension 的构建号、`BelVethBuildCommit`、iOS arm64 平台、无签名状态、未混入测试样例，并按日志处理真正的 UI 断言或启动问题。若需重建，可继续用现有功能分支和标准 Git 推送触发既有工作流；无需新增下载渠道。真机签名/设备验证是之后的系统能力验收条件，源码、模拟器或无签名归档不能替代。
