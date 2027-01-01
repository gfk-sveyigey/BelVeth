# Windows 本机识别实验

本分支 Aholic/windows-recognition-training 汇总当前识别代码，适合迁移到 Windows 本机继续实验。包含单帧结构化入口、PP-OCRv5 Mobile 数值和名称读取、场景与视角锚点、YOLO26 定位适配器、94 类棋子外观分类训练、开发与留出标签以及逐帧评估脚本。

当前可以做本地图片推理、复验已有样本和运行既有外观分类训练。YOLO 路径目前是定位适配器和标签校验，尚未交付 TFT 专用检测权重或一键检测器训练流水线。没有 Windows 实机、CUDA 或实时游戏采集验收记录。训练前先按下面的检查确认本机环境及素材齐备。

## 拉取代码

首次拉取，在 PowerShell 中运行：

~~~powershell
git clone --branch Aholic/windows-recognition-training --single-branch https://github.com/gfk-sveyigey/BelVeth.git
Set-Location BelVeth
~~~

已有仓库时先保留本机改动，再运行：

~~~powershell
git fetch origin Aholic/windows-recognition-training
git switch Aholic/windows-recognition-training
git pull --ff-only origin Aholic/windows-recognition-training
~~~

## 建立环境

使用 64 位 Python 3.11。以下使用虚拟环境解释器的完整相对路径，无需修改 PowerShell 脚本执行策略。UTF-8 设置使中文名册和 JSON 输出在 Windows 下保持一致。代码中的主要识别入口也明确用 UTF-8 读标签。

~~~powershell
py -3.11 -m venv .venv-vision
$env:PYTHONUTF8 = "1"
$env:PYTHONIOENCODING = "utf-8"
& .\.venv-vision\Scripts\python.exe -m pip install --upgrade pip
& .\.venv-vision\Scripts\python.exe -m pip install torch==2.8.0 torchvision==0.23.0 --index-url https://download.pytorch.org/whl/cpu
& .\.venv-vision\Scripts\python.exe -m pip install -r requirements-vision.txt
& .\.venv-vision\Scripts\python.exe -m pip check
~~~

这组依赖来自现有 Linux CPU 实跑环境，完整版本固定在 [requirements-vision.txt](../requirements-vision.txt)。Windows 安装结果以本机命令为准。此处先用 CPU 复验相同路径；CUDA 需要与本机显卡、驱动相符的 PyTorch 安装，并且当前外观分类训练器本身仍使用 CPU。检查 CUDA 可用不表示该训练器已经使用 GPU。

FFmpeg 仅在读取本地视频、抽帧或重建部分录像样例时需要；ffmpeg -version 应能从当前终端执行。直接识别 PNG 不需要 FFmpeg。

## 先运行检查

从仓库根目录执行，命令不下载录像或模型，也不启动训练：

~~~powershell
& .\.venv-vision\Scripts\python.exe -X utf8 -m unittest discover -s tests
& .\.venv-vision\Scripts\python.exe -X utf8 -m scripts.single_frame_observation --help
& .\.venv-vision\Scripts\python.exe -X utf8 -m scripts.train_unit_appearance --help
~~~

检查中需要私有原图的项目会在没有素材时跳过。跳过表示未验证对应真实帧。项目不以合成用例通过代替实际识别准确率。

## 单帧识别

先用本地原图验证结构化输出，不指定模型时，相应字段明确输出未加载或未知：

~~~powershell
& .\.venv-vision\Scripts\python.exe -X utf8 -m scripts.single_frame_observation "D:\TFT\frames\sample.png" --source local --part 1 --pts-ms 434380
~~~

--pts-ms 是整数毫秒。保留输入原分辨率和截图布局；已有锚点以原生 1280×720 为主要验证范围，其他尺寸和 UI 缩放的字段可能拒识。

数字与商店名称 OCR 需要本机 PP-OCRv5 Mobile recognition 模型目录，包含 inference.json、inference.pdiparams 和相应配置。目录通过参数显式提供：

~~~powershell
& .\.venv-vision\Scripts\python.exe -X utf8 -m scripts.single_frame_observation "D:\TFT\frames\sample.png" --ocr-model "D:\TFT\models\PP-OCRv5_mobile_rec"
~~~

YOLO 使用 --yolo-model D:\TFT\models\best.pt，权重必须符合 board_unit、bench_unit 两个业务类的契约。通用 COCO 权重不会被当作已经训练好的云顶棋子定位器。已定位棋子的外观模型只返回身份候选；完整棋盘身份识别仍未验收。

## 训练与标签入口

| 用途 | 当前入口 | 需要的本机输入 |
| --- | --- | --- |
| 94 类棋子外观分类训练 | python -X utf8 -m scripts.train_unit_appearance --train | data/private/unit-views/ 下各英雄 ID 的 0 至 11 号视图 PNG；训练后真实帧评估还需要 data/identity/v1.json 对应的 data/private/identity-v1/ 下按 split 分目录的裁图 |
| 新外观图候选推理 | python -X utf8 -m scripts.train_unit_appearance --crop D:\TFT\unit.png | 已裁好的单个棋子图片；仓库包含既有 appearance-cpu.npz |
| 重建单帧像素锚点 | python -X utf8 -m scripts.build_single_frame_anchors data/vision/development-v1.json D:\TFT\frames | 与开发标签文件名和 SHA256 一致的原图，输出为 JSON 标准输出 |
| 校验棋子框与落脚点 | python -X utf8 -m scripts.verify_unit_localization_labels --manifest data/vision/unit-localization-v4.json --frames D:\TFT\frames | 对应原图，检查框、位置、哈希、按局划分和完整性 |
| 单帧逐字段评分 | python -X utf8 -m scripts.audit_single_frame_observation data/vision/holdout-v1.json D:\TFT\frames --ocr-model D:\TFT\models\PP-OCRv5_mobile_rec | 留出原图和显式本机 OCR 模型 |

表中 python 指上述虚拟环境的解释器。外观训练固定种子 192、12 轮、CPU；它用渲染视图训练，真实裁图作报告核验，不能直接接收一整个游戏窗口或 iOS 导出任务。该命令会写入 reports/m2/unit-reference-v1/ 下的 appearance-cpu.npz 和 appearance-audit.json；新实验应使用独立克隆或先保留旧结果。缺少任一类渲染图或真实评估裁图时无法完整复跑这项训练，仓库不会替你下载这些素材。

data/vision/ 同时保留场景、视角、五槽、九席和棋盘框标签。iOS 的帧标注 JSON 与定位框清单是不同契约，当前没有承诺自动互转。用已有标签扩展训练时，先准备对应原图与转换器；不把未知区域当成负样本，也不将留出局重新并入训练集。

原始录像、截图、模型缓存和新权重放在被忽略的 data/private/ 或仓库外。远端包含代码、文字标签、特征与历史报告；识别输出记录当前帧事实，后续录像时序或游戏操作没有在本次 Windows 交接中验收。详细模块边界与状态见[视觉方案](vision-recognition-design.md)和[单帧里程碑](vision-milestones.md)。

## 此次交接检查

2027-01-01 在 Linux Python 3.11 与锁定依赖环境检查：134 项 unittest 中 132 通过，2 项因缺少私有原图跳过；依赖一致性、Python/JSON 解析、单帧和训练帮助入口通过。自制原图完成结构化输出与整数毫秒身份核对，既有外观权重成功输出候选；本地 PP-OCR 模型完成一次自制图块调用，通用 COCO 检测权重按契约拒作业务检测器。这些启动检查不代表识别准确率或 Windows/CUDA 实测；本次没有启动完整训练。
