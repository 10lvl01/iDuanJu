# iDuanJu 项目本地约定

- 上游原始 `README.md` 保持原样；fork 的 Windows ARM64 构建、自动同步与验证记录见 [`WINDOWS-ARM64.md`](WINDOWS-ARM64.md)。
- 远端 `origin` 是个人 fork `10lvl01/iDuanJu`，`upstream` 是 `my-name-is-alan/iDuanJu`。`main` 保留上游历史并叠加增量文件，由 `.github/workflows/windows-arm64.yml` 每小时合并上游 `main`。
- 不修改上游 `README.md`、`desktop/pubspec.yaml`、`desktop/pubspec.lock` 来承载 fork 配置；ARM64 依赖覆盖在 `desktop/pubspec_overrides.yaml`，运行期适配由 `.github/arm64/apply_arm64_patches.py` 严格打补丁。
- 正式构建在 GitHub `windows-11-arm`；编辑机 x64 只做源码/脚本检查，不能把 ARM64 包说成已做 W737 真机验证。
- 构建脚本 `.ps1` 必须 UTF-8 with BOM；`.iss` 也保留 UTF-8 BOM 以正确读取中文。
- 发布资产必须包含 `SHA256SUMS-windows-arm64.txt`，发布说明写明上游提交与 GPL-3.0 / 禁止付费分发。
