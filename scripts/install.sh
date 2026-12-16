#!/usr/bin/env bash
#
# install.sh - manual installer for lliurex-access-explainer (Phase 1).
#
# This is the "no Ansible yet" installer used for local testing on this
# ThinkPad. See docs/FUTURE-ANSIBLE-DEPLOYMENT.md for the planned migration
# to Ansible roles once this cycle is validated by hand.
#
# What it does, in order (each step is idempotent and safe to re-run):
#   1. Installs the AccessExplainer N4D plugin (+ config) and restarts n4d.
#   2. Optionally patches Main.qml (lliurex-sddm-theme), after checking the
#      installed theme version and the sha256 of the file against
#      sddm-theme-patch/versions.yml. Makes a backup before touching it.
#      Never restarts sddm by itself - that kills the active session.
#
# Usage:
#   sudo ./scripts/install.sh            # plugin + theme patch
#   sudo ./scripts/install.sh --plugin-only   # only step 1
#   sudo ./scripts/install.sh --force         # patch even if the theme
#                                              # version is not in versions.yml
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKUP_DIR="/var/backups/lliurex-access-explainer"
MAIN_QML="/usr/share/sddm/themes/lliurex/Main.qml"
N4D_PLUGIN_DIR="/usr/share/n4d/python-plugins"
N4D_CONF_DIR="/etc/n4d/conf.d"

PLUGIN_ONLY=0
FORCE=0
for arg in "$@"; do
    case "$arg" in
        --plugin-only) PLUGIN_ONLY=1 ;;
        --force) FORCE=1 ;;
        -h|--help)
            sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

if [[ "$(id -u)" -ne 0 ]]; then
    echo "This script must run as root (it writes to /usr/share/n4d and /usr/share/sddm)." >&2
    exit 1
fi

echo "== Step 1: AccessExplainer N4D plugin =="
install -m 0644 "$REPO_ROOT/n4d-plugin/AccessExplainer.py" "$N4D_PLUGIN_DIR/AccessExplainer.py"
install -m 0644 "$REPO_ROOT/n4d-plugin/messages.py" "$N4D_PLUGIN_DIR/messages.py"
install -m 0644 "$REPO_ROOT/n4d-plugin/AccessExplainer.json" "$N4D_CONF_DIR/AccessExplainer.json"
echo "  Installed $N4D_PLUGIN_DIR/AccessExplainer.py, $N4D_PLUGIN_DIR/messages.py and $N4D_CONF_DIR/AccessExplainer.json"

echo "  Restarting n4d.service (does not affect the active graphical session)..."
systemctl restart n4d.service
sleep 1
if systemctl is-active --quiet n4d.service; then
    echo "  n4d.service is active."
else
    echo "  WARNING: n4d.service is not active after restart. Check: journalctl -u n4d -n 50" >&2
fi

if [[ $PLUGIN_ONLY -eq 1 ]]; then
    echo "--plugin-only requested, skipping the Main.qml patch."
    exit 0
fi

echo
echo "== Step 2: Main.qml patch (lliurex-sddm-theme) =="

installed_version="$(dpkg-query -W -f='${Version}' lliurex-sddm-theme 2>/dev/null || true)"
if [[ -z "$installed_version" ]]; then
    echo "  lliurex-sddm-theme does not seem to be installed. Skipping theme patch." >&2
    exit 1
fi
echo "  Installed lliurex-sddm-theme version: $installed_version"

# Fields: sha256_pristine, sha256_patched (unused here: the current
# patched sha is computed from the bundled Main.qml.patched itself), and a
# comma-separated sha256_previous_patched list ("-" if none).
read -r supported_sha_pristine _ supported_sha_previous <<<"$(python3 - "$REPO_ROOT/sddm-theme-patch/versions.yml" "$installed_version" <<'PYEOF'
import sys, yaml
path, version = sys.argv[1], sys.argv[2]
with open(path) as fd:
    data = yaml.safe_load(fd)
for entry in data.get("supported_versions", []):
    if entry.get("theme_version") == version:
        previous = ",".join(entry.get("sha256_previous_patched") or []) or "-"
        print(entry["sha256_pristine"], entry["sha256_patched"], previous)
        break
