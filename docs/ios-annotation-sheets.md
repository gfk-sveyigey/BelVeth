# 可选标注与 sheet 改版

本次任务是让使用者对照当前截图，以最少的判断记录可确认事实。可选项按用户后续反馈采用「未标 / 不适用 / 不可见 / 可确认」，只有可确认时显示输入，并用弹窗或 sheet 代替层层展开。加载画面的金币、经验属于不适用；适用但被遮挡或看不清才选不可见。

原问题是所有观测套用完整通用表单：金币也要面对归属、区域可见性、数量与备注；主页面从可见信息到常用观测、分类和项目多次展开。改为主页面直接显示分类入口，类别内一行一个状态选择器，可确认后才出现所需输入；简单字段删除冗余输入，位置、数量和图鉴按字段用途出现。每个类别使用同一 sheet 内的 NavigationStack，避免叠加 sheet。

## 布局与系统样式

沿用 SwiftUI Form 的系统分组背景、主/次级文字色及系统强调色，无新增自定义色板或硬编码系统颜色。深色与增加对比度由语义颜色响应；本轮不把截图估算当作精确对比测量。标题和正文使用系统 body，摘要使用 subheadline，细节 footnote；数字显示沿用等宽数字。入口行至少44点，底部和键盘完成沿用已有原生56×44点控件。

紧凑宽度与常规宽度使用相同系统导航和表单：

~~~text
主页面                       弹出的标注 sheet
当前帧截图（固定）           取消    状态信息与按钮    保存
场景与对局  →                当前帧截图（固定，可放大）
棋子标注    →                搜索标注项
状态信息与按钮 →             金币         未标 ▾
装备、物品与战利品 →         血量         可确认 ▾
羁绊与选择 →                 输入血量     [68]
玩家与对手 →                 ……表单可滚动……
……下方可滚动……              键盘出现时缩小截图并保留编辑区
上一帧    完成    下一帧     键盘工具栏：收起键盘 / 完成
~~~

原生 sheet 使用 large detent，优先容纳固定截图与键盘；iPad 由系统采用合适的表单呈现。没有新增装饰性动效。此工具的重点是截图与字段始终同帧、改变状态才出现必要输入；简化后删除的是重复属性与展开层级。

## 已读取的 Apple 指引

本轮按 apple-design 的 improvement 流程，读取11份本地HIG。下列短引文均来自实际已读取的页面，具体布局是本项目取舍：

- accessibility.md › Cognitive：「Keep actions simple and intuitive.」三态与少量必填项降低重复判断。
- layout.md › Visual hierarchy：「Order content by relative importance.」截图固定，当前输入紧随其后。
- typography.md › Supporting Dynamic Type：文字变大时仍保持内容层级，行高随内容增长。
- color.md › System colors：「Avoid hard-coding system color values in your app.」保留语义色。
- designing-for-ios.md › Best practices：使用系统组件与惯用导航。
- sheets.md › Best practices：「Display only one sheet at a time from the main interface.」子步骤在同一导航栈中。
- sheets.md › Anatomy：取消不确认改动；保存写入后回当前帧。
- modality.md › Best practices：每个弹窗聚焦一个相关任务，提供明确退出方式。
- entering-data.md › Best practices：「Dynamically validate field values.」确认后缺读数不能保存；0仍为有效整数。
- pickers.md › Best practices：短列表使用本地菜单选择，无需另开一层选择页。
- text-fields.md › Best practices：按内容选择数字或文字键盘，提示随字段变化。
- toolbars.md › Item groupings：保存、取消与完成保持熟悉位置，底部完成维持纯文字。

## 数据与提交

ObservationInput 是独立于UI的本地输入模型，四种常规选项共享同一状态列表。未标对应没有记录，不制造0或未知真值；不适用存为已有契约的not_applicable，与不可见hidden区分，两者均移除确认读数、数量和图鉴匹配，不要求虚构位置；再次改回可确认时，同一次窗口内的输入可恢复。已有not_applicable直接显示为常规选项，不再仅能保留历史状态。旧empty/unknown等状态原样保留，未触碰的归属、可见性、位置、备注及记录UUID不会因显示简化而丢失，未修改记录的图鉴ID和数量也原样保留。重复位置分别保存，只有已确认或明确空的位置需要位置标识。

sheet修改先停留本地，保存成功才替换本帧草稿；取消不写入。提交核对原帧ID、截图身份和打开时的标注快照，拒绝过期结果。键盘完成将本次输入、当前帧标注和下一帧位置作为一次持久化事务，失败时保留当前窗口输入与旧标注，末帧返回列表。

## 验证状态

本地验证覆盖四态、0与非法输入、加载场景金币/经验的不适用保存/完成/重开/导出、所有可选字段无虚构位置、旧状态与附加信息保留、重复位置、取消隔离、过期帧/快照拒绝和完成事务；原有720p/DNS/下载恢复验证继续执行。用户于2027-01-01要求减少Actions模拟器UI检查耗时，后续默认只执行契约、原生归档和IPA核验，界面由用户试用反馈。已有sheet状态输入、取消、跨帧隔离、重设未标、棋子/物品位置及大字号的UI用例保留为手动选项，不作为默认交付前置条件；未运行时明确登记未运行。原生编译和匹配IPA结果仍需以准确构建登记，不能用旧包作为新增选项的交付。
