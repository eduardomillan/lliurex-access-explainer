"""Consistency checks for the lliurex-sddm-theme patch artifacts.

No root, no network, no QML engine: these only verify that the committed
Main.qml.patched matches the sha256 recorded in versions.yml, so the two
cannot drift apart when the patch is regenerated.

Run with:
    pytest tests/
"""
import hashlib
import re
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parent.parent
PATCH_DIR = REPO_ROOT / "sddm-theme-patch"
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")


def test_versions_yml_patched_sha_matches_committed_main_qml_patched():
    data = yaml.safe_load((PATCH_DIR / "versions.yml").read_text(encoding="utf-8"))
    recorded = {entry["sha256_patched"] for entry in data["supported_versions"]}
    actual = hashlib.sha256((PATCH_DIR / "Main.qml.patched").read_bytes()).hexdigest()
    assert actual in recorded, (
        "Main.qml.patched changed but versions.yml was not updated. "
        "Regenerate with apply_patch.py and record the new sha256_patched."
    )


def test_checking_message_is_not_routed_through_i18nd():
    """Issue #2: the theme catalog has no es/ca entry for this string, so the
    patched greeter must hardcode the translations instead of calling i18nd()."""
    text = (PATCH_DIR / "Main.qml.patched").read_text(encoding="utf-8")
    assert 'i18nd("lliurex-sddm-theme","Checking the reason' not in text
    assert "Comprobando el motivo del fallo..." in text
    assert "Comprovant el motiu de la fallada..." in text


def _entry_for_bundled_pristine():
    data = yaml.safe_load((PATCH_DIR / "versions.yml").read_text(encoding="utf-8"))
    theme_version = (PATCH_DIR / "pristine-theme-version.txt").read_text().strip()
    for entry in data["supported_versions"]:
        if entry["theme_version"] == theme_version:
            return entry
    raise AssertionError(f"versions.yml has no entry for bundled theme {theme_version}")


def test_bundled_pristine_matches_versions_yml():
    entry = _entry_for_bundled_pristine()
    actual = hashlib.sha256((PATCH_DIR / "Main.qml.pristine").read_bytes()).hexdigest()
    assert actual == entry["sha256_pristine"]


def test_patched_label_shows_current_version():
    version = (REPO_ROOT / "VERSION").read_text().strip()
    text = (PATCH_DIR / "Main.qml.patched").read_text(encoding="utf-8")
    assert f'"Asistente de acceso v{version}"' in text
    assert f"\"Assistent d'accés v{version}\"" in text


def test_previous_patched_shas_are_well_formed_and_exclude_current():
    """install.sh upgrades any sha256_previous_patched state in place, so the
    old sha must be moved there whenever Main.qml.patched is regenerated,
    and the current/pristine shas must never be listed there."""
    entry = _entry_for_bundled_pristine()
    previous = entry.get("sha256_previous_patched") or []
    assert previous, "sha256_previous_patched should list older patches"
    assert all(SHA256_RE.match(sha) for sha in previous)
    assert len(previous) == len(set(previous))
    assert entry["sha256_patched"] not in previous
    assert entry["sha256_pristine"] not in previous
