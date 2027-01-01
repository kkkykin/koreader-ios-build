# KOReader iOS 12 patch/build

从官方 KOReader 和 koreader-base 获取固定版本，应用 iOS 补丁，使用 Xcode 16.4 构建 iOS 12 / arm64 AppSync IPA。

iOS 兼容代码来自 [hezi/koreader-ios](https://github.com/hezi/koreader-ios)，原生依赖的 iOS 移植来自 [hezi/koreader-base-ios](https://github.com/hezi/koreader-base-ios)。本仓库将这些改动整理为补丁和应用壳，并补充 iOS 12 适配。

当前固定官方 **v2026.07.2** 及其对应的 base。版本、提交和移植来源记录在 [sources.lock.json](sources.lock.json)，补丁和新增文件分别位于 `patches/`、`overlay/`。

## 手动构建

1. 在 GitHub **Actions** 中选择 **Build iOS 12 AppSync IPA**。
2. 点击 **Run workflow**，选择分支后运行。
3. 成功后从 [Releases](https://github.com/kkkykin/koreader-ios-build/releases) 下载 IPA 和 `source-manifest.json`。Release 标签格式为 `<上游版本>-ios12-build-<构建编号>`（如 `v2026.07.2-ios12-build-3`）；重跑同一次构建会更新该 Release 的附件。

IPA 构建仅手动触发，不自动追踪上游版本。分支 push/PR 会运行 Linux 补丁验证。构建无需 Apple 签名 secrets，发布使用内置 `GITHUB_TOKEN`，无需额外 secrets。Actions Artifacts 仍保留 IPA 和源码清单 30 天，原生构建缓存保存七天。

## 更新上游

需要升级时，在本仓库修改 `sources.lock.json` 中的 KOReader `version`、`commit`，将 base `commit` 更新为新版本的 `HEAD:base`，并调整不再适用的补丁。通过补丁验证后，手动运行构建并做真机检查。

## 安装与支持范围

IPA 使用 ad-hoc 签名，适用于越狱设备上的 **Filza + AppSync Unified**。目标为 iOS 12.0 及以上、arm64；云目录选择需要 iOS 14。iOS 12 真机兼容性仍需验证。

## 启动日志

每次应用进程启动时，`Documents/koreader-startup.log` 记录本次启动和运行期间的输出，上一份日志保存为 `Documents/koreader-startup.previous.log`，替换更早的备份。从后台回到前台不会轮换日志。日志操作失败时，应用继续启动。

## 许可

保留 KOReader 的 [AGPL-3.0 许可](COPYING)及移植代码中的说明。第三方原生依赖遵循各自许可证。
