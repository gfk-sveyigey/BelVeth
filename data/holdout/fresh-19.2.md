# 弃徒x 12 月 30 日首局冻结留出

- 回放小能手普通版投稿 BV1MZ2zzZEmz，P1，CID 44905204107。直播标题及分 P 标记为 2026-12-30 09:56，投稿为 11:03:23，均为北京时间（UTC+08:00）。本局约 10:00–10:32，1-1 客户端聊天时钟可读到 10:00。抽查帧未见滚动弹幕，保留主播摄像头、宣传字和游戏内通知。[录像](https://www.bilibili.com/video/BV1MZ2zzZEmz/?p=1) · [公开投稿元数据](https://api.bilibili.com/x/web-interface/view?bvid=BV1MZ2zzZEmz)
- 加载卡片、1-1 下方“虎将杯、弃徒”的小小英雄、己方高亮血量、后续商店与淘汰画面绑定同一玩家。272.697、277.697 秒为加载画面，292.697 秒已进入 1-1。2152.742 秒仍在 5-5 交战，2157.742 秒为处决过场，2166.030 秒己方 −13 血灰屏，约 2168 秒显示第七名，2171.030 秒退出至客户端加载。全在 P1。个别侦察镜头按事件区分。整局按抽样核对。
- 国服常规单人排位。画面为八人独立血量、无双人队伍，退出后可见排位大厅。腾讯官方于 12 月 15 日 21:09:09 发布公告，明确 12 月 16 日 07:00–08:00 不停机上线 19.2。12 月 21 日约 16:30 的国服平衡调整已上线，本局晚于此时点、早于 12 月 31 日约 12:00 的热更。依国服公告与直播时间推定 19.2＋12 月 21 日调整。精确构建号、与国际服 12 月 18 日热修的完整等价性、与知识库购买规则包的构建等价性未知。[19.2 国服上线](https://lol.qq.com/gicp/news/662/37104917.html) · [12 月 21 日调整](https://lol.qq.com/news/detail.shtml?docid=11473013488136685476) · [12 月 31 日热更](https://lol.qq.com/news/detail.shtml?docid=6293188736557680419) · [国际公告](https://teamfighttactics.leagueoflegends.com/en-us/news/game-updates/teamfight-tactics-patch-19-2/)
- 对照来源登记、分 P 抽扫清单、标签及仓库历史。该 BV 仅出现于候选目录，CID 未见开发或验收记录。既有 12 月 29 日神超 BV1Gh2KzuEWq、红莲 BV1SE2TzKEfj 在前一天。12 月 30 日神超 BV1xK2kzwE2a、红莲 BV14P2kzYEr2 分别 14:01 及 14:07 开播，晚于这场排位；对应弹幕版全部排除。该局首次用于留出取证，人工标签仅供冻结评分。公开访问用于本次私有无声核验，来源的独立训练授权未建立。[既有来源登记](../roster/dec29-30-sources.json) · [既有抽扫清单](../../reports/m2/shenchao-dec-scan/parts.json)

## 取帧

向公开播放接口 x/player/playurl 请求 bvid=BV1MZ2zzZEmz、cid=44905204107、qn=64、fnval=0。核查返回 quality=64、format=mp4720。MP4 源编码为 H.264 1280×720。匿名 DASH 的独立视频轨最高 852×480，用于辅助定位及解码 5-5 结算。正式帧来自 MP4 的 720p 编码。

MP4 含音轨。本次仅请求 ftyp 与 moov 的 Range（当次 bytes=0-5450554）及 v:0 视频包各自的精确 Range。每次检查 HTTP 206 和 Content-Range，跳过音频样本区间。源 CDN 临时地址从公开接口现取。按视频索引，从关键帧开始取解码顺序的包，用 avcC 中的 SPS/PPS 与 NAL 长度转成 Annex B。FFmpeg 解码为未缩放的 PNG；PTS 为源视频包的显示时标，取整到毫秒。存储清单和原帧 SHA-256。

标签中 legal_options 为 null 表示未知，空数组表示 scored_actions 内的动作均不可用。有些战斗画面仍显示商店，购买和经验按钮在这些画面中的实际可用性保留未知。confirmed_rule_packs 留空，冻结入口可以报告购买规则包未确认。只有人工核实的 buy 和 xp 进入评分。
