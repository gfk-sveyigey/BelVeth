# 托管训练运维

由项目 agent 准备数据、部署并触发工作流、检查日志和续训；项目负责人通过对话接收结果。缺少 GitHub 写入或 Actions 权限时报告阻塞，不在聊天中索取密钥。

首轮以 workflow_dispatch 触发 mobile-train.yml，mode=demo、epochs=3、previous_run 留空。成功后用同一模式和该次数字 Run ID 再训练三轮，核对累计六轮与 checkpoint。demo 只验证链路，不衡量棋力。若产物已过期，可从受控备份恢复 data/restore.json 并设置 previous_run=backup。

真实数据模式 annotated 读取已获准使用的 data/pilot.csv，表头为 split,match,gold,cost,free,buy。以完整对局隔离 train 和 validation；每个集合需同时包含已确认买入和未买入的标签。排除未知意图及合成腾位等不适用样例。模型只使用可负担性与可用格位。改动数据后另开实验。

按任务量选择单 job 预算 10/30/60/120/240/360 分钟；提前完成即结束。replay_slots 用真实录像的非图像统计量训练商店槽位分类器，不进入赛事规则相关的策略训练池；报告验证集规模、指标、用时及续训状态。artifact 有保留期限，长期权重另行备份；未经确认不启用付费资源。
