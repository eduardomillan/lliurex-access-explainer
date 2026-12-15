"""Tests for scripts/check_status.py (read-only machine check).

No root, no dpkg needed: the pure functions are tested directly, and the
plugin table is read from the real AccessExplainer.py.

Run with:
    pytest tests/
"""
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

import check_status as cs  # noqa: E402

SUPPORTED = [{
    "theme_version": "23.8.0.0",
    "sha256_pristine": "pristine-sha",
    "sha256_patched": "current-sha",
}]

TESTED = {
    "lliurex-sddm-theme": "23.8.0.0",
    "n4d": "0.1968.5",
    "n4d-lliurex-access-control": "1.12.16",
    "qml-module-edupals-n4d": "2.3.1.1",
}


def test_tested_versions_are_read_from_the_real_plugin_source():
    assert cs.load_tested_package_versions() == {
        "lliurex-sddm-theme": "23.8.0.0",
        "n4d": "0.1968.5",
        "n4d-lliurex-access-control": "1.12.16",
        "qml-module-edupals-n4d": "2.3.1.1",
    }


def test_theme_not_installed():
    ok, msg, action = cs.theme_state(None, "x", SUPPORTED)
    assert ok is False and "not installed" in msg and action is None


def test_theme_version_not_in_versions_yml_is_unsupported():
    ok, msg, action = cs.theme_state("99.0", "x", SUPPORTED)
    assert ok is False and "unsupported" in msg and action is None


def test_theme_missing_main_qml():
    ok, msg, action = cs.theme_state("23.8.0.0", None, SUPPORTED)
    assert ok is False and "not found" in msg and action is None


def test_theme_patched_with_current_build_is_ok():
    ok, msg, action = cs.theme_state("23.8.0.0", "current-sha", SUPPORTED)
    assert ok is True and action is None


def test_theme_pristine_needs_plain_install():
    ok, msg, action = cs.theme_state("23.8.0.0", "pristine-sha", SUPPORTED)
    assert ok is False and "NOT patched" in msg
    assert action == "sudo scripts/install.sh"


def test_theme_other_build_needs_forced_install():
    ok, msg, action = cs.theme_state("23.8.0.0", "some-old-sha", SUPPORTED)
    assert ok is False and "not the current build" in msg
    assert action == "sudo scripts/install.sh --force"


def test_package_drift_empty_when_all_match():
    installed = dict(TESTED)
    assert cs.package_drift(TESTED, installed) == []


def test_package_drift_reports_changed_and_missing_but_not_the_theme():
    installed = dict(TESTED)
    installed["n4d"] = "0.1969.0"
    installed["qml-module-edupals-n4d"] = None
    installed["lliurex-sddm-theme"] = "23.9.0.0"  # theme is covered by theme_state
    problems = cs.package_drift(TESTED, installed)
    assert "n4d: tested 0.1968.5, installed 0.1969.0" in problems
    assert "qml-module-edupals-n4d: tested 2.3.1.1, installed not installed" in problems
    assert len(problems) == 2
