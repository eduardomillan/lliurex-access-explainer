#!/usr/bin/env python3
"""Read-only check: does this machine need an lliurex-access-explainer update?

Combines two checks (RISKS.md #1 and #2):

  1. Theme: the installed Main.qml is the build this repo currently ships
     (its sha256 is listed as sha256_patched in sddm-theme-patch/versions.yml
     for the installed lliurex-sddm-theme version).
  2. Packages: the installed versions of the N4D packages match
     TESTED_PACKAGE_VERSIONS in n4d-plugin/AccessExplainer.py.

Exit status: 0 up to date, 1 needs update, 2 could not check.
Nothing on the system is changed.
"""
import ast
import hashlib
import subprocess
import sys
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parent.parent
VERSIONS_FILE = REPO_ROOT / "sddm-theme-patch" / "versions.yml"
PLUGIN_FILE = REPO_ROOT / "n4d-plugin" / "AccessExplainer.py"
MAIN_QML = Path("/usr/share/sddm/themes/lliurex/Main.qml")
THEME_PACKAGE = "lliurex-sddm-theme"


def load_tested_package_versions(plugin_file=PLUGIN_FILE):
    """Reads TESTED_PACKAGE_VERSIONS from the plugin source without importing
    it (the plugin needs the N4D runtime, which is not present here)."""
    tree = ast.parse(plugin_file.read_text(encoding="utf-8"))
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id == "TESTED_PACKAGE_VERSIONS" for t in node.targets
        ):
            return ast.literal_eval(node.value)
    raise ValueError("TESTED_PACKAGE_VERSIONS not found in AccessExplainer.py")


def load_supported_versions(versions_file=VERSIONS_FILE):
    data = yaml.safe_load(versions_file.read_text(encoding="utf-8"))
    return data.get("supported_versions", [])


def installed_version(package):
    """Installed version of a package, or None if it is not installed."""
    proc = subprocess.run(
        ["dpkg-query", "-W", "-f=${Status}|${Version}", package],
        capture_output=True, text=True, timeout=10,
    )
    if proc.returncode != 0:
        return None
    status, _, version = proc.stdout.partition("|")
    return version.strip() if status.strip() == "install ok installed" else None


def sha256_of(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def theme_state(version, main_qml_sha, supported):
    """Returns (ok, message, action) for the installed theme and its Main.qml.
    action is the command that fixes the state, or None if none applies."""
    if version is None:
        return False, f"{THEME_PACKAGE} is not installed", None
    entry = next((e for e in supported if e.get("theme_version") == version), None)
    if entry is None:
        return False, f"theme {version} is not listed in versions.yml (unsupported)", None
    if main_qml_sha is None:
        return False, f"theme {version}: {MAIN_QML} not found", None
    if main_qml_sha == entry["sha256_patched"]:
        return True, f"theme {version}: patched with the current build", None
    if main_qml_sha == entry["sha256_pristine"]:
        return False, f"theme {version}: NOT patched (original Main.qml)", "sudo scripts/install.sh"
    return False, (
        f"theme {version}: Main.qml is not the current build "
        f"(old patch or modified file, sha256 {main_qml_sha[:12]}...)"
    ), "sudo scripts/install.sh --force"


def package_drift(tested, installed):
    """Messages for tracked packages whose installed version differs from the
    tested one. The theme itself is excluded: theme_state() covers it."""
    problems = []
    for name, want in tested.items():
        if name == THEME_PACKAGE:
            continue
        have = installed.get(name)
        if have != want:
            problems.append(f"{name}: tested {want}, installed {have or 'not installed'}")
    return problems


def main():
    try:
        tested = load_tested_package_versions()
        supported = load_supported_versions()
        theme_ver = installed_version(THEME_PACKAGE)
        main_sha = sha256_of(MAIN_QML) if MAIN_QML.exists() else None
        installed = {name: installed_version(name) for name in tested}
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, yaml.YAMLError) as e:
        print(f"ERROR: could not check this machine: {e}", file=sys.stderr)
        return 2

    theme_ok, theme_msg, theme_action = theme_state(theme_ver, main_sha, supported)
    drift = package_drift(tested, installed)

    print(f"theme   : {theme_msg}")
    if drift:
        for line in drift:
            print(f"package : {line}")
    else:
        print("package : all tracked packages match the tested versions")

    if theme_ok and not drift:
        print("RESULT: up to date")
        return 0

    print("RESULT: needs update")
    if theme_action:
        print(f"  theme: {theme_action}")
    if drift:
        print("  packages: versions differ from the tested ones; check this build "
              "before relying on it (RISKS.md #2)")
    return 1


if __name__ == "__main__":
    sys.exit(main())