PYEOF
)"

if [[ -z "${supported_sha_pristine:-}" ]] && [[ $FORCE -ne 1 ]]; then
    echo "  ERROR: theme version $installed_version is not in sddm-theme-patch/versions.yml." >&2
    echo "  Re-run with --force to patch anyway (review the patch manually first!)," >&2
    echo "  or regenerate versions.yml for this version (see its header comment)." >&2
    exit 1
fi

current_sha="$(sha256sum "$MAIN_QML" | awk '{print $1}')"
patched_sha="$(sha256sum "$REPO_ROOT/sddm-theme-patch/Main.qml.patched" | awk '{print $1}')"

if [[ "$current_sha" == "$patched_sha" ]]; then
    echo "  Main.qml is already patched (sha256 matches). Nothing to do."
    exit 0
fi

# An older version of this project's own patch (listed in
# sha256_previous_patched) is a known state, not an unknown one: upgrade it
# in place. Without this, every release that changes Main.qml.patched would
# leave already-patched machines stuck on the old patch after a package
# upgrade, because the live file matches neither pristine nor current.
is_previous_patch=0
if [[ -n "${supported_sha_previous:-}" ]] && [[ ",${supported_sha_previous}," == *",${current_sha},"* ]]; then
    is_previous_patch=1
    echo "  Main.qml is an older version of this project's patch; upgrading it in place."
fi

if [[ $is_previous_patch -eq 0 ]] && [[ -n "${supported_sha_pristine:-}" ]] && [[ "$current_sha" != "$supported_sha_pristine" ]] && [[ $FORCE -ne 1 ]]; then
    echo "  ERROR: installed Main.qml does not match the known pristine sha256 for" >&2
    echo "  version $installed_version, and it is not any known version of our patch." >&2
    echo "  Refusing to overwrite an unknown state. Re-run with --force to override." >&2
    echo "  See docs/CHECK_SDDM_VERSION.md." >&2
    exit 1
fi

mkdir -p "$BACKUP_DIR"
backup_path="$BACKUP_DIR/Main.qml.orig-$installed_version"
if [[ $is_previous_patch -eq 1 ]]; then
    # The live file is NOT pristine here, so it must never become the
    # backup: uninstall.sh restores whatever the backup holds.
    if [[ -f "$backup_path" ]]; then
        backup_sha="$(sha256sum "$backup_path" | awk '{print $1}')"
        if [[ "$backup_sha" != "$supported_sha_pristine" ]]; then
            echo "  ERROR: $backup_path does not match the known pristine sha256," >&2
            echo "  so uninstall.sh could not restore a clean Main.qml from it." >&2
            echo "  Fix the backup first (see docs/CHECK_SDDM_VERSION.md), then re-run." >&2
            exit 1
        fi
        echo "  Pristine backup already exists at $backup_path (verified, not overwritten)."
    else
        repo_pristine="$REPO_ROOT/sddm-theme-patch/Main.qml.pristine"
        repo_pristine_sha="$(sha256sum "$repo_pristine" | awk '{print $1}')"
        if [[ "$repo_pristine_sha" != "$supported_sha_pristine" ]]; then
            echo "  ERROR: no backup at $backup_path, and the bundled Main.qml.pristine" >&2
            echo "  does not match the known pristine sha256 either. Refusing to continue." >&2
            exit 1
        fi
        install -m 0644 "$repo_pristine" "$backup_path"
        echo "  No backup found; recreated $backup_path from the bundled pristine copy."
    fi
elif [[ ! -f "$backup_path" ]]; then
    cp "$MAIN_QML" "$backup_path"
    echo "  Backed up original to $backup_path"
else
    echo "  Backup already exists at $backup_path (not overwritten)."
fi

install -m 0644 "$REPO_ROOT/sddm-theme-patch/Main.qml.patched" "$MAIN_QML"
echo "  Installed patched Main.qml."
echo
echo "  NOT restarting sddm automatically (this would kill the active session)."
echo "  To apply the new greeter, when you are ready:"
echo "      sudo systemctl restart sddm"
echo "  Consider testing first with:"
echo "      sddm-greeter --test-mode --theme /usr/share/sddm/themes/lliurex"
