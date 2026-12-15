"""Consistency checks for the lliurex-sddm-theme patch artifacts.

No root, no network, no QML engine: these only verify that the committed
Main.qml.patched matches the sha256 recorded in versions.yml, so the two
cannot drift apart when the patch is regenerated.

Run with:
    pytest tests/
"""
import hashlib
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parent.parent
PATCH_DIR = REPO_ROOT / "sddm-theme-patch"


def test_versions_yml_patched_sha_matches_committed_main_qml_patched():
    data = yaml.safe_load((PATCH_DIR / "versions.yml").read_text(encoding="utf-8"))
    recorded = {entry["sha256_patched"] for entry in data["supported_versions"]}
    actual = hashlib.sha256((PATCH_DIR / "Main.qml.patched").read_bytes()).hexdigest()
    assert actual in recorded, (
        "Main.qml.patched changed but versions.yml was not updated. "
        "Regenerate with apply_patch.py and record the new sha256_patched."
    )
