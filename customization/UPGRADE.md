# Vela 定制版上游升级手册

目标：上游 `appshubcc/Bettbox` 发新版后，在独立更新分支合并，按挂接点清单复核定制功能，通过测试后发布。钩子检查不能替代行为测试和真机验证。

## 1. 结构边界（升级时冲突最多的部分）

**纯定制文件（合并上游时基本不冲突，原样保留即可）：**
- `customization/`（版本配置、打包脚本、钩子清单与校验脚本、本文档）
- `lib/features/node_speed_test/`（测速控制器/适配器、机场目录、按组机场多选筛选、测完按网速排序辅助、面板 UI）
- `core/speed_health.go`（手动测速网速样本缓存与融合评分；不含任何自动测速逻辑）
- `test/features/node_speed_test/`（测速与筛选单元测试）
- 图标资源：`android/app/src/main/res/drawable-nodpi/vela_*`、`mipmap-*`、矢量图标、`assets/images/icon*`、`windows/runner/resources/app_icon.ico`

**上游文件中的挂接点（钩子）：**
关键挂接点登记在 `customization/upstream_hooks.json`，由 `node customization/check_upstream_hooks.cjs` 校验。它只验证源码锚点存在，不验证执行次序、任务互斥或自动选路行为。增加挂接点时同时补清单与行为测试；合并上游后不得通过删除清单项目来消除检查失败。

## 2. 升级步骤

1. `git fetch oneday` 拉取自己的定制分支，`git fetch upstream --tags` 拉取原作者仓库（先用 `git remote -v` 核对远端，原作者仓库见 `customization/upstream.json`）。记录本次选定的上游 tag 与完整 commit SHA。
2. 从当前已验证的定制提交创建 `update/<upstreamVersion>-<versionCode>` 分支，再合并选定的上游 tag/commit；不要直接覆盖已发布分支：
   - 冲突集中在 `lib/views/proxies/{list,tab,proxies,card,setting,delay_stability}.dart`、`lib/providers/state.dart`、`lib/enum/enum.dart`、`core/{delay_store,smart_pick,action,constant}.go`、`setup.dart`。
   - 冲突原则：**保留上游新版业务逻辑，把我们极小的挂接点重新插回去**（不要整文件用旧版覆盖上游）。
3. 将实际合入的上游版本和完整 SHA 写入 `customization/upstream.json` 的 `version`、`commit`，仓库/分支同步核对。运行 `node customization/check_upstream_hooks.cjs`，按 `feature` 说明复核缺失锚点；更改后的 API 必须重新验证行为，不能只补相同字符串。
4. **每次发版必须升版本号**（即使只改图标）：
   - 改 `customization/config.json`：保持 `versionSuffix: ""`（应用版本名只显示干净的 `1.20.7`，不带 `custom` 字样），递增 `versionCode`（如 `2027010205`，必须大于上一版）。
   - 运行 `node customization/configure.cjs`（自动同步 `pubspec.yaml` 与 `lib/customization/build_config.dart`）。
5. 本地自查（如有工具链）：`node --test customization/configure.test.cjs`、`dart format`、`flutter analyze`、`flutter test test/features/node_speed_test test/common/custom_update_policy_test.dart`，以及 core 根包/profile/toolbox/修改过的 outboundgroup 测试。本机无工具链时交给云端 CI，未完成的检查必须明确说明。
6. 推送更新分支到 `oneday`，等 Flutter 与 native 检查全部通过；若 CI 输出格式补丁，应用后重新检查。核对测试覆盖实际改动的模块，再合入定制维护分支；不要把编译成功当作运行验证。
7. 打 tag 触发正式打包（会写入同一个 Release）：
   - 安卓 tag：`mod-v<upstreamVersion>-<versionCode>`，例如 `mod-v1.20.7-2027010205`。
   - Windows tag：`mod-win-<upstreamVersion>-<versionCode>`，例如 `mod-win-1.20.7-2027010205`（workflow 会自动解析成 `mod-v...` 同名 Release 上传）。
   - tag 名和安装包文件名都**不带 `custom`**。
   - 只对已通过检查的同一 commit 打 tag，不移动已发布 tag；避免取消尚未完成的检查。
8. 下载前必须核验 Release 每个安装包的 `updated_at` 晚于本轮构建起点、`digest` 与上一版不同，再发给用户覆盖安装。

## 3. 关键设计约束（不要随意破坏）

- 包名 `com.appshub.bettbox.custom`、签名 keystore、Windows AppId 与内部 exe 名 `Bettbox` 保持不变，保证覆盖安装。
- `nodeSpeedTestEnabled` 只控制定制功能，不改变包名、应用名、版本后缀或签名。`updateRepository` 固定指向自己的 Release 仓库，与测速开关独立。
- 当前 `CustomBuild.inAppUpdatesEnabled=false`：定制版不会查询、下载或安装原作者的更新包；手动“检查更新”会说明应到自己的发布页下载，不能声称“已是最新版”。更新地址为 `https://github.com/oneday333/Bettbox/releases`。手动下载前核对提交、versionCode、哈希和原有签名。
- 恢复应用内更新前，必须完成并测试定制 Release/tag 解析、versionCode 比较、Windows Vela 文件名、校验文件、缓存包来源和签名验证；仅改 repository 常量或打开布尔开关不够。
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

## 5. 交接时核对实际状态

- 以远端维护分支 HEAD、`customization/config.json` 和 Actions 实际结果为准，不使用文档中写死的历史构建状态。当前修复版本号为 `1.20.7+2027010209`；只有通过检查并上传后的安装包才能作为可用版本交付。
- 核对 Android 与 Windows tag 指向同一完整提交；发布页存在但包尚未上传、测试尚未完成时，应继续核对并说明当前进度，不移动旧 tag 来复用发布页。
- 真机覆盖安装、VPN/TUN 启停和复杂策略组切换仍需运行验证；CI 只证明运行过的静态检查、自动测试和构建。
