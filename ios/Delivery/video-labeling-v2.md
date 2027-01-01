# iOS 视频获取与逐帧标注改版交付

工作起点：2026-12-31，干净工作树 0973c44。功能分支 Aholic/ios-download-labeling-v2，未回退既有代码，不涉及此前已结束的 DNS 调查；核心改版来自 7670e88，之后按原生测试修订。准确交付身份以最终报告和包内 BelVethBuildCommit 为准。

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

2027-01-01 已正常取得新版完整日志、IPA 和模拟器附件；此前缺日志和实包的交接状态已解除。本轮继续依据原生结果修订，不重做界面、不改 DNS 或公网目标校验。

| 运行 / 提交 | 原生结果 |
| --- | --- |
| [53059373774](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53059373774) / 362c4c8，1.1 (1.22) | App、Widget 和 UI tests 模拟器编译、arm64 归档通过；固定截图/滚动/切帧保存/重标、大字号和活动样例三个用例通过。键盘用例因测试滑过头使文字框离屏失败。 |
| [53101562058](https://github.com/gfk-sveyigey/BelVeth/actions/runs/53101562058) / bc300a0，1.1 (1.23) | 编译、归档和包身份强校验通过；固定截图、切帧重标、大字号、键盘、横屏、深色与输入保存后跨帧返回全部通过。活动样例请求 active，系统容器存在，但抓图时尚未出现内容，立即读取 hierarchy 的断言失败。 |

1.23 的 App 和 DownloadWidget.appex 已下载解包核对：两者均为 iOS arm64、1.1 (1.23)，BelVethBuildCommit 同为 bc300a078c0d91894f1b83b788e09b36d68b01dc，没有代码签名、provisioning 或测试素材。此前 1.22 的自定义提交号实际缺失问题已修正，打包会强制检查主 App 和 extension 的提交号。

本次活动测试修订依据实际截图与 SpringBoard hierarchy：request 返回 active 并不等于独立 WidgetKit 渲染已完成。测试从固定等 5 秒后立即展开/断言，改为等待系统紧凑视图实际出现 25% 进度，再展开并等待展示样例标题。仍要求系统视图的真实内容存在和可见，不以请求成功、空容器或截图方法返回成功代替；新增渲染条件的原生结果随修订提交的构建核对。

下载账本、真实/未知字节进度、系统 task 与持久文件恢复、取消/失败/完成后迟到回调、单帧草稿及旧记录/邻帧隔离的既有验证继续保留。bc300a0 还验证 ActivityKit 的终态结束、去重、孤立活动和用户未允许/已请求/后台不重复请求策略；策略对照不等于系统生命周期实测。

## 获取与操作

最终交付报告提供与准确构建提交匹配的 IPA artifact、构建记录、版本/构建号、SHA-256 与原始界面截图清单。artifact 名为 FrameLabeler-unsigned-ipa，解开外层 ZIP 后得到 FrameLabeler-UNSIGNED.ipa；历史 1.0 (1) 不是本轮改版包。

在获取视频页新建/导入任务，下载授权网络片源或绑定本地视频；观察下载阶段、实际字节和进度，然后进入帧列表。选择单帧后，截图固定在表单上方，点图可放大；常用字段优先，低频内容展开。编辑自动保存为本机草稿，单击纯文字「完成」会保存最新输入并进入下一帧，最后一帧返回列表，键盘打开时同样一次点击；右上角本帧菜单保留「保存本帧」；已完成帧点重标，本帧清空可撤销且旧记录在新保存成功前保留。导出入口留在获取页菜单。

无签名 IPA 需要用户自行重签，不能直接安装。必须同时保留并正确签名 PlugIns/DownloadWidget.appex，处理主 App/extension 的 bundle id 和 provisioning；部分工具可能移除 extension 或不支持对应系统功能。最低 iOS 26；获取页使用与构建信息显示版本、构建号与嵌入提交号。

## 实际证据与仍需真机的边界

模拟器证据使用自制无声视频和隔离工作目录，不删除用户任务或标注。固定截图/表单滚动、键盘、横屏、深色、大字号、保存切帧和一键重标均已有 1.23 实际运行证据；最终交付同时核对修订提交的对应附件。活动画面明确标为展示样例，仅验证系统渲染，不是后台视频传输证明。

系统锁屏传输、系统终止后的唤回与后台事件窗口、真机活动更新/结束/深链以及重签工具对 extension/provisioning 的支持仍需正确签名设备复验。后台 URLSession 承担传输；实时活动负责展示，不维持进程常驻。系统强退、首次解锁、调度和暂留上次进度的边界见 [README](../README.md#后台下载与实时活动)。不因缺少真机而停止交付已编译并核验的可重签试用包。


## 单次完成与网络 720p 修订（2027-01-01）

底部此前的「保存」勾选与「完成」相邻，形成容易误认的组合；键盘工具栏只有收键盘动作，完成又直接返回列表。现改为单一纯文字完成，保留原生 Button、按压反馈、44 点以上热区和可访问说明；键盘上方使用同一动作。先提交文本焦点的最新输入，再以原帧 ID 取得完成事务，将标注及下一位置一次写入；写入失败不发布新状态，保留本帧输入，最后一帧成功才返回列表。重复或滞后动作不能用上一帧 ID 提交邻帧。

B站请求使用公开无凭据 API，原修订先选择尺寸明确且短边至少 720 像素的独立 MP4/AVC 轨。后续的「480p 响应与高清 MP4 修复」补齐公开单文件 MP4 候选，规则和验证见下文；播放 API 的请求 qn 或响应 quality 数字不替代实际尺寸。下载后由 AVFoundation 复核实际媒体尺寸，网络取帧同样核对原始图像尺寸且不设置缩小上限。低清或缺尺寸有明确错误和核对原片/权限或绑定授权高清文件的下一步，不绕过登录、付费或权限。

账本新增可选的实际尺寸及质量规则版本，旧账本可继续读取，未验证旧缓存不会被冒认为高清缓存。重新获取使用新的独立文件名，保留原缓存及任务/标注；既有原图身份校验继续阻止不同画幅的新片直接覆盖旧标签。未验证的旧在途候选会重新解析，后台 URLSession 与 DNS/公网边界继续保留。

新增合成响应与纯事务回归、1280×720 自制无声片媒体/抽帧校验、键盘开关两种状态的一次实际 tap 完成、最后一帧列表、回看两个帧 ID 与已保存值、失败保留输入。77f0b5e 对应 1.25 的原始 dark 截图复审仍为浅色；本次 Debug 隔离测试显式设置并断言 SwiftUI 深色环境，Release 继续跟随系统。准确构建和真实截图以本轮最终本机报告为准，不把测试通过名称当作深色原图证据。

界面约束参考 apple-design 的 buttons.md「Style」、toolbars.md「Actions」、text-fields.md「Best practices」与 virtual-keyboards.md「Mobile (iOS, iPadOS)」：动作明确、标准工具栏、提交输入、键盘上方保持当前任务操作；沿用语义颜色和动态字体，不改变整页布局。


## 480p 响应与高清 MP4 修复（2027-01-01）

用户在 1.27 反馈「当前播放响应最高提供 480p」。本机重新查询两份既有任务 BV1xK2kzwE2a / CID 44911495424 和 BV1MZ2zzZEmz / CID 44905204107 的公开 `x/player/playurl` 元数据：相同 qn=80、fnval=16 的 DASH AVC 最高均为 852×480；fnval=0 则返回 quality=64、format=mp4720、video_codecid=7 和单文件 durl。该事实只证明另一种高清候选存在，不能用响应 quality 数字替代实际文件尺寸或宣称手机已经下载成功。未下载外部音频、没有取得登录凭据、未绕过权限。

本次修复在成功响应缺少合格独立轨时请求同一公开接口的单文件 MP4，保留 HTTPS/公网预检、备用地址、后台下载与真实字节进度。API 访问错误直接返回，不换身份；低质量、未知质量、分段、未知编码与不合格地址不参与下载。下载后先验证实际视频至少 720p，如含音轨则用 AVFoundation passthrough 仅导出原视频轨，保留 preferredTransform 和原始起止时间，复查输出无音轨、相同尺寸和时间轴后再提交缓存。处理取消或失败保留任务、旧缓存和标注，持久化传输回执支持处理重启；「处理并校验」等待系统给 App 执行时间，不以实时活动维持进程。

本地 Swift 6.1.2 契约覆盖 DASH 低清转 MP4、原有高清轨优先、访问错误不改路、低清/缺质量/分段/HTTP/私有地址拒绝、旧缓存兼容等，已通过。新增完全自制的移动图案与静音 AAC 夹具及生成脚本；原生验证对普通、起点偏移、可变帧率的高清 MP4 提取前后比较多点像素摘要与实际 PTS，另确认伪高清低分辨率文件被拒绝。AVFoundation 原生执行与新包身份需核对本次准确 Actions 结果后登记。
