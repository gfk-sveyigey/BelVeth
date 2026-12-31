# 19.2 全名单棋子外观识别候选版（非自动确认）

**对象是事先定位的一枚单位。** 固定 94 个赛季 ID（含名册中的特殊单位；两种阿卡丽不合并）。输出候选排名，不是自动检测器、追踪器或最终棋盘身份。没有校准未知类拒识，因此不将第一名直接写入棋盘状态。

## 训练依据

从 CommunityDragon 的 `tft/19.2/cdragon/models/models.json` 取得固定构建号与 GLB。92 个 ID 与 Set_19 包末名一致；阿狸采用 `DA_Ahri19`，独立乐人萨勒芬妮采用 `DA_SeraphineIndie19`，不混用升级形态。每个 ID 的来源、包名、指纹在[资产索引](../../../data/identity/models-19.2.json)。GLB 是游戏几何与材质，不是网络权重。原件与渲染仅存私有目录。

用 Blender CPU 渲染 94 × 12 个视角，透明边界校验，格雷福斯等带远处辅助几何的单位按可见像素重新取景。每类前 11 个方向各做 9 次缩放、背景及颜色增广，从零训练轻量卷积分类器（9,306 个合成裁图，12 轮；不使用录像测试帧）。预留每类第 12 个方向，改变背景形成每类 4 张合成检验图。同一源模型的不同视角不是独立实战样本。

## 结果与边界

| 检验对象 | 数量 | 分类器第一名正确 | 分类器前五含正确 ID | 四视角模板第一名正确 |
|---|---:|---:|---:|---:|
| 未用于训练的合成角度 | 376 | 333 | 367 | 未测 |
| 真实训练组·场上（诊断） | 22 | 10 | 13 | 4 |
| 真实留出局·己方场上 | 12 | 6 | 11 | 2 |
| 真实留出局·侦察场上（面板核名） | 9 | 3 | 5 | 2 |
| 真实留出局·侦察场上（仅外观复核标签） | 1 | 1 | 1 | 1 |
| 真实留出局·交战中的敌方（面板核名） | 1 | 1 | 1 | 1 |
| 真实留出局·备战席 | 3 | 1 | 1 | 1 |

真值未知的两张不进正确率。留出场上：凯南、赛娜、吉格斯、瑟提、伊莉丝、斯维因首选正确，奎桑提、加里奥和蕾欧娜排第 2，俄洛伊、芸阿娜及侦察纳什男爵排第 3，新视角凯南排第 7。侦察样本努努和威朗普首选正确，但标签由人工比对骑手和坐骑得到，不是面板独立确认；不外推为侦察准确率。训练组中的真实裁图也未用于梯度更新，但作为开发材料，不冒充独立留出。合成按 ID 统计亦加里奥、奎桑提、奥拉夫在各自 4 张预留图上首选全错。

[94 个 ID 的独立覆盖账本](coverage.json) · [逐样本、逐类结果](appearance-audit.json) · [模板基线](replay-ranks.json) · [真实标注与缺口](../identity-v1/report.md)。不把已取得全部资产、模型可输出全部类别或合成检验成绩视为“真实录像全英雄已认准”。

## 本机复现

在仓库根目录，使用 Blender 3.4、Python 3、NumPy、Pillow、CPU PyTorch 1.13；训练复核需先从原片按[样本清单](../../../data/identity/v1.json)复切私有裁图。推理只需已提交的 NPZ、名单和单个目标裁图，无需原片或 Blender。

```sh
python3 -m scripts.train_unit_appearance --crop MY_UNIT_CROP.png
# 重建资产和训练；不提交原片或游戏模型
python3 scripts/fetch_unit_models.py
mkdir -p data/private/unit-views
VIEW_END=12 blender -b -t 2 --python-exit-code 1 -P scripts/render_unit_views.py -- data/private/unit-views data/private/models19/*.glb
python3 -m scripts.train_unit_appearance --train
# 独立的四视角检索对照
python3 scripts/unit_reference_match.py data/private/unit-reference-bank.npz --build-from data/private/unit-views
python3 -m scripts.audit_unit_reference
```

## 洛：跨局清晰样本复核

固定权重在 P2 留出局部分遮挡的洛上排第 18；P1 首局另取无单位重叠、无鼠标覆盖的洛，排第 6（首选卡莎），模板则分别排第 29、第 1。P1 是开发组，不增记留出成绩。该对照说明移除明显遮挡仍不能保证分类器认对；两局画面不同，排名差异不能单独归因于遮挡。
