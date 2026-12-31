# 逐帧标注 · iOS

SwiftUI 工具用于从授权录像抽取单帧并标注场景。任务、视频和标注保存在本机。使用 B站片源时，App 请求公开的分 P 元数据和独立视频轨。JSON 通过系统分享菜单由使用者自行存储。

## 在 Xcode 试用

1. 用 Mac 上的 Xcode 16 或更新版本打开 [FrameLabeler.xcodeproj](FrameLabeler.xcodeproj)，选 `FrameLabeler` scheme 和 iOS 17 或更新版模拟器，按 Run。工程没有第三方依赖。
2. 点「打开本地示例」。前四项应分别显示四个不同画面，PTS 为 0、500、1000、1500 毫秒。点截图或「缩放查看原帧」，可以捏合、拖动，或使用放大和缩小按钮。
3. 在首帧填写局号，选择阶段和视角，给棋盘设置归属及可见性，勾选两个叠加层。前进一张再返回，修改一项。停止并重启 App，确认标注和当前位置已恢复。
4. 用后两项复验错误路径。1750 毫秒处没有偏差在 25 毫秒内的帧，2000 毫秒在视频轨范围之外。两项都应清空预览并禁用标注表单，可记录跳过并继续。
5. 点分享按钮，选择「存储到文件」。再次导入导出的 JSON 恢复任务。要在同一安装中独立核对往返，先把导出副本的 `task_id` 改为新值，再导入并绑定同一个原始 MP4。另一台设备可直接导入，随后绑定原始视频。导入同名且内容发生冲突的文件时会提示保留本机任务。

真机使用 Xcode 的 Signing & Capabilities 选择有权限的 Apple 开发团队。若团队不能注册默认 Bundle ID，请设为独有 ID。将已配对的 iPhone 设为运行目标，按系统要求开启开发者模式并信任开发签名，然后 Run。开发安装需要匹配的证书、团队和 provisioning。TestFlight 另需 App Store Connect 权限和上传流程。

## 使用实际片源

- 「新建任务」接受 BV 号、`https://www.bilibili.com/video/BV…?p=2`、`https://b23.tv/…` 短链接。分 P 输入框可覆盖链接值。时间戳为各分 P 范围内的整数毫秒。仅在你有权标注该录像时勾选授权并创建。
- 可用「导入任务 JSON」打开 [授权录像时间戳](Examples/authorized-bilibili-task.json)。按「读取授权 B站视频轨」后才请求片源。示例为神超已授权的 BV1xK2kzwE2a 第 1 分 P，CID 为 44911495424。四个时间点来自既有抽查记录。它们是待取帧位置，实际 PTS 由本次解码填入。原录像和私有截图未随工程分发。
- 公开接口或短链接解析失败、登录或地域限制、缺少独立 AVC 轨时，可以从「绑定本地视频」导入对应分 P 的授权 MP4、MOV 或 M4V。请选择完整原片并确认时间轴一致。已有标注的帧会核对原 PTS、像素尺寸和像素摘要后才重新开放编辑。
- 为本地视频建立新任务时留空链接。可直接选择 [本地示例视频](Examples/local-fixture.mp4) 与 [本地任务 JSON](Examples/local-task.json)。App 会将选中的视频复制到应用容器。B站首次读某分 P 会缓存整条静音视频轨，长录像需要相应网络时间和可用磁盘空间。

## JSON 与逐帧评分

顶层 `schema_version` 为 1。任务输入和导出共用格式。最小输入示例见 [本地任务](Examples/local-task.json)。

| 字段 | 含义 |
| --- | --- |
| `task_id`、`frames[].frame_id` | 任务 ID 与任务内唯一且稳定的帧 ID。 |
| `frames[].source` | 网络片源写 `bvid`、可选 `cid`、`part`。本地片源写 `local_id`、`part`，视频通过系统文件选择器绑定。 |
| `frames[].time_ms` | 分 P 内请求时间，整数毫秒。 |
| `results[frame_id].disposition` | `labeled` 或 `skipped`。无对应键时为未处理。 |
| `results[frame_id].cid` | 可用时记录实际核对过的 CID。离线绑定时保留任务提供的 CID。 |
| `results[frame_id].evidence` | `value / timescale` 为实际 PTS 秒数，乘 1000 得毫秒。另有原帧 `width`、`height` 与解码像素 `pixel_sha256`。标注要求实际 PTS 距请求最多 25 毫秒，跳过解码失败的帧时可无证据。 |
| `results[frame_id].labels` | `match`、`boundary`、`game_state`、`phase`、`view`、`owners`、`visibility`、`overlay_status` 和 `overlays`。 |

