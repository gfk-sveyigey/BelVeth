# 逐帧标注 · iOS

SwiftUI 工具用于从授权录像抽取单帧并标注场景。任务、视频和标注保存在本机。使用 B站片源时，App 请求公开的分 P 元数据和独立视频轨。JSON 通过系统分享菜单由使用者自行存储。

## 在 Xcode 试用

1. 用 Xcode 26 打开 [FrameLabeler.xcodeproj](FrameLabeler.xcodeproj)，选 `FrameLabeler` scheme 和 iOS 26 或更新版模拟器，按 Run。
2. 选「导入任务 JSON」，可先用[弃徒x 时间戳任务](Examples/authorized-qitu-task.json)。文件选择器以导入副本模式打开，可取消后重新选择。若 iCloud 或第三方文件未能读取，请确认文件已下载到设备，再点「重试导入」。
3. 授权视频取帧后可点截图缩放，并填写场景或部分棋子标注。前进、返回或重新启动 App 后可继续改标。
4. 点「导出 JSON」并选择存储位置。再次导入文件可恢复结果。要在同一安装中独立核对往返，先把导出副本的 `task_id` 改为新值，再导入并绑定对应原始视频。
5. 从右上角菜单进入「任务列表」。每条任务都有「删除任务」，确认前会显示是否有未导出的本机标注。确认后会移除该任务及专用缓存。其它任务使用的缓存会保留。

真机可用 Xcode 的开发签名安装，最低系统为 iOS 26。

## 使用实际片源

- 「新建任务」接受 BV 号、`https://www.bilibili.com/video/BV…?p=2`、`https://b23.tv/…` 短链接。分 P 输入框可覆盖链接值。时间戳为各分 P 范围内的整数毫秒。仅在你有权标注该录像时勾选授权并创建。
- 可用「导入任务 JSON」打开 [授权录像时间戳](Examples/authorized-bilibili-task.json)。按「读取授权 B站视频轨」后才请求片源。示例为神超已授权的 BV1xK2kzwE2a 第 1 分 P，CID 为 44911495424。四个时间点来自既有抽查记录。它们是待取帧位置，实际 PTS 由本次解码填入。原录像和私有截图未随工程分发。
- 公开接口或短链接解析失败、登录或地域限制、缺少独立 AVC 轨时，可以从「绑定本地视频」导入对应分 P 的授权 MP4、MOV 或 M4V。请选择完整原片并确认时间轴一致。已有标注的帧会核对原 PTS、像素尺寸和像素摘要后才重新开放编辑。
- 当前帧的「本地视频 · P…」显示绑定文件名及分 P。「换绑本地视频」先导入并验证新副本，取消或失败会继续使用原文件。「解绑本地视频」需要确认。换绑或解绑会清除旧预览，任务和历史标签仍可导出。此前已标注的帧必须重新匹配实际 PTS、尺寸及像素摘要才开放编辑。
- 取帧失败时可直接重试。DNS 失败会按主机显示无地址记录、超时、临时故障或非公网地址等原因。单条轨失败后继续尝试其余候选。如果候选用尽，App 会重新请求公开播放信息一次。重定向错误显示 HTTP 状态以及来源和目标主机名。 如果 302 的目标链接使用 HTTP，App 会拦截并尝试播放 API 提供的合格 HTTPS 备用轨。没有可用备用轨时，可导入授权本地视频。
- 为本地视频建立新任务时留空链接。选择你自己的授权视频。App 会把 JSON 或视频复制到应用容器并验证。绑定成功后，视频副本会保留到下次启动。同名文件各自有独立副本；大视频需预留磁盘空间。B站首次读某分 P 会缓存整条静音视频轨，长录像需要相应网络时间和可用磁盘空间。从公开播放 API 返回的独立 AVC 视频轨可重定向到公网 HTTPS 域名，最多五跳，保留系统 TLS 验证与公网 DNS 检查。页面和 API 请求仍遵守单独的站点规则。循环、缺少目标或服务器暂时不可用时可尝试 API 提供的备用轨。登录、验证或不可信目标会停止并显示状态与站点。

## 本地视频时间轴

自动取帧按容器呈现时间请求，核对轨道实际范围。自动容差取约一帧，限定在 25–50 毫秒；帧率未知时用 25 毫秒。若重封装、编辑列表或可变帧率导致更大偏差，可点「人工预览时间」，输入该文件时间轴上的毫秒位置，查看后明确选用。人工选帧不会自动继承不同画面上的已有标签。

版本 5 的 `evidence.selection` 区分自动候选 `nearest` 和 `manual`，`delta_ms` 为实际 PTS 减请求时间，`tolerance_ms` 仅用于自动候选。需要严格同帧的评分应排除人工选帧，并根据实际 PTS 和画面证据选择分母。

## JSON 与逐帧评分

任务仍可导入 `schema_version: 1` 的清单和已有标注。添加棋子标签后，导出至少为版本 2。使用新增的画面场景或边界时，导出至少为版本 3；添加可见信息时升级到版本 4。最小输入示例见[弃徒x 时间戳任务](Examples/authorized-qitu-task.json)。

