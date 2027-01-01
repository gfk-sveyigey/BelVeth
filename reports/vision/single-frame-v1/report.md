# 新版单帧识别实测

2026-12-31。本地入口输出 `belveth.frame-observation/1`，以原图证据框、分离的界面和分区、固定五槽九格及未知语义为当前契约。场景和视角覆盖尚未达标。同帧人工核证视角和归属可以单独传入，自动指标未使用这些标签。旧感知、回放回执和策略入口都不参与新版推理。

## 商店实名冻结实测

整局隔离取样来自神超授权录像 BV1xK2kzwE2a P9，CID 44924014315，与开发锚点的 P1/P4/P6 对局不同。该局曾用于旧系统的视觉验收，未参与本版锚点选取、OCR 权重训练或实名门限选择。对现有原生 720p 缓存抽查 P9 30–1100 秒的 **1 局、23 帧**。帧位为 seek 锚点，精确 PTS 未留存，样本非整局密集采集。人工逐槽原图读名，个别看不清的槽不计入实名分母。[冻结代码摘要](frozen.sha256) · [逐槽人工真值](shop-identity-truth.json) · [逐帧结果](shop-identity-results.json)

| 字段 | 分母 | 正确 | 错误 | 拒识 |
| --- | ---: | ---: | ---: | ---: |
| 有牌槽端到端实名 | 63 | 14 | 0 | 49 |
| 商店分区可见性 | 23 | 17 | 0 | 6 |
| 全部槽状态，含不可见槽 | 115 | 79 | 0 | 36 |
| 金币 | 13 | 13 | 0 | 0 |
| 等级 | 13 | 13 | 0 | 0 |
| 经验当前值及阈值 | 13 | 13 | 0 | 0 |
| 经验按钮费用 | 12 | 12 | 0 | 0 |

HUD 分母取 P9 已有独立人工标签与本批帧交集。实名读出精确率 **14/14**，端到端正确率 **14/63（22.2%）**。21 个明确空槽、30 个不可见槽均无实名误报。49 个可评分漏报中，5 个未确认占用，44 个到达 OCR 后因文字读错、低分或唯一名册匹配失败而拒识。不能由小样本外推误报率。视觉颜色辅助卡面和空槽，金额不从颜色或价签读取。实名且规则适用性明确时才推导 cost，历史真实买牌价格核对见[规则库](../../../docs/purchase-rules.md)。

独立分局 A 检查的 9 帧诊断中，首个冻结版本有一个选秀画面误报商店可见，修正要求商店按钮、HUD、回合及槽证据联合成立。该组因此转为诊断回归，不参与上述 P9 实名指标。分局标签、验证工具及原图取证要求见[标注说明](../../../docs/vision-screenshot-labels.md)。

## 定位与画幅

通用 YOLO26s COCO 检查点真实运行一个原生 720p 场景。实际返回类别与原图框，业务入口状态为 `unsupported_classes`，云顶棋子输出为零。专用权重、场上落脚点、九席及已定位棋子实名的精度均无充分样本。完整框标签仅有开发 14、独立留出 5，且无完整备战席分母，未训练定位权重。首次加载与热/冷推理在 [YOLO 时间和框](yolo-smoke.json)，既有外观分类器只输出候选。

在已授权原始 852×480 DASH 轨片段神超 P5 2590 秒取一张无音频视频帧。该片段重新编码但未缩放；新版入口定位 HUD 和商店框，实际 OCR 及字段真值未评分。该组与 720p 非同画面。本轮没有独立原生 1080p 或受控 HUD 缩放样例。[480p 输出](native480.json)

## 复现与耗时

在 Python 3.11 的 Linux CPU 环境安装。PyTorch 2.8.0+cpu、Torchvision 0.23.0+cpu、PaddleOCR 3.4.0、PaddlePaddle 3.2.2、PaddleX 3.4.3、Ultralytics 8.4.269。Paddle 两线程，AMD Ryzen 9 5950X 虚拟 CPU、无 CUDA。

```sh
python -m pip install --index-url https://download.pytorch.org/whl/cpu torch==2.8.0+cpu torchvision==0.23.0+cpu
python -m pip install -r requirements-vision.txt
sha256sum -c reports/vision/single-frame-v1/frozen.sha256
python -m scripts.single_frame_observation IMAGE.png --ocr-model LOCAL_PP_OCR_DIR --yolo-model LOCAL_YOLO26S_PT
python -m scripts.audit_single_frame_observation reports/vision/single-frame-v1/shop-identity-truth.json PRIVATE_FRAMES --ocr-model LOCAL_PP_OCR_DIR --yolo-model LOCAL_YOLO26S_PT
```

