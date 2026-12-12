# App Client 竞品观察与视觉候选

评审稿。研究对象覆盖 Agent 运行、人类审批、协作、任务和文件。公开产品资料用于核对界面和动线，原型中的界面、色值和示例内容是 AgentTeams 的设计提案。 [界面规范](app-client-design.md) · [交互原型](app-client-prototype.html)

## 参考网站与产品

| 来源 | 观察点 | 对 AgentTeams 的影响 |
| --- | --- | --- |
| [Mobbin](https://mobbin.com/) | 设计参考库，可按应用、界面、组件找移动端视觉。适合看同类页面在不同 App 的层级和状态 | 用来对照助手列表、输入器、底部导航、列表到详情和文件预览。完整业务动线用产品官方公开材料复核 |
| [Pttrns](https://www.pttrns.com/) | 按模式收集真实应用界面 | 用于比较选择器、长按菜单、加载与失败反馈的控件层级 |
| [ScreensDesign](https://screensdesign.com/) | 应用流程录屏与可检索界面 | 用于观察从登录到首个会话的顺序、返回路径和过渡。Agent 审批与工具执行以公开产品演示为依据 |
| [Codex 手机端公开演示](https://www.youtube.com/watch?v=tk9qrk5G4RQ) · [Codex 产品说明](https://openai.com/index/work-with-codex-from-anywhere/) | 手机用户能接续活跃会话、查看进度和结果、澄清、补充方向、审批。重点是在 Agent 停下来等待人时迅速找到上下文 | 执行过程和工具数据在原会话可展开。审批和 Ask User 直接显示在相关回合。执行中发送补充、独立排队及停止属于输入器的一部分 |
| [Slack 手机导航设计](https://slack.com/blog/productivity/simpler-more-organized-slack-mobile-app) · [Slack 手机端入口配置](https://slack.com/help/articles/29788684062739-Customize-the-Slack-mobile-app/) | 底栏提供主要目的地，未读与提及快速可见。频道、私聊、话题语义明确，也提供显式入口替代手势 | 「助手」承载私聊，「我的团队」按团队承载群聊和任务房间。用团队名和任务标题，未读、提及、待确认各有可辨状态，提醒跳转原消息 |
| [Linear 手机端改版](https://linear.app/changelog/2025-10-16-mobile-app-redesign) · [Linear 界面设计复盘](https://linear.app/now/behind-the-latest-design-refresh) | iOS 与 Android 共用一套视觉，为常用动线保留底栏。导航弱化，任务内容、动作和状态先进入视线。减少重复边框和高饱和图标 | 工作台先见任务状态和下一步，详情再展示拓扑、事件及 Trace。Mac 侧栏弱化视觉权重，手机列表和详情先后呈现，回退恢复上一个列表状态 |
| [Notion 手机工作区](https://www.notion.com/help/workspaces-on-mobile) · [手机与桌面差异](https://www.notion.com/help/notion-for-mobile) | 团队区、私人区和嵌套内容延续桌面层级。手机折叠为单列，并用可见按钮替代悬浮才可见的操作 | 「我的文件」区分个人与团队。路径和当前位置清楚可见，手机点行下钻，宽屏可同屏显示树和预览 |
| [Notion Agents](https://www.notion.com/help/notion-ai-app-for-ios) · [移动端 Custom Agents](https://www.notion.com/help/mobile-custom-agents) | 专用 Agent 入口结合会话历史、附件和听写。通知回到原对话继续处理 | 手机优先让用户选对助手、继续最近任务、添加附件和录入语音。更完整的工具状态、审批回执与任务关联由 AgentTeams 的交互卡承载 |
| [Claude Artifacts](https://support.claude.com/en/articles/17153992-what-are-artifacts-and-how-do-i-use-them) | 交付对象从对话进入，宽屏能在会话旁浏览，同一产物也有集中入口 | 一张交付卡可打开同一文件对象，任务节点、工作台产物和会话保持来源可见。手机使用独立预览，Mac 可保留会话或任务上下文 |
| [Apple Tab Bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars) · [Android 自适应导航](https://developer.android.com/design/ui/mobile/guides/layout-and-content/layout-and-nav-patterns) | 紧凑宽度少量主要目的地，宽屏可换为侧栏或导航轨。主要导航和当前页面操作分层 | Android/iOS 紧凑宽度固定三入口，Mac 采用可折叠侧栏和列表／详情。避免自定义手势成为唯一入口 |
| [Atlassian 色彩规范](https://atlassian.design/foundations/color/) · [Linear 主题方法](https://linear.app/now/behind-the-latest-design-refresh) | 中性色承载大部分内容，主题点色和状态语义分别定义；对比应在真实场景里看 | 用同一聊天和任务场景试三组色。在三组里，待审批始终用琥珀提示、失败用红色，并保留可读标签与图标 |

## 采用的动线

| 入口 | 走法 | 需要同时看到的信息 |
| --- | --- | --- |
| 助手发起 | 助手列表 → 会话 → 发送目标 → 首段回复 → 展开步骤 → 进度卡 | 谁在执行、刚做了什么、现在要不要我介入 |
| 介入当前轮 | 运行状态 → 补充／排队／停止 → 对应的确认与结果 | 对象、作用轮次、是否已提交、是否真正生效 |
| 处理待办 | 提醒或群会话 → 原提问／审批 → 参数与范围 → 决策 → 回执 | 谁请求、要做什么、后果和回执。多条请求独立显示 |
| 回看任务 | 工作台 → 状态组或项目 → 任务详情 → 拓扑节点／事件 → 原房间 | 状态、负责人、进度、当前节点、下一步、产物 |
| 找和存交付 | 会话交付卡／节点产物／工作台产物 → 文件预览 → 保存或下载 → 我的文件 | 文件类型、任务和团队来源、目录以及目标文件区权限 |

## 默认配色与早期对照方案

Android、iOS 和 macOS 默认沿用 Dashboard 的黄绿色主按钮。白色和深石墨色承载长会话，按钮在两种外观下都保持同一组颜色。具体取值和交互状态见 [视觉规范](app-client-design.md#视觉规范)。原型保留前三版方便同屏对照，客户端无需提供这三套主题选择器。

| 方案 | 浅色背景／正文／主操作／选中 | 暗色背景／正文／主操作／选中 | 适合什么场景 |
| --- | --- | --- | --- |
| **Dashboard · 默认** | `#FFFFFF` / `#22252A` / `#DAEE7B` / `#ECEEF1` | `#1B1D22` / `#EEEFF3` / `#DAEE7B` / `#2D3037` | 延续 Dashboard 的操作习惯。审批、发送和保存使用黄绿色，导航和正文保持中性 |
| A · 雾蓝白 | `#F4F6FA` / `#182235` / `#274FCB` / `#E8EEFF` | `#171C27` / `#EDF1FA` / `#AFC2FF` / `#2B3654` | 白色主内容、蓝灰侧栏、钴蓝主按钮。任务、交付和审批同时出现时，主操作容易扫到 |
| **B · 暖白紫** | `#F8F5F2` / `#292435` / `#6746B7` / `#EEE7FA` | `#211C28` / `#F2ECF7` / `#CEB6FF` / `#39304E` | 温和纸白、灰紫文字、少量紫色点缀。偏对话和文档阅读，减少工具页的冷硬感 |
| **C · 石墨陶橙** | `#F5F5F4` / `#232326` / `#A54128` / `#F9E7E0` | `#202022` / `#F5F1EF` / `#FFB59D` / `#48322E` | 中性灰层级配陶橙强调。辨识度较强。陶橙集中于发送和选中，审批继续使用琥珀底及文字，停止与错误使用红色和图标 |

评审时在「助手 → 支持团队助手」比较空草稿和有内容时的主操作，再去「工作台 → 任务看板 → 任务详情 → 产物」看进度、选中态和保存按钮。切换 Mac 深色检查分栏和焦点。