| 字段 | 含义 |
| --- | --- |
| `task_id`、`frames[].frame_id` | 任务 ID 与任务内唯一且稳定的帧 ID。 |
| `frames[].source` | 网络片源写 `bvid`、可选 `cid`、`part`。本地片源写 `local_id`、`part`，视频通过系统文件选择器绑定。 |
| `frames[].time_ms` | 分 P 内请求时间，整数毫秒。 |
| `results[frame_id].disposition` | `labeled` 或 `skipped`。无对应键时为未处理。 |
| `results[frame_id].cid` | 可用时记录实际核对过的 CID。离线绑定时保留任务提供的 CID。 |
| `results[frame_id].evidence` | `value / timescale` 为实际 PTS 秒数，乘 1000 得毫秒。另有原帧 `width`、`height` 与解码像素 `pixel_sha256`。v1–v4 记录使用旧 25 毫秒约束；v5 另存取帧方式、偏差和自动容差。跳过解码失败的帧时可无证据。 |
| `results[frame_id].labels` | `match`、`boundary`、`game_state`、`phase`、`view`、`owners`、`visibility`、`overlay_status` 和 `overlays`。 |

评分以 `frame_id` 关联任务和预测，核对来源、分 P 及实际 PTS。场景代码沿用分局数据的 `prep`、`combat`、`own`、`scout`、`post_elimination`、`external_ob` 等。六区键为 `top`、`economy`、`shop`、`board`、`bench`、`sidebar`，对应分局标注的 `owners` 和 `visibility`。新单帧契约中的 HUD 归属在这里对应 `owners.economy`。按字段对照评分，缺失区域键和 `unknown` 都保留为未知，`not_applicable` 表示不适用，`skipped` 排除在标签分母之外。叠加层按集合比较，仅 `overlay_status: known` 且空数组表示确认无叠加；`partial` 表示已列项可确认、其余未核清。局号空字符串表示未知。

### 画面场景与对局边界

`game_state` 记录截图中看到的场景，例如大厅、匹配、载入、对局内、赛后结算、转场或其他画面。`boundary` 独立记录开局、局中、结束、局外、不适用或未知。文件首尾不会赋予边界。选秀和淘汰后观战可与对局内同时标注，赛后结算也可以保留边界未知。非对局画面可单独保存场景，阶段和视角可用 `not_applicable`，棋子可留空。旧版值继续可读、可编辑。

### 可选棋子标注

展开「棋子 · 可选」后按位置标记。棋盘明确记录归属，标注画面下侧四行，行从上往下，列从左往右。备战席九格和商店五槽也从左往右。名册支持项目已有的 19.2 补丁，搜索中文名或稳定 ID，同名棋子可用 ID 区分。

版本 2 使用 `results[frame_id].labels.units`。棋盘 `board` 的键为 `"行,列"`，备战席 `bench` 和商店 `shop` 的键为从 1 开始的槽号字符串。标记状态包括 `known`、`empty`、`occupied_unknown`、`hidden`。只有 `known` 有 `champion_id` 和 `patch`。未标注位置不生成键，不纳入真值或负例，费用由下游按适用名册推导。场景标签可独立保存。

### 可见信息 · 可选
[界面到导出字段覆盖表](OBSERVATION-COVERAGE.md)

展开「常用观测」或「扩展观测」后按字段添加。HUD 的读数、棋子携带装备、装备栏、消耗品、地面掉落、待领战利品、羁绊、各类选择、右侧玩家、对手标记、战斗统计和规划器分别记录。多个位置可分别标注。位置可写成可复核的画面坐标或槽位，例如 `board:1,2/item:3`；位置用于对齐，同一数据集宜保持记法一致。

版本 4 在 `labels.observations` 下按条保存 `id`、`field`、`state` 及按需提供的 `position`、`owner`、`visibility`、`name`、`number`、`count`、`note`。从名录选择时另保存 `stable_id` 和 `catalog_version`，可在字段界面搜索名称或 ID。装备与羁绊名录来自 Data Dragon 16.24.1 中文数据，补丁标识沿用项目 19.2。没找到名录项时可保留可见名称或标未知。

未标不会生成记录。明确空、不可见、未知、不适用分别编码为 `empty`、`hidden`、`unknown`、`not_applicable`，不会带有已确认读数；`known` 的整数零仍是可评分读数。评分可按帧 ID、字段类型和位置对齐。该清单只表示单帧中明确标注的项目，不能推定整区已标或把缺项算成负例。

## 界面与验证环境

截图在内容区保持原样。iOS 26 的系统导航、工具条和面板使用原生 Liquid Glass。动态字体与颜色沿用系统，缩放另有可见按钮。[Apple HIG](https://developer.apple.com/design/human-interface-guidelines)

`ios/Verification/verify.sh` 核对 v1 情景标签导入导出、v2 三个区域部分标注与修改、任务删除与选择状态、共享缓存保留及 Xcode 工程引用。弃徒x 的公开 API 返回 P1 CID 44905204107，独立 AVC 视频轨可用 FFmpeg 复核 272697 与 342697 毫秒的 852×480 原帧。Apple 设备上的实际文件供应商、取帧和 VoiceOver 需要设备复验。

## GitHub Actions 打包

任务分支中的 iOS 变更会触发 **iOS Frame Labeler**。工作流使用 macOS 与 Xcode 26 构建模拟器目标，再创建 arm64 真机归档并校验 `Payload/FrameLabeler.app`、可执行文件平台及架构。登录 GitHub 后，在成功运行页面底部的 **Artifacts** 下载 `FrameLabeler-unsigned-ipa`，解开外层下载包得到 `FrameLabeler-UNSIGNED.ipa`。也可用 `gh run download RUN_ID -n FrameLabeler-unsigned-ipa` 下载。产物保留 7 天。

该 IPA 未签名，不能直接安装到 iPhone。安装需要另行使用匹配的签名和 provisioning。本流程不读取签名 secrets。
