# OmniFocus Insights

原生 macOS 统计窗口：打开即只读 OmniFocus，并显示最底层工作项目的完成量、逾期情况与真实完成频率。

源代码：[qianbod/OmniFocusInsights](https://github.com/qianbod/OmniFocusInsights)

## 安装

1. 将 `OmniFocus Insights.app` 拖到“应用程序”。首次启动时按 macOS 提示允许其控制 OmniFocus。
2. 双击 `Plugins/统计面板.omnifocusjs`，在 OmniFocus 中安装插件。
3. 在 OmniFocus 的“自定义工具栏”中加入“统计面板”。

之后在 OmniFocus 工具栏点击“统计面板”即可打开并快速同步应用。也可在应用中按 `Command-R` 快速同步，按 `Option-Command-R` 执行完整重新索引。

## 同步方式

- 首次使用：完整读取 OmniFocus，建立本地只读历史快照。
- 日常打开：先显示缓存，再同步未完成事项和近 12 个月的完成记录，并合并到历史快照；不会影响历史周、月、年的复盘。
- 完整重新索引：右键窗口右上角的刷新图标，或按 `Option-Command-R`。建议在大量调整旧事项、整理 Dropped 事项，或怀疑历史统计异常时使用。
- 同步失败：保留现有缓存，窗口会提示原因并提供“重试”。

## 发布同步规则

每次发布新 App 版本时，必须同步更新 `Plugins/统计面板.omnifocusjs` 的 `version` 与 `description`，并一并交付；入口 URL 保持为 `omnifocus-insights://open`。发布包固定命名为 `OmniFocus Insights.app`，不在文件夹名附加版本号；内部版本号仍正常递增，便于直接拖入“应用程序”替换旧版。

## 隐私与范围

数据只用于本机计算，不写入 OmniFocus、不上传网络。为加快打开速度，应用会在 `Application Support/OmniFocusInsights/snapshot.json` 保存只读快照；On Hold 与 Dropped 项目不参与统计，Inbox 单独显示待整理数量。

## 开发与验证

```zsh
swift test --filter MetricsTests
./Scripts/package.sh
```

要求：Intel 或 Apple Silicon Mac、macOS 14+、OmniFocus for Mac Pro。
