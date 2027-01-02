# Vela 定制版上游升级手册

目标：上游 `appshubcc/Bettbox` 发新版后，能快速合并、按机器清单补齐钩子、一次通过 CI 打包，不靠人肉找改动。

## 1. 结构边界（升级时冲突最多的部分）

**纯定制文件（合并上游时基本不冲突，原样保留即可）：**
- `customization/`（版本配置、打包脚本、钩子清单与校验脚本、本文档）
- `lib/features/node_speed_test/`（测速控制器/适配器、机场目录、按组机场多选筛选、测完按网速排序辅助、面板 UI）
- `core/speed_health.go`（手动测速网速样本缓存与融合评分；不含任何自动测速逻辑）
- `test/features/node_speed_test/`（测速与筛选单元测试）
- 图标资源：`android/app/src/main/res/drawable-nodpi/vela_*`、`mipmap-*`、矢量图标、`assets/images/icon*`、`windows/runner/resources/app_icon.ico`

**上游文件中的挂接点（钩子）：**
全部登记在 `customization/upstream_hooks.json`，由 `node customization/check_upstream_hooks.cjs` 逐个校验。CI 的 `flutter-check` 已加入此校验，合并上游后如果某个钩子被上游重构挤掉，CI 会在几秒内点名报出 hook id、文件和缺失锚点。

## 2. 升级步骤

1. `git fetch oneday` 并拉取上游新版 tag/commit（上游仓库见 `customization/upstream.json`）。
2. 基于上游新版创建/合并到定制分支 `codex/node-speedtest-maintenance`：
   - 冲突集中在 `lib/views/proxies/{list,tab,proxies,card,setting,delay_stability}.dart`、`lib/providers/state.dart`、`lib/enum/enum.dart`、`core/{delay_store,smart_pick,action,constant}.go`、`setup.dart`。
   - 冲突原则：**保留上游新版业务逻辑，把我们极小的挂接点重新插回去**（不要整文件用旧版覆盖上游）。
3. 运行 `node customization/check_upstream_hooks.cjs`。任何缺失锚点都会给出精确位置和对应功能，按 `customization/upstream_hooks.json` 的 `feature` 说明补齐。
4. **每次发版必须升版本号**（即使只改图标）：
   - 改 `customization/config.json`：保持 `versionSuffix: ""`（应用版本名只显示干净的 `1.20.7`，不带 `custom` 字样），递增 `versionCode`（如 `2027010205`，必须大于上一版）。
   - 运行 `node customization/configure.cjs`（自动同步 `pubspec.yaml` 与 `lib/customization/build_config.dart`）。
5. 本地自查（如有工具链）：`dart format` 与 `flutter analyze`、`flutter test test/features/node_speed_test`。本机无工具链时直接交给云端 CI 验证。
6. 推送分支到 `oneday`，等 `flutter-check`（含 `build_runner`、格式检查、单测、钩子检查）与 `native-check` 全绿；如有 `custom-format.patch` / `custom-go-format.patch` 非空则应用并提交。
7. 打 tag 触发正式打包（会写入同一个 Release）：
   - 安卓 tag：`mod-v<upstreamVersion>-<versionCode>`，例如 `mod-v1.20.7-2027010205`。
   - Windows tag：`mod-win-<upstreamVersion>-<versionCode>`，例如 `mod-win-1.20.7-2027010205`（workflow 会自动解析成 `mod-v...` 同名 Release 上传）。
   - tag 名和安装包文件名都**不带 `custom`**。
   - 取消分支 push 重复触发的打包 run，只保留 tag 构建。
8. 下载前必须核验 Release 每个安装包的 `updated_at` 晚于本轮构建起点、`digest` 与上一版不同，再发给用户覆盖安装。

## 3. 关键设计约束（不要随意破坏）

- 包名 `com.appshub.bettbox.custom`、签名 keystore、Windows AppId 与内部 exe 名 `Bettbox` 保持不变，保证覆盖安装。
- 3 秒下载测速通过 `SpeedTestTask.finished` 事件驱动打断（不用 40ms 轮询和额外超时拐杖）。
- 健康度融合**只读取用户手动测速结果**：未手动测速的节点 `applySpeedHealth` 原样返回，100% 走原版延迟健康评估；不自动发起任何网速测试。
- 图标/玻璃 UI 不加逐卡 `BackdropFilter`，避免滚动掉帧和额外内存开销。

