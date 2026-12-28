# Windows ARM64 media packages (fork-local)

These packages are unmodified copies of pub.dev releases except for their Windows CMake files:

| Package | Upstream pub.dev version | License | Local change |
|---|---|---|---|
| `media_kit_libs_windows_video` | 1.0.11 | MIT | On Windows ARM64, bundles the pinned ARM64 libmpv/ANGLE files staged via `MEDIA_KIT_ARM64_DEPS` instead of downloading x64 archives. |
| `media_kit_video` | 1.3.1 | MIT | When `MEDIA_KIT_ARM64_DEPS` is set, links ANGLE import libraries from the staged `ANGLE/out/Release` layout; skips the D3D9 fallback when the ANGLE headers declare it unavailable (the pinned ARM64 ANGLE build is D3D11-only). |

`desktop/pubspec_overrides.yaml` points the desktop build at these directories.
The upstream lock file is intentionally left untouched; `flutter pub get` rewrites the two source entries to `path` in the CI workspace only.

The binaries downloaded and verified by `desktop/scripts/prepare_windows_arm64_deps.ps1` are:

- ANGLE: `jason-yau/angle-prebuilt` tag `angle-main-29588`, asset `angle-main-29588-win32-arm64.zip`, SHA-256 `50f55a6dfab0dcac88a26739673e949dcf231c64e61f20a62dadbdc671811ed3` (D3D11 backend; headers, ARM64 import libraries, DLLs).
- libmpv: `media-kit/libmpv-win32-video-cmake` tag `20261123`, asset `mpv-dev-aarch64-20261123-git-b0841e8c4d.7z`, SHA-256 `872992724225bc772353546acdc5ff0194f9d9013feb8b1960a7b7c76bbed738` (ARM64 DLL, import library, headers). The preparation script flattens the archive's `include/mpv/*.h` to `include/*.h`, matching upstream media_kit's extraction layout.

Both packages keep their upstream LICENSE files. See the repository `THIRD_PARTY_NOTICES.md` and GPL-3.0 `LICENSE` as well.