官方 PP-OCRv5 Mobile recognition 发布包为 `PP-OCRv5_mobile_rec_infer.tar`，SHA-256 `566b9512b34e34a9f0db54d87b51fa5a0b9ed2cf1ab7e49728cc0b8b5a64f414`。解压后含推理权重及内置字典的 `inference.yml`，其 SHA-256 为 `5dfeb2777f6d0db8177d8128a8acfcf6e6276dc4ac73ea3bf0dc06d6a5e85d8e`。YOLO26s 通用权重来自 Ultralytics assets v8.4.0，SHA-256 `646f8bc3fe0a656803d95c294f7852321748cb29d13466a1af8862e2db384a1b`。两条权重均从显式本地路径加载。[Paddle 模型包](https://paddle-model-ecology.bj.bcebos.com/paddlex/official_inference_model/paddle3.0.0/PP-OCRv5_mobile_rec_infer.tar) · [YOLO26s 权重](https://github.com/ultralytics/assets/releases/download/v8.4.0/yolo26s.pt)

23 帧端到端 P50/P95 约 2230/3890 ms，含解码、缓存摘要校验、阶段门控与通过后最多 9 个 OCR ROI、不含模型初始化。模型联合初始化约 29.98 秒。业务入口加载了通用检测权重并拒绝其类别，端到端耗时未包含专用定位推理。独立通用 YOLO 实跑 6 次，首帧约 1829 ms，余下 5 次 P50/P95 约 300/364 ms。

主要未达项为商店实名低覆盖、阶段与自动所有者、布局与遮挡、九席及场上实名、特殊界面和 HUD 缩放。优先独立检查 44 个 OCR/名册漏报的字形完整性和词表匹配再取新留出局，期间保持证据约束。其他单帧领域可并行补独立原图与真值。多帧、回执及策略保持暂停。

## 第二轮实名和分区集成

P9 首轮的 44 个入 OCR 漏报中，多条出现首字丢失，开发组同一原图对照也复现，例如凯南读成“南”、韦鲁斯读成“鲁斯”。将名称 ROI 左边界从卡左缘内移 9 像素改为内移 1 像素，限定在名称带，保持原置信门限和唯一名册对齐。另接入场景组的独立面板、选秀与返回控件门控、观看模式证据和 HUD 组的血量徽记与白笔画 OCR。观看模式与玩家实名归属独立，血量数字归属需要同帧审核证据绑定。

修复后冻结于不同的神超 P7 晚局，CID 44921785194，2180–3220 秒 17 张原生 720p 锚点。该局未参与本轮开发及阈值选择，旧系统曾做经验策略验收。逐槽人工从卡面核对，共 42 个已知有牌槽，**28 正确、0 错认、14 拒识**，精确率 **28/28**。13 个明确空槽、30 个不可见或不适用槽均无实名误报。三张可见商店帧门控拒绝，合计漏 13 个名字；另一槽在可见商店中未确认占用。第一轮与第二轮来自不同对局，比例仅表示各自覆盖。选秀误开回归在弃徒 665.917 秒判为不适用；A 原 9 帧对照中商店可见性 6 正确、0 错判、3 拒识，自动视角 3 正确、0 错认、4 拒识。[独立逐槽标签](shop-identity-v2-truth.json) · [新版逐例输出](shop-identity-v2-results.json) · [选秀与归属回归](scene-regression.json)

第二轮 CPU 批次以实际通过门控的 HUD 与商店名称裁图一起推理。独立看到 42 个名字中仍有 14 个不可用，核心整改为三帧商店可见门控及单槽占用证据，通过新留出验证后才可处理下一阶段。OCR 线报告 P7–P9 39/52、弃徒 5/7 的高亮血量读取覆盖，归属绑定另证，有符号血量、外部观战和未识别布局仍欠覆盖。[血量分项证据](../../vision-ocr/hp-frozen-v2.md) · [观看模式报告](../../../docs/vision-view-probe.md)

定位 v3 已登记开发/留出场上 35/9、备战席 12/14，另增 1 个崔斯特核名。定位模型仍未训练。[分局定位标注](../unit-localization-v3.md)

复验第二轮时将命令清单参数改为 `reports/vision/single-frame-v1/shop-identity-v2-truth.json`。第一轮代码摘要另存 `identity-v1-frozen.sha256`，当前 `frozen.sha256` 对应第二轮。历史输出保留，当前字段状态以新版入口为准。

第二轮 17 帧的冷载入 21.29 秒，端到端 P50/P95 为 899/4246 ms。商店可见性 13/17 正确、4 拒识，槽状态 64/85 正确、21 拒识。138 项回归测试通过，包含两套本地私有开发缓存。

三帧可见商店拒识均定位到 P7 2545、2600、2660 秒的左经济栏锚点。其距离分别为 29.73、28.27、29.15，高于冻结门限 28；右经济栏及商店控制区通过。保留该留出结果，用其他开发局补充布局与局部遮挡证据后，再用另一场对局复验。
