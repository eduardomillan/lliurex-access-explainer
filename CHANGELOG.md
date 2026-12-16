# Changelog

All notable changes to this project are documented here, following
roughly the [Keep a Changelog](https://keepachangelog.com/) format.
`VERSION` at the repo root is the single source of truth for the
current version, also shown on the login screen's pilot-active label.

## [Unreleased]

### Added
- `diagnose/collect_login_evidence.sh`: read-only, machine-wide
  collector of login evidence (PAM/SSSD/sddm journal, rotated
  `auth.log`, `last`/`lastb`, SSSD logs, time sync, DC reachability,
  theme patch state, `n4d` journal without RPC noise) into one private
  `.tar.gz` per machine, with a username-free summary. See
  `docs/COLLECT_LOGIN_EVIDENCE.md`.
- `shellcheck` recommended in `docs/TESTING.md` and `README.md`, along
  with `python3-pytest` and `lintian`.

### Fixed
- `scripts/install.sh`: `shellcheck` findings (an unused variable, an
  `A && B || C` used as if/else). No behaviour change.

## [1.1.0] - login-screen status indicators, upgrade-safe theme patch

### Added
- Login-screen warning when an installed package differs from the version
  this build was tested with: `lliurex-sddm-theme`, `n4d`,
  `n4d-lliurex-access-control` or `qml-module-edupals-n4d` (RISKS.md #1
  and #2). The warning reads `/var/lib/dpkg/status` (no subprocess) and
  shows "⚠ Actualización necesaria de esta ventana" (Valencian:
  "⚠ Actualització necessària d'esta finestra"). Each difference is also written to the N4D log. The tested
  versions are `TESTED_PACKAGE_VERSIONS` in `AccessExplainer.py`.

### Fixed
- The transient "Checking the reason..." message is now shown in Spanish
  or Valencian (GitHub issue #2). It is hardcoded per language in
  `Main.qml` instead of going through `i18nd()`, because the theme's
  catalog has no entry for it and the fallback always showed English.
- The status-bar IP label no longer stays empty when an interface has
  no address yet at boot (GitHub issue #3). The greeter now re-requests
  `get_network_info()` every 3 s, up to about 60 s, and stops as soon as
  an address is shown. The polling runs from QML as async N4D calls, so
  it does not block the plugin or login-failure explanations.
- The label is always visible and shows its state with a symbol:
  `…` searching, `✔ <iface>: <ip>` address found, `✖ Sin IP` / `Sense IP`
  when none is found after about 60 s, `⚠ IP no disponible` if the
  plugin cannot be reached.

- Upgrading no longer leaves an already-patched machine stuck on the
  old login screen patch (and no `--force` is needed any more).
  `scripts/install.sh` now recognizes every earlier version of this
  project's own `Main.qml.patched` (new `sha256_previous_patched` list
  in `sddm-theme-patch/versions.yml`) and upgrades it in place, instead
  of refusing it as an unknown state. The pristine backup is verified
  first, and recreated from the bundled `Main.qml.pristine` if missing,
  so `uninstall.sh` can still restore a clean file. This is what left
  `172.28.222.245` running the v1.0.3 patch after the 1.0.4 upgrade.
- `.deb` package file permissions no longer inherit the pendrive's
  forced 755 mode (`rsync --chmod=D755,F644`, executables set
  explicitly); `.gitignore` is no longer shipped.

### Added (packaging and tooling)
- `LICENSE` (GPLv3) at the repo root, matching `debian/copyright`.
- `scripts/build-release.sh`: builds the `.deb`, runs `lintian`, tags
  and publishes the GitHub Release.
- `scripts/check_status.py`: read-only check for whether a machine
  needs an update.
- `tests/test_theme_patch.py` now also checks that `VERSION`, the
  generated patch, the bundled pristine file and the
  `sha256_previous_patched` list stay consistent.

### Notes
- The new login-screen QML is not yet verified on a real greeter; see
  the PRs for the test plan.

## [1.0.4] - version bump only

No functional change - only the pilot-active label's version string
(`v1.0.3` -> `v1.0.4`).

## [1.0.3] - tested on 172.28.222.128 and 172.28.222.245

### Added
- Status bar now shows the machine's physical Ethernet/Wi-Fi IP
  addresses (`AccessExplainer.get_network_info()`), next to the
  existing hostname label. Loopback and virtual interfaces
  (Docker, VirtualBox, bridges, veth, ...) are excluded by checking
  for a real `/sys/class/net/<iface>/device` symlink, not by matching
  interface names.
- `docs/ISSUES.md` rewritten as a GitHub-label-style tracker (`bug`,
  `enhancement`, `help wanted`) for every other open item: the
  unresolved font-size bug, the English-only transient message,
  Phase 2, the `.deb` package, the Ansible stage, and a pedagogical
  review of the message wording.
- `.deb` packaging scaffold (`debian/control`, `changelog`, `rules`,
  `postinst`/`prerm`/`postrm`, `copyright`, `source/format`). Maintainer
  scripts call `scripts/install.sh`/`uninstall.sh` directly instead of
  duplicating their logic. Not yet built or tested end to end.

## [1.0.2] - tested

### Added
- The login-failure message now auto-hides after a configurable delay
  (`AccessExplainer.get_display_seconds()`, default 20s, overridable
  via `/etc/lliurex-access-explainer/display_seconds.conf` without
  re-patching `Main.qml`).
- The message also clears immediately if the student edits the
  username or password field (`onTextChanged` on `txtUser`/`txtPass`).
- `showError()`/`showWarning()` both restart the auto-hide timer, so
  this applies to every message shown through them, not just
  `AccessExplainer`'s own.

## [1.0.0] - tested

### Added
- `AccessExplainer` N4D plugin: local deny-list checks (via
  `AccessControlManager`, read-only), `sssd`/backend/pam-log checks run
  in parallel, local-account detection (`getent -s files`), and
  distinguishing "unknown user" from "wrong password" by `pam_sss`'s
  own numeric code instead of unreliable localized text matching.
- `Main.qml` patch for `lliurex-sddm-theme`: shows the explanation in
  the existing `Kirigami.InlineMessage`, sized to its content instead
  of a clipping fixed height; a light-blue-then-mint-green-then-soft-blue
  background panel behind the login box; the login box and its fonts
  enlarged; a "pilot active" label showing the project version.
- `n4d-plugin/messages.py`: the full `en`/`es`/`ca` message catalog,
  kept in its own file, written for an average 14-year-old reading
  level. Each on-screen message ends with its category key in
  brackets (e.g. `[generic]`) as a pilot/debug aid.
- `scripts/install.sh`/`uninstall.sh`: version/sha256-checked,
  idempotent, backed-up installer for the plugin and the theme patch.
  Never restarts `sddm` automatically.
- Full test suite (`tests/test_access_explainer.py`), `docs/` covering
  architecture, both feature phases, the message catalog, risks,
  testing procedure, and Kirigami-specific notes.
- `diagnose/diagnose_login_wifigva.sh`: the original manual,
  post-incident diagnostic script this project's detection logic is
  ported from.

### Fixed (found live on real test machines before this version)
- `Qt.locale().name` was called as a method (`.name()`) instead of
  read as a property, throwing a `TypeError` that silently aborted the
  whole explanation flow.
- The message box's fixed `height: 32` clipped longer messages to only
  their tail end.
- `font.pointSize` scaling had no effect because the base theme's font
  is defined by pixel size (`pointSize` returns `-1` in that case) -
  switched to `font.pixelSize`.
- `_check_pam_log` matched the English substring `"user unknown"`,
  which real systems never actually log in any language - switched to
  matching `pam_sss`'s own numeric return code.
- Added a compatibility shim for `AccessControlManager` method names,
  which changed between `n4d-lliurex-access-control` 1.12.15
  (camelCase) and 1.12.16 (snake_case), found on a second test machine.
