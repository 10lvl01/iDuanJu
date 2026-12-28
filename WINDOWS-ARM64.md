# iDuanJu — Windows on ARM64（W737 工作区）

> 上游：[my-name-is-alan/iDuanJu](https://github.com/my-name-is-alan/iDuanJu)  
> 个人 fork：[10lvl01/iDuanJu](https://github.com/10lvl01/iDuanJu)  
> 协议：GPL-3.0；完全免费开源，禁止任何形式的付费分发 / 售卖。

本目录是 W737 工作区的独立项目（独立 `.git`），在 fork 的 `main` 上维护上游源码，并叠加 **Windows ARM64 构建 + 主线自动同步发布** 所需的最小改动。

## 发布物

- 发布页：<https://github.com/10lvl01/iDuanJu/releases>
- 只提供 **Windows 11 ARM64** 安装版与便携版：`iDuanJu-<版本>-windows-arm64-setup.exe`、`iDuanJu-<版本>-windows-arm64.zip`，附 `SHA256SUMS-windows-arm64.txt`。
- 不发布也不替代上游的 IPA / APK / macOS / Windows x64 资产。
- 相对上游的增量构建文件见 `.github/workflows/windows-arm64.yml`、`.github/arm64/`、`desktop/third_party/`、`desktop/scripts/*arm64*` 与 `desktop/pubspec_overrides.yaml`。

## 自动同步与发布

`.github/workflows/windows-arm64.yml` 每小时（cron `17 * * * *`）、`main` 有新推送时和手动 `workflow_dispatch` 时运行：

1. `sync` 作业在 `ubuntu-latest` 抓取上游 `my-name-is-alan/iDuanJu` 的 `main`，若 fork `main` 尚未包含就 `git merge --no-edit` 合入并推送回 fork。上游改动与本地增量不重叠时自动完成；有冲突会让作业显式失败，不产出错误版本。
2. 按上游版本与上游 `main` 提交生成标签 `v<版本>-arm64.<上游短SHA>`；若对应 Release 已存在则跳过构建，保证定时任务幂等。
3. `build` 作业在 GitHub 原生 `windows-11-arm` runner 上构建 Rust `aarch64-pc-windows-msvc` 的 `idj_core.dll` 和 Flutter Windows ARM64 release，校验所有 `.exe/.dll` 的 PE 机器类型为 `0xAA64`（ARM64）以及 `data/app.so` 为 ELF AArch64，再生成 ZIP、Inno Setup 安装包和 SHA-256。
4. 仅当 `main` 上有新标签时，用 `GITHUB_TOKEN` 创建正式 Release（`--latest`）。

首次发布记录：[v1.0.38-arm64.918a8c8](https://github.com/10lvl01/iDuanJu/releases/tag/v1.0.38-arm64.918a8c8)（构建运行 [52342865467](https://github.com/10lvl01/iDuanJu/actions/runs/52342865467)，Release 指向同步后的 fork 提交 `cfe1690`）。同日手动触发运行 [52346373710](https://github.com/10lvl01/iDuanJu/actions/runs/52346373710) 验证幂等：`sync` 成功、`build` 因标签已存在而跳过。

### 自动发布已知语义

- 每个上游 `main` 新提交都会对应一个 Release；同一 `pubspec.yaml` 版本内多次主线提交会得到多个标签（以提交短 SHA 区分）。
- Windows ARM64 客户端在构建时通过 `.github/arm64/apply_arm64_patches.py` 把更新源切到 fork，并只选择带 `arm64/aarch64` 的 Windows 资产，避免下载到上游 x64 安装包。上游的版本比较仍按数字版本号：**同版本号内的新提交会发布 Release，但已安装客户端不会把它提示为“有更新”，需要手动下载最新包**；上游提升版本号时才会在应用内提示。
- 构建补丁是严格匹配上游文本的；上游若改动 `desktop/rust/src/updater.rs` 的更新源或资产选择代码，补丁脚本会报错，需要同步调整 `.github/arm64/apply_arm64_patches.py`。
- 只在默认分支 `main` 上触发同步与正式发布；其它分支手动触发只构建、不发布。
- fork 上继承自上游、与本 ARM64 构建无关的 CI 工作流已手动禁用；只有 `Windows ARM64 build and release` 保持启用。

### 手动触发

```bash
gh workflow run windows-arm64.yml --repo 10lvl01/iDuanJu --ref main
gh run list --repo 10lvl01/iDuanJu --limit 5
```

## Windows ARM64 适配内容

| 问题 | 处理 |
|---|---|
| Flutter 在 ARM 上需要 ARM64 目标与 Dart/引擎产物 | 用稳定的 Flutter SDK，在 `windows-11-arm` 原生 runner 上构建；构建脚本设置 `FLUTTER_HOST_ARCH=arm64` 并检查 `build/windows/arm64/runner/Release`。 |
| Rust `idj_core.dll` 需要 ARM64 | `rustup target add aarch64-pc-windows-msvc`，`cargo test` 与 `cargo build --release` 都针对该目标。 |
| `rquickjs-sys 0.9.0` 缺 `aarch64-pc-windows-msvc` 绑定 | 构建前在 Cargo registry 解包目录中，从同版本的 Windows LLP64 x64 绑定生成缺失目标文件；已由 `cargo test` 的 153 项单元测试在 ARM64 原生运行验证（含 QuickJS 沙箱端到端用例）。 |
| VS 18 ARM64 的 CMake 运行时收集与 ARM64 VC Redist | 跳过 `InstallRequiredSystemLibraries`（它会带入 x64 的 `vcruntime140_1.dll`）；优先用 VS 安装中的原生 ARM64 `msvcp140.dll` / `vcruntime140.dll`，没有时安装微软官方 `vc_redist.arm64.exe` 后从 System32 取。ARM64 redist 的 `vcruntime140_1.dll` 本身是 x64 且不被纯 ARM64 进程加载，故不打进包。 |
| `media_kit_libs_windows_video 1.0.11` 只下载 x64 libmpv/旧 ANGLE | `desktop/third_party/media_kit_libs_windows_video` 的 ARM64 CMake 分支改为打包固定 SHA-256 的 ARM64 依赖。 |
| `media_kit_video 1.3.1` 链接旧 ANGLE 布局且引用 D3D9 常量 | `desktop/third_party/media_kit_video` 在设置 `MEDIA_KIT_ARM64_DEPS` 时使用新 ANGLE 的 `out/Release` 导入库；对 D3D11-only ANGLE 头文件跳过 D3D9 回退，直接走 D3D11/WARP 回退。 |
| ARM 更新检查不能拉上游 x64 包 | 构建时打补丁：Windows ARM64 使用 fork Release API，Windows 资产按主机架构筛选；其它平台构建保持上游逻辑。 |

固定的 ARM64 依赖与校验值见 [`desktop/third_party/README.md`](desktop/third_party/README.md)。

## 已验证 / 待真机验证

- 已验证（GitHub Actions 运行 52342865467）：Rust ARM64 编译与 153 项单元测试通过；Flutter Windows ARM64 release 编译；ZIP 内 17 个 `.exe/.dll` 全为 PE `0xAA64`，`data/app.so` 为 ELF AArch64（e_machine `0xB7`）；ZIP / 安装包生成；Release 已发布且非草稿、非预发布、标记 Latest。
- 已独立下载已发布 ZIP、安装包与 `SHA256SUMS-windows-arm64.txt` 校验：ZIP SHA-256 `fb75d7b8d598c7b336a41987480cee67d481436a26fd51e0f8ff5a145edc50c3`，安装包 SHA-256 `927adf84245002573b267fb28f77afb6bedbf6b771d8e570a5f3b0ae19f0266c`，两项 `sha256sum -c` 均 OK；解包复核 17 个 PE 全为 `0xAA64`，AOT `app.so` 为 `0xB7`。
- 未验证：在三星 W737（骁龙 850 / 4 GB / Win11 ARM64 精简镜像）上实际启动、播放视频、QuickJS 插件、自动更新下载安装。编辑机为 x64，无法代跑 ARM64 可执行文件。
- 安装器外壳是 Inno Setup 的 32 位引导程序（PE `0x14C`），脚本限定 `ArchitecturesAllowed=arm64`，内部载荷为已验证的 ARM64 文件；未做代码签名，首次运行可能触发 SmartScreen。

## 本地说明

本机 PowerShell 5.1 的 `.ps1` 一律 UTF-8 with BOM。`desktop/pubspec_overrides.yaml` 为 fork 增量文件，不修改上游 `pubspec.yaml`；`flutter pub get` 会在工作区把 `pubspec.lock` 的两项来源改为 path，CI 每次干净检出后构建，不回写锁文件。
