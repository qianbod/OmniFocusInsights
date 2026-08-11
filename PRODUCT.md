# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users

Rylan 使用 OmniFocus 管理工程项目、设计工作与个人生活；每月复盘时需要快速判断完成成果、项目质量与逾期风险。

## Product Purpose

OmniFocus Insights 是一个本机只读统计窗口。它把 OmniFocus 的项目、完成记录、截止日与重复记录转化为可执行的月度复盘，而不改变原任务系统。

## Positioning

它不是待办清单或通用仪表盘：它以项目为阅读单位，先回答“本月完成了什么、完成得怎样、什么需要处理”，再用项目频率解释节奏。

## Operating Context

用户从 OmniFocus 工具栏打开应用，默认进行本月回顾；可以查看历史周、月、年，并从领域进入项目详情。

## Capabilities and Constraints

- 原生 macOS、Intel Mac、OmniFocus Pro。
- 只读 OmniFocus 数据；不得创建、修改或删除事项。
- 本机持久缓存用于快速打开；不上传数据。
- 领域来自顶层文件夹；项目名称是统计展示单位，内部按项目 ID 区分。
- On Hold 与 Dropped 项目不计入活跃统计。

## Evidence on Hand

真实 OmniFocus 层级包含售前支持、交付项目、设计工作和日常生活等顶层文件夹。当前实现及用户截图位于本项目的 Swift 源码与会话记录中。

## Product Principles

1. 月度结论优先于数据罗列。
2. 项目优先于动作；动作只在解释项目状态时出现。
3. 逾期必须可定位、可行动，而非只作为红色数字。
4. 项目频率描述真实完成节奏，不编造应完成次数。
5. 打开即有答案；慢速同步不应阻塞阅读。

## Accessibility & Inclusion

图表必须有可读数值、文本结论和不依赖颜色的状态标识；支持 macOS 动态字体与键盘操作。