评分以 `frame_id` 关联任务和预测，核对来源、分 P 及实际 PTS。场景代码沿用分局数据的 `prep`、`combat`、`own`、`scout`、`post_elimination`、`external_ob` 等。六区键为 `top`、`economy`、`shop`、`board`、`bench`、`sidebar`，对应分局标注的 `owners` 和 `visibility`。新单帧契约中的 HUD 归属在这里对应 `owners.economy`。按字段对照评分，缺失区域键和 `unknown` 都保留为未知，`not_applicable` 表示不适用，`skipped` 排除在标签分母之外。叠加层按集合比较，仅 `overlay_status: known` 且空数组表示确认无叠加；`partial` 表示已列项可确认、其余未核清。局号空字符串表示未知。

## 界面与验证环境

截图是主要证据，入口以系统 Form、Picker、Toggle、ProgressView 和 ShareLink 组织。大字和系统配色由原生控件继承。缩放手势有可见按钮可替代。设计依据见 Apple HIG 的 [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)、[Pickers](https://developer.apple.com/design/human-interface-guidelines/pickers)、[Gestures](https://developer.apple.com/design/human-interface-guidelines/gestures) 与 [Activity views](https://developer.apple.com/design/human-interface-guidelines/activity-views)。

开发环境是 Linux x86_64。这里可用 Swift 和 FFmpeg 运行 `./Verification/verify.sh` 检查语法、共享 JSON 契约往返和本地视频实际时间戳。Xcode 构建、AVFoundation 取帧、iOS 界面和真机安装需要 macOS、Xcode、iOS 17+ SDK/运行时或相应设备。当前环境没有这些组件，也没有可用的 Apple 签名团队、配置描述文件或 TestFlight 渠道。

## GitHub Actions 打包

打开仓库的 **Actions → iOS Frame Labeler**，选择运行记录，在页面底部 **Artifacts** 下载。需登录 GitHub，产物保留 7 天。也可用 `gh run download RUN_ID -n ARTIFACT_NAME` 下载。

- 推送涉及 iOS 工程的分支会运行 `unsigned`。它在 macOS 上构建 iOS 模拟器版本，并归档面向真机的 Release 版本。`FrameLabeler-unsigned-xcarchive` 内含未签名的 `.xcarchive.zip`，供 Xcode 检查。
- 配置签名后，通过 **Run workflow** 选受信任的分支，启用 `signed`。当工作流位于默认分支后，GitHub 才会提供手动入口。成功时下载 `FrameLabeler-ad-hoc-ipa`，解压 GitHub 外层下载包后得到 `FrameLabeler.ipa`。
- 签名环境名为 `ios-signing`。由仓库维护者配置允许的分支和环境审批，再放入环境级变量 `IOS_TEAM_ID`、`IOS_BUNDLE_ID` 与环境级 secrets `IOS_DIST_P12_BASE64`（Apple Distribution 证书及其私钥的 P12，Base64 编码）、`IOS_DIST_P12_PASSWORD`、`IOS_ADHOC_PROFILE_BASE64`（匹配团队、显式 Bundle ID、证书和设备的 Ad Hoc provisioning profile，Base64 编码）。工作流在临时钥匙串签名，使用 Xcode 的 `release-testing` 导出方式。
- IPA 仅可安装到 provisioning profile 已登记的设备，且受证书及描述文件有效期限制。可通过 Apple Configurator 将 IPA 安装到已配对设备。本仓库是公开仓库，已登录的 GitHub 用户可下载公开 Actions artifact。仅在允许公开下载 IPA 的情况下运行签名上传。
