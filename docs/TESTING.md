# Testing

Everything here runs on the ThinkPad test machine only. Nothing in this
project touches the 4-classroom pilot yet - see
[FUTURE-ANSIBLE-DEPLOYMENT.md](FUTURE-ANSIBLE-DEPLOYMENT.md).

## Recommended development tools

Install these once on any machine used to work on the project:

```bash
sudo apt install shellcheck python3-pytest lintian
```

- `shellcheck`: static analysis for the shell scripts (see below).
  Recommended: it catches quoting and logic mistakes that only show up
  on a real machine, which matters for scripts that run as root or
  touch the login screen.
- `python3-pytest`: the unit tests (`pip3 install --user pytest` also
  works where the package isn't available).
- `lintian`: checks the `.deb` built by `scripts/build-release.sh`.

## 0. Unit tests (no root, no N4D, no risk)

```bash
python3 -m pytest tests/ -q
```

Run this first, every time `n4d-plugin/AccessExplainer.py` changes.

## Shell scripts: shellcheck

```bash
shellcheck -S warning scripts/*.sh diagnose/*.sh
```

Run this every time a shell script changes. It must report no warnings
or errors. New scripts (such as `diagnose/collect_login_evidence.sh`)
must also be free of `info`/`style` notes (`shellcheck` without `-S`);
the older `diagnose/diagnose_login_wifigva.sh` still has a few `SC2001`
style notes (`sed` instead of `${var//…}`), which are harmless. If a
finding is intentional, silence it on that line with a comment saying
why, e.g. `# shellcheck disable=SC2016  # dpkg-query format, not shell`.

## 1. Install just the plugin (no theme patch yet)

```bash
sudo ./scripts/install.sh --plugin-only
```

This copies the plugin into `/usr/share/n4d/python-plugins/` and its
config into `/etc/n4d/conf.d/`, then restarts `n4d.service` (safe - does
not affect the active graphical session).

## 2. Call the plugin directly, without touching the login screen

`n4d-client -r` reads `/etc/n4d/key` (root-only), so it always needs
`sudo`, even for an `anonymous`-allowed method. Plugin and method go
together as one dotted word; the call arguments go as a second word,
written as a Python/JSON-ish list (single quotes are converted to double
quotes internally, then parsed as JSON - booleans must be lowercase
`true`/`false`):

```bash
sudo n4d-client -r call AccessExplainer.explain_login_failure "['<test_username>', 'es']"
```

Confirms the plugin actually responds before risking the login screen at
all. Try it with:
- A real username that exists and has no restrictions → expect the
  generic fallback message (confirmed working on this machine with
  `danmilfer`).
- A username with no account at all → still expect a safe message, never
  an error/exception back from N4D.

## 3. Local denial list, without touching any real domain account

```bash
# back up first
sudo cp -a /etc/lliurex-access-control /etc/lliurex-access-control.bak

# add a throwaway local test user to the deny list, through
# AccessControlManager's own XML-RPC API (not by hand-editing files)
sudo n4d-client -r call AccessControlManager.set_users_info "[{'explainer-test-user': {'isLocked': true}}]"

sudo n4d-client -r call AccessExplainer.explain_login_failure "['explainer-test-user', 'es']"
# expect: the "local_user_denied" message from docs/MESSAGES.md

# clean up
sudo n4d-client -r call AccessControlManager.set_users_info "[{}]"
```

This exercises the Phase 1 priority-1 check without ever touching a real
student account.

## 4. Visual check of the patched greeter, without killing the active session

```bash
sddm-greeter --test-mode --theme /usr/share/sddm/themes/lliurex
```

Confirmed available on this machine. Opens the real theme in a window; it
does not replace the active session's greeter. Use this to visually
confirm the `Kirigami.InlineMessage` shows the new text instead of (or
before) "Login failed". A real `onLoginFailed` signal normally only fires
from an actual SDDM session, so this step mainly validates that the
patched QML loads and renders without errors - check its console output
for QML warnings/errors too.

## 5. The real thing, with a rollback plan ready

Only after steps 0-4 all look right:

1. Open a second virtual terminal (Ctrl+Alt+F2) and log in as root there.
   Keep this terminal open and have the rollback command typed out but
   **not yet executed**:
   ```bash
   /home/eduardo/lliurex-access-explainer/scripts/uninstall.sh && systemctl restart sddm
   ```
2. Back on the first VT, apply the full install (plugin + theme patch):
   ```bash
   sudo ./scripts/install.sh
   ```
3. Restart sddm for real:
   ```bash
   sudo systemctl restart sddm
   ```
4. At the login screen, deliberately fail a login (wrong password, or a
   locked test account from step 3) and confirm the new message appears.
5. If the greeter doesn't render, or login is impossible for any reason,
   switch to the second VT and run the rollback command immediately.

## 6. Full round-trip: install → verify → uninstall → verify clean

Before even considering the classroom pilot:

```bash
sudo ./scripts/install.sh
# steps 1-5 above

sudo ./scripts/uninstall.sh
sha256sum /usr/share/sddm/themes/lliurex/Main.qml
# must match sddm-theme-patch/versions.yml's sha256_pristine for the
# currently installed lliurex-sddm-theme version

sudo systemctl restart sddm
# confirm login still works exactly as it did before this project existed
```

Only once this full cycle has been run successfully, more than once, on
this ThinkPad, does it make sense to start planning the classroom pilot.
