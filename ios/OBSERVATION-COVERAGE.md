# 单帧字段覆盖

仅标画面当前可见的证据。界面中的分组均可跳过，可选标签缺失不表示空位、无物品或无提示。「恢复为未标」会移除导出记录。以下键均在对应帧的 `labels` 下；扩展观测通过 `observations[].field` 区分。

| 原契约中的内容 | 界面入口 | 导出字段 |
| --- | --- | --- |
| 场景、对局边界、阶段、视角、模式、录像或观战控件 | 画面场景、对局边界、HUD 与操作控件 | `game_state`、`match`、`boundary`、`phase`、`view`；`game_mode`、`view_control` |
| 本机与被观察玩家、画面分区归属、可见性、完整性、转场与遮挡 | 区域归属与可见性、叠加层、常用和扩展观测 | `owners`、`visibility`、`overlay_status`、`overlays`；`local_player`、`observed_player`、`hud_player`、`region_coverage`、`overlay_instance` |
| HUD 回合、计时、经济、等级经验、血量、人口、连胜与操作控件 | 常用观测 → HUD 与操作控件 | `hud_round`、`hud_countdown`、`hud_gold`、`hud_level`、`hud_xp_current`、`hud_xp_threshold`、`hud_hp`、`hud_population`、`hud_population_cap`、`hud_streak`、`hud_control`、`hud_free_refresh` |
| 棋盘 28 格、备战席 9 格、商店 5 槽；身份、星级、控件、卡面、拖动与详情 | 棋子；扩展观测 → 战斗、规划器与其它 | `units.board`、`units.bench`、`units.shop`；`unit_star`、`unit_detail`、`unit_drag`、`shop_control`、`shop_card_state` |
| 棋子携带、装备栏、散件、消耗品、位置、地面掉落、待领战利品 | 常用观测 → 装备、物品与战利品；扩展观测 → 战斗、规划器与其它 | `unit_item`、`inventory_item`、`consumable`、`ground_drop`、`pending_loot`、`inventory_control`，可附位置、归属、可见性、名录 ID 和数量 |
| 羁绊身份、人数、当前或下一档、激活线索与详情 | 常用观测 → 羁绊与选择 | `trait`、`trait_count`、`trait_tier`、`trait_next`、`trait_detail` |
| 强化、装备、赛季资源、战利品选择，候选槽与面板控件 | 常用观测 → 羁绊与选择；扩展观测 → 战斗、规划器与其它 | `augment_choice`、`equipment_choice`、`season_choice`、`choice_control`、`choice_timer`、`choice_remaining`、`choice_detail`、`season_variant` |
| 选秀环位置、候选棋子与携带装备、领取或可移动线索、完整性 | 常用观测 → 羁绊与选择 | `carousel_unit`、`carousel_item`、`carousel_state`、`carousel_coverage`，计时用 `choice_timer` |
| 右侧玩家、血量、顺序与名次、活跃状态、升级升星、潜在对手与实际交战对手 | 扩展观测 → 右侧玩家与对手 | `sidebar_player`、`sidebar_hp`、`sidebar_rank`、`sidebar_player_state`、`sidebar_coverage`、`sidebar_event`、`sidebar_event_unit`、`sidebar_event_level`、`sidebar_event_star`、`potential_opponent`、`potential_opponent_coverage`、`actual_opponent` |
| 战斗阵营、存活、血量法力线索、实时或战后统计面板及可见行列 | 扩展观测 → 战斗、规划器与其它 | `unit_combat_side`、`unit_health_mana`、`combat_stats_state`、`combat_stats_unit`、`combat_stats_value` |
| 规划器展开、阵容槽与商店标记；终局结果、继续或退出动作 | 扩展观测 → 战斗、规划器与其它 | `planner_state`、`planner_slot`、`planner_shop_mark`、`placement`、`terminal_player_state` |

每条扩展观测独立保存位置、状态和可选归属、可见性。有限但随版本变化的状态可照画面文字记录；复杂面板细项可附同帧描述。该版本没有像素框绘制、标注置信度或结构化全量区域掩码。其它可见、需逐字段评分的属性优先使用相应字段，否则可用 `other_visible` 加位置与画面原文，具体含义由同一批标注的字段约定描述。

## 棋子和装备图鉴

棋子与装备可按中文名或 ID 搜索，也可点选图鉴网格。图标来自 Riot Data Dragon 16.24.1，项目标注补丁为 19.2。App 仅按名录向 Data Dragon 读取静态图标；离线或读取失败时，网格保留可点选的中文名。内置 94 个棋子和 170 个物品条目带官方图标路径；50 个羁绊条目有文字和 ID。强化与未覆盖的赛季资源没有独立图标库，可用可见文字或未知状态。[棋子名录](https://ddragon.leagueoflegends.com/cdn/16.24.1/data/zh_CN/tft-champion.json) · [物品名录](https://ddragon.leagueoflegends.com/cdn/16.24.1/data/zh_CN/tft-item.json) · [羁绊名录](https://ddragon.leagueoflegends.com/cdn/16.24.1/data/zh_CN/tft-trait.json)

选择图鉴条目会保存中文显示名、稳定 ID 和版本，导出不含图标 URL。星级可点选 1 至 4 星，也可记未知。标棋子携带多个装备时，每个装备记录独立槽位，将所属棋子位置统一填为如 `board:1,7`，对应 `units.board["1,7"]`。星级使用同一棋子位置。备战席可用 `bench:3`，对应 `units.bench["3"]`。
