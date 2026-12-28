#!/usr/bin/env python3
"""Apply fork-local runtime patches without touching upstream files in git.

The fork's main branch is a merge of upstream main plus additive Windows ARM64
build files. This script turns the Windows ARM64 desktop build into a
fork-aware, architecture-aware client just before compiling it:
  * update checks and release feeds use the fork's releases;
  * Windows ARM64 only accepts arm64/aarch64 assets on ARM hosts;
  * Windows x64 behavior stays unchanged.

The script is intentionally strict: if upstream changes a target region, it
fails loudly instead of producing a silently incorrect build.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UPDATER = ROOT / "desktop" / "rust" / "src" / "updater.rs"
WINDOWS_CMAKE = ROOT / "desktop" / "windows" / "CMakeLists.txt"


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"[arm64-patch] {label}: expected exactly 1 match, got {count}")
    return text.replace(old, new, 1)


src = UPDATER.read_text(encoding="utf-8")

marker = "// [fork-arm64-patch] Windows ARM64 fork feed + architecture-aware assets."
if marker in src:
    print("[arm64-patch] already applied")
    raise SystemExit(0)

src = replace_once(
    src,
    'pub const GITHUB_REPO: &str = "my-name-is-alan/iDuanJu";\n'
    'pub const GITHUB_RELEASES_API: &str =\n'
    '    "https://api.github.com/repos/my-name-is-alan/iDuanJu/releases?per_page=30";',
    '// Fork-local (Windows ARM64 build): the fork publishes the Windows ARM64\n'
    '// installers on its own Releases page. Other builds keep upstream behavior.\n'
    '#[cfg(all(target_os = "windows", target_arch = "aarch64"))]\n'
    'pub const GITHUB_REPO: &str = "10lvl01/iDuanJu";\n'
    '#[cfg(not(all(target_os = "windows", target_arch = "aarch64")))]\n'
    'pub const GITHUB_REPO: &str = "my-name-is-alan/iDuanJu";\n'
    '#[cfg(all(target_os = "windows", target_arch = "aarch64"))]\n'
    'pub const GITHUB_RELEASES_API: &str =\n'
    '    "https://api.github.com/repos/10lvl01/iDuanJu/releases?per_page=30";\n'
    '#[cfg(not(all(target_os = "windows", target_arch = "aarch64")))]\n'
    'pub const GITHUB_RELEASES_API: &str =\n'
    '    "https://api.github.com/repos/my-name-is-alan/iDuanJu/releases?per_page=30";',
    "fork release feed constants",
)

src = replace_once(
    src,
    "fn select_platform_asset_for_arch<'a>(\n",
    "/// Windows assets must match the CPU architecture of the host. The fork\n"
    "/// publishes windows-arm64 assets; upstream publishes windows-x64 assets.\n"
    "/// Legacy names without an architecture token remain acceptable.\n"
    "fn windows_asset_arch_compatible(name_lower: &str, host_arch: &str) -> bool {\n"
    "    match host_arch {\n"
    "        \"aarch64\" => name_lower.contains(\"arm64\") || name_lower.contains(\"aarch64\"),\n"
    "        \"x86_64\" => !name_lower.contains(\"arm64\") && !name_lower.contains(\"aarch64\"),\n"
    "        _ => true,\n"
    "    }\n"
    "}\n\n"
    "fn windows_asset_matches_arch(asset: &Value, host_arch: &str) -> bool {\n"
    "    asset_name_lower(asset).is_some_and(|n| windows_asset_arch_compatible(&n, host_arch))\n"
    "}\n\n"
    "fn select_platform_asset_for_arch<'a>(\n",
    "insert Windows architecture helper",
)

old_windows = '''        "windows" => assets
            .iter()
            .find(|a| {
                a.get("name").and_then(|v| v.as_str()).is_some_and(|n| {
                    let low = n.to_ascii_lowercase();
                    low.ends_with(".exe") && (low.contains("setup") || low.contains("win"))
                })
            })
            .or_else(|| {
                assets.iter().find(|a| {
                    a.get("name")
                        .and_then(|v| v.as_str())
                        .is_some_and(|n| n.to_ascii_lowercase().ends_with(".exe"))
                })
            })
            .or_else(|| {
                assets.iter().find(|a| {
                    a.get("name").and_then(|v| v.as_str()).is_some_and(|n| {
                        let low = n.to_ascii_lowercase();
                        low.ends_with(".zip") && low.contains("win")
                    })
                })
            })
            .or_else(|| {
                assets.iter().find(|a| {
                    a.get("name")
                        .and_then(|v| v.as_str())
                        .is_some_and(|n| n.to_ascii_lowercase().ends_with(".zip"))
                })
            }),'''

new_windows = '''        "windows" => {
            let matching = || assets.iter().filter(|a| windows_asset_matches_arch(a, host_arch));
            matching()
                .find(|a| {
                    asset_name_lower(a).is_some_and(|low| {
                        low.ends_with(".exe") && (low.contains("setup") || low.contains("win"))
                    })
                })
                .or_else(|| matching().find(|a| asset_name_lower(a).is_some_and(|low| low.ends_with(".exe"))))
                .or_else(|| {
                    matching().find(|a| {
                        asset_name_lower(a).is_some_and(|low| low.ends_with(".zip") && low.contains("win"))
                    })
                })
                .or_else(|| matching().find(|a| asset_name_lower(a).is_some_and(|low| low.ends_with(".zip"))))
        }'''

src = replace_once(src, old_windows, new_windows, "Windows asset selection")

# Upstream updater tests feed x64-only fixtures into the same selector. On an
# ARM64 compile those fixtures must carry the architecture the runtime now
# requires; this also adds coverage for the ARM64 selection path above.
tests_start = src.find("#[cfg(test)]\nmod tests {")
if tests_start < 0:
    raise SystemExit("[arm64-patch] updater tests module not found")
src = src[:tests_start] + src[tests_start:].replace("-windows-x64", "-windows-arm64")

src = marker + "\n" + src

UPDATER.write_text(src, encoding="utf-8", newline="\n")
print("[arm64-patch] patched", UPDATER.relative_to(ROOT))

# VS 18 on Windows ARM64 can make InstallRequiredSystemLibraries copy an x64
# vcruntime140_1.dll. Skip that collector here; build_windows_arm64.ps1 stages
# the matching ARM64 CRT DLLs from the Visual Studio redist directory and
# validates every PE file before packaging.
cmake = WINDOWS_CMAKE.read_text(encoding="utf-8")
old_runtime = '''if(MSVC)
  set(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP TRUE)
  set(CMAKE_INSTALL_DEBUG_LIBRARIES FALSE)
  include(InstallRequiredSystemLibraries)
  install(PROGRAMS ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    CONFIGURATIONS Profile;Release
    COMPONENT Runtime)
endif()'''
new_runtime = '''# Fork-local (Windows ARM64): runtime DLLs are staged by the build script
# from Visual Studio's ARM64 redistributable and verified as PE ARM64.
# Do not let InstallRequiredSystemLibraries select them on the ARM64 runner.'''
cmake = replace_once(cmake, old_runtime, new_runtime, "CMake runtime library collector")
WINDOWS_CMAKE.write_text(cmake, encoding="utf-8", newline="\n")
print("[arm64-patch] patched", WINDOWS_CMAKE.relative_to(ROOT))