## 4. 云电脑 / 手机端（云上模式）执行说明

在 WorkBuddy「云电脑」（BETA）或手机 App「云上」模式下执行时，运行环境是隔离的 Linux 云端沙箱，**读不到用户 Windows 本机文件**，务必遵守以下规则：

1. **代码来源（不要在提示词或脚本里写 `D:\...` 等本机路径）**：
   - 仓库：`https://github.com/oneday333/Bettbox.git`（public），定制分支：`codex/node-speedtest-maintenance`。
   - 克隆与 remote 约定（手册命令默认远端名为 `oneday`）：
     `git clone -b codex/node-speedtest-maintenance https://github.com/oneday333/Bettbox.git Bettbox && cd Bettbox && git remote rename origin oneday`
   - 上游仓库：`https://github.com/appshubcc/Bettbox.git`（可另加为 `upstream` 或 `origin`）。
2. **Git 提交与推送权限**：
   - 只读操作（clone、调公开 GitHub API 查 Actions/Release）无需凭据；但匿名 API 有每小时 60 次限额，轮询时建议带 token。
   - `git push` 需要用户授权：让用户在云电脑终端配置一个有 `repo` 权限的 GitHub Personal Access Token（`git config --global credential.helper store` 后首次 push 输入），或在支持 gh 的环境中 `gh auth login`。未配置前不要伪造推送成功，明确告诉用户只差 push 授权。
   - 提交前配置 `git config user.name "WorkBuddy Cloud"` 与 `git config user.email "workbuddy@users.noreply.github.com"`（如未配置）。
3. **网络与工具**：
   - 直接访问 `https://api.github.com` 必须带重试（脚本内建议 5 次指数退避）；云电脑没有本机 `127.0.0.1:7890` 代理，**不要写死任何本机代理地址**，直接访问即可。
   - 图标生成优先用 Python `Pillow`（纯代码绘制/缩放 PNG/ICO，不依赖 Edge 浏览器）；必须渲染 SVG 时可用环境内的 Chromium/Playwright，禁止写死 Windows Edge 路径。
4. **构建与交付硬规则（与本机一致）**：
   - 每次交付改动：`versionSuffix` 保持 `""`，`versionCode` 严格递增（比远端最新 `config.json` 和最新 tag 都大），运行 `node customization/configure.cjs`。
   - 推送前必须通过：`node customization/configure.cjs --check`、`node customization/check_upstream_hooks.cjs`、XML/JSON 语法解析检查。
   - 打 tag 推送到远端 `oneday`（用户自己的 `oneday333/Bettbox` 仓库，切勿推到 `appshubcc/Bettbox`）：`mod-v<versionName>-<versionCode>` 和 `mod-win-<versionName>-<versionCode>`，并记录推送时刻 UTC `build_start`。
   - **优先交付 arm64**：只要 Release 中 `Bettbox-<versionName>-android-arm64-v8a.apk` 的 `updated_at >= build_start`，**立刻**把下载链接、大小、SHA-256 发给用户，**不要等 universal APK 或 Windows 包全部完成**；其余包好了再补发。
   - 若分支 `build` 重复打包与 tag `build` 同时运行，取消分支上的重复打包 job 以节省排队时间，但不要取消 `flutter-check` / `native-check`。

## 5. 当前交接锚点（2027-01-02 17:41 写入）

- 最新代码提交（含去启动屏文字/动画、03 火箭全量图标、`versionCode=2027010205`）：`778fbc94c75049324b3d849bff76309a5bec3fd5`（短哈希 `778fbc9`）。
- 正在构建的 tag：`mod-v1.20.7-2027010205` 与 `mod-win-1.20.7-2027010205`（推送时间 UTC `2027-01-02T09:41:06Z`），目标 Release：`mod-v1.20.7-2027010205`。
- 新会话接手时先查该 Release 的 `Bettbox-1.20.7-android-arm64-v8a.apk` 是否已上传，没上传则继续只读监控，上传则直接发链接给用户，不要重复打 tag 重跑构建。
