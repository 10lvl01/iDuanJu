# iDuanJu 项目本地约定

- 上游原始 `README.md` 保持原样；fork 的 Windows ARM64 构建、自动同步与验证记录见 [`WINDOWS-ARM64.md`](WINDOWS-ARM64.md)。
- 远端 `origin` 是个人 fork `10lvl01/iDuanJu`，`upstream` 是 `my-name-is-alan/iDuanJu`。`main` 保留上游历史并叠加增量文件，由 `.github/workflows/windows-arm64.yml` 每小时合并上游 `main`。
- 不修改上游 `README.md`、`desktop/pubspec.yaml`、`desktop/pubspec.lock` 来承载 fork 配置；ARM64 依赖覆盖在 `desktop/pubspec_overrides.yaml`，运行期适配由 `.github/arm64/apply_arm64_patches.py` 严格打补丁。
- 正式构建在 GitHub `windows-11-arm`；编辑机 x64 只做源码/脚本检查，不能把 ARM64 包说成已做 W737 真机验证。
- 构建脚本 `.ps1` 必须 UTF-8 with BOM；`.iss` 也保留 UTF-8 BOM 以正确读取中文。
- 发布资产必须包含 `SHA256SUMS-windows-arm64.txt`，发布说明写明上游提交与 GPL-3.0 / 禁止付费分发。
- 发布新的 fork 修复前递增 `.github/arm64/fork-revision`；它同时决定 Release 标签的四段版本与客户端应用内更新比较，不递增则同修订客户端不会收到提示。
- Windows ARM64 保留 Skia 回退：`apply_arm64_patches.py` 在 `desktop/windows/runner/main.cpp` 写入 `ImpellerSwitch::Disabled`，工作流在编译前断言存在，删除该断言或补丁前须先有 W737 真机回归通过。
