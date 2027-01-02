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
   - 安卓 tag：`mod-v<upstreamVersion>-custom<N>`，例如 `mod-v1.20.8-custom8`。
   - Windows tag：`mod-win-<upstreamVersion>-custom<N>`，例如 `mod-win-1.20.8-custom8`（workflow 会自动解析成 `mod-v...` 同名 Release 上传）。
   - 取消分支 push 重复触发的打包 run，只保留 tag 构建。
8. 下载前必须核验 Release 每个安装包的 `updated_at` 晚于本轮构建起点、`digest` 与上一版不同，再发给用户覆盖安装。

## 3. 关键设计约束（不要随意破坏）

- 包名 `com.appshub.bettbox.custom`、签名 keystore、Windows AppId 与内部 exe 名 `Bettbox` 保持不变，保证覆盖安装。
- 3 秒下载测速通过 `SpeedTestTask.finished` 事件驱动打断（不用 40ms 轮询和额外超时拐杖）。
- 健康度融合**只读取用户手动测速结果**：未手动测速的节点 `applySpeedHealth` 原样返回，100% 走原版延迟健康评估；不自动发起任何网速测试。
- 图标/玻璃 UI 不加逐卡 `BackdropFilter`，避免滚动掉帧和额外内存开销。
