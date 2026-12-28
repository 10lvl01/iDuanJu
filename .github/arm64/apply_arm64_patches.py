#!/usr/bin/env python3
"""Apply fork-local patches to the desktop build just before compiling.

The committed fork main branch is upstream main plus additive Windows ARM64
build files. This script adapts upstream source at build time (the build job
works on a clean checkout, so the patches are never committed back):
  * Windows ARM64 update checks use the fork's releases and ARM64 assets only;
  * the installed fork revision participates in update comparisons so a newer
    fork fix is offered as an update even when the upstream version is equal;
  * Windows ARM64 uses the Skia renderer instead of Impeller, avoiding
    Impeller draw corruptions seen on Windows on ARM GPUs;
  * MSVC runtime DLL collection is delegated to the validated build script.

Every substitution is strict: upstream changes to a target region fail the
build loudly instead of producing a silently wrong package. The script is
idempotent per file so local repeat builds work too.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
UPDATER = ROOT / "desktop" / "rust" / "src" / "updater.rs"
WINDOWS_CMAKE = ROOT / "desktop" / "windows" / "CMakeLists.txt"
MAIN_CPP = ROOT / "desktop" / "windows" / "runner" / "main.cpp"
REVISION_FILE = ROOT / ".github" / "arm64" / "fork-revision"


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"[arm64-patch] {label}: expected exactly 1 match, got {count}")
    return text.replace(old, new, 1)


def read_fork_revision() -> int:
    raw = REVISION_FILE.read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[1-9][0-9]*", raw):
        raise SystemExit(f"[arm64-patch] invalid fork revision in {REVISION_FILE}: {raw!r}")
    return int(raw)


def patch_updater() -> None:
    mark = "// [fork-arm64-patch] Windows ARM64 fork feed, assets and build revision."
    text = UPDATER.read_text(encoding="utf-8")
    if mark in text:
        print("[arm64-patch] updater already patched")
        return

    revision = read_fork_revision()
    text = replace_once(
        text,
        'pub const GITHUB_REPO: &str = "my-name-is-alan/iDuanJu";\n'
        'pub const GITHUB_RELEASES_API: &str =\n'
        '    "https://api.github.com/repos/my-name-is-alan/iDuanJu/releases?per_page=30";',
        '// Fork-local (Windows ARM64 build): publish and consume this fork\'s ARM64 releases.\n'
        '#[cfg(all(target_os = "windows", target_arch = "aarch64"))]\n'
        'pub const GITHUB_REPO: &str = "10lvl01/iDuanJu";\n'
        '#[cfg(not(all(target_os = "windows", target_arch = "aarch64")))]\n'
        'pub const GITHUB_REPO: &str = "my-name-is-alan/iDuanJu";\n'
        '#[cfg(all(target_os = "windows", target_arch = "aarch64"))]\n'
        'pub const GITHUB_RELEASES_API: &str =\n'
        '    "https://api.github.com/repos/10lvl01/iDuanJu/releases?per_page=30";\n'
        '#[cfg(not(all(target_os = "windows", target_arch = "aarch64")))]\n'
        'pub const GITHUB_RELEASES_API: &str =\n'
        '    "https://api.github.com/repos/my-name-is-alan/iDuanJu/releases?per_page=30";\n'
        f'/// Fork fix revision appended as a numeric build component (1.0.38 -> 1.0.38.{revision}).\n'
        f'const FORK_BUILD_REVISION: u64 = {revision};',
        "fork release feed constants and revision",
    )

    text = replace_once(
        text,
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
    text = replace_once(text, old_windows, new_windows, "Windows asset selection")

    # A fork release carries a fourth numeric component (for example the tag
    # v1.0.38.2-arm64.<sha>). Compare the installed build's revision too, so a
    # fork fix is offered once and is not offered again after installing it.
    text = replace_once(
        text,
        "    let cur_ver = parse_version(current_version).unwrap_or_default();\n",
        "    let cur_ver = parse_version(&fork_installed_version(current_version)).unwrap_or_default();\n",
        "fork revision in update comparison",
    )

    text = replace_once(
        text,
        "/// Queries GitHub Releases (with optional validated mirror fallback) and compares against `current_version`.\n",
        "/// Installed fork version: upstream numeric version plus this fork's revision.\n"
        "fn fork_installed_version(current_version: &str) -> String {\n"
        "    format!(\"{}.{}\", current_version.trim(), FORK_BUILD_REVISION)\n"
        "}\n\n"
        "/// Queries GitHub Releases (with optional validated mirror fallback) and compares against `current_version`.\n",
        "fork installed version helper",
    )

    # Upstream updater tests feed x64-only fixtures into the same selector. On
    # an ARM64 compile those fixtures carry the architecture the runtime now
    # requires; this also exercises the ARM64 selection path.
    tests_start = text.find("#[cfg(test)]\nmod tests {")
    if tests_start < 0:
        raise SystemExit("[arm64-patch] updater tests module not found")
    text = text[:tests_start] + text[tests_start:].replace("-windows-x64", "-windows-arm64")

    test_anchor = "mod tests {\n    use super::*;\n"
    test = (
        "\n    #[test]\n"
        "    fn test_fork_revision_takes_part_in_update_comparison() {\n"
        "        let installed = parse_version(&fork_installed_version(\"1.0.38\")).unwrap();\n"
        "        let base = parse_version(\"v1.0.38-arm64.918a8c8\").unwrap();\n"
        "        let previous_fix = parse_version(\"v1.0.38.1-arm64.918a8c8\").unwrap();\n"
        f"        let same_fix = parse_version(\"v1.0.38.{revision}-arm64.918a8c8\").unwrap();\n"
        "        let next_upstream = parse_version(\"v1.0.39-arm64.deadbee\").unwrap();\n"
        "        assert_eq!(compare_versions(&installed, &base), Ordering::Greater);\n"
        "        assert_eq!(compare_versions(&installed, &previous_fix), Ordering::Greater);\n"
        "        assert_eq!(compare_versions(&installed, &same_fix), Ordering::Equal);\n"
        "        assert_eq!(compare_versions(&installed, &next_upstream), Ordering::Less);\n"
        f"        assert_eq!(fork_installed_version(\" 1.0.38 \"), \"1.0.38.{revision}\");\n"
        "    }\n"
    )
    text = replace_once(text, test_anchor, test_anchor + test, "revision comparison unit test")

    text = mark + "\n" + text
    UPDATER.write_text(text, encoding="utf-8", newline="\n")
    print(f"[arm64-patch] patched {UPDATER.relative_to(ROOT)} (fork revision {revision})")


def patch_windows_cmake() -> None:
    new_runtime = '''# Fork-local (Windows ARM64): runtime DLLs are staged by the build script
# from Visual Studio's ARM64 redistributable and verified as PE ARM64.
# Do not let InstallRequiredSystemLibraries select them on the ARM64 runner.'''
    text = WINDOWS_CMAKE.read_text(encoding="utf-8")
    if new_runtime in text:
        print("[arm64-patch] Windows CMake already patched")
        return
    old_runtime = '''if(MSVC)
  set(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP TRUE)
  set(CMAKE_INSTALL_DEBUG_LIBRARIES FALSE)
  include(InstallRequiredSystemLibraries)
  install(PROGRAMS ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    CONFIGURATIONS Profile;Release
    COMPONENT Runtime)
endif()'''
    text = replace_once(text, old_runtime, new_runtime, "CMake runtime library collector")
    WINDOWS_CMAKE.write_text(text, encoding="utf-8", newline="\n")
    print(f"[arm64-patch] patched {WINDOWS_CMAKE.relative_to(ROOT)}")


def patch_main_cpp() -> None:
    # Flutter 3.47+ enables Impeller by default on Windows. The fork's first
    # ARM64 release left Impeller on and rendered corrupted icons/progress bars on
    # Windows on ARM GPUs. The official supported fallback is to opt out in
    # DartProject before creating the window; Skia then uses the stable path.
    setting = "  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);\n"
    comment = "  // [fork-arm64-patch] Windows ARM64: use the stable Skia renderer (avoid Impeller draw corruption).\n"
    text = MAIN_CPP.read_text(encoding="utf-8")
    if "project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);" in text:
        print("[arm64-patch] runner Impeller switch already set")
        return
    old = '  flutter::DartProject project(L"data");\n'
    text = replace_once(text, old, old + comment + setting, "runner Impeller switch")
    MAIN_CPP.write_text(text, encoding="utf-8", newline="\n")
    print(f"[arm64-patch] patched {MAIN_CPP.relative_to(ROOT)}")


if __name__ == "__main__":
    patch_updater()
    patch_windows_cmake()
    patch_main_cpp()
