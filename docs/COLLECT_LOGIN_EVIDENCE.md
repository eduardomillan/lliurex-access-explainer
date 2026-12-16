# Collecting login evidence from client machines

[`diagnose/collect_login_evidence.sh`](../diagnose/collect_login_evidence.sh)
gathers, read-only, everything needed to analyse how logins actually
behave on a LliureX client over a time window, and packs it into one
`.tar.gz` per machine. It complements
[`diagnose/diagnose_login_wifigva.sh`](../diagnose/diagnose_login_wifigva.sh),
which answers "why can't *this* user log in *right now*": the collector
is for comparing several machines over weeks or months, e.g. to see how
often logins really fail, why, and whether the explanations shown by
`AccessExplainer` match what PAM/SSSD logged.

## What it collects

| File in the archive | Content |
|---|---|
| `00-meta.txt` | Host, time, root or not, options, and how far back each log source actually goes |
| `01-versions.txt` | LliureX version, tracked package versions, live `Main.qml` sha256 vs. `versions.yml` (current / older / pristine / unknown patch) |
| `02-time.txt` | Clock and time sync - Kerberos fails on clock skew, which looks like a wrong password |
| `03-network.txt` | Addresses, routes, DNS, domain controller SRV records, TCP reachability to them (88, 389) |
| `04-identity.txt` | `nsswitch`, `sssd` state, sanitized `sssd.conf` (no passwords/keys/tokens), SSSD cache timestamps |
| `05-logins.txt` | `sddm` journal, `auth.log` (all rotated copies), `last`, `lastb` |
| `05-pam-journal.txt` | Every `pam_sss`/`pam_unix`/`sddm-helper` journal line in the window |
| `06-sssd-journal.txt` | `sssd` journal, including backend offline/online transitions |
| `07-sssd-logs/` | `/var/log/sssd/*` (root only) |
| `08-n4d-access.txt` | `n4d` journal without the routine RPC polling noise, `lliurex-access-control` lists |
| `99-summary.txt` | Counts only, no usernames: PAM failures by type and per month, SSSD offline events, `AccessExplainer` explanations, sessions, reboots |

It makes no changes: no service restarts, no writes outside the output
directory, and every command has a timeout. The only network traffic is
DNS lookups and a short TCP connect test to the domain controllers.

## Running it

Run it as root for a complete picture. Without root it still works, but
SSSD log files, `sssd.conf`, `lastb` and (unless the user is in the `adm`
group) the system journal are missing; `00-meta.txt` records this.

`--since` takes anything `date -d` accepts. For the real picture of a
school year, start at the first day of classes:

```bash
sudo ./diagnose/collect_login_evidence.sh --since 2026-09-08 --out /tmp
```

`--user NAME` additionally runs `getent`/`id` for that user and writes a
per-user view of the login lines.

The window cannot go further back than the logs themselves: the
`systemd` journal is normally the longest source (months), `auth.log`
rotates weekly and keeps about four weeks, `wtmp`/`btmp` rotate
monthly or yearly. Check `oldest_journal_boot` in `00-meta.txt` before
drawing conclusions about the early part of the window.

### On a remote machine, over SSH

The script is standalone, so it does not need the package installed on
the target:

```bash
scp diagnose/collect_login_evidence.sh user@host:/tmp/
ssh -t user@host 'sudo bash /tmp/collect_login_evidence.sh --since 2026-09-08 --out /tmp'
scp 'user@host:/tmp/login-evidence-*.tar.gz' .
ssh user@host 'rm -f /tmp/collect_login_evidence.sh /tmp/login-evidence-*.tar.gz'
```

`ssh -t` is needed so `sudo` can ask for the password. When run through
`sudo`, the archive is chowned to the invoking user, so `scp` works
without root. Prefer SSH key authentication (`ssh-copy-id user@host`)
over typing or sharing passwords.

### Locally, with a graphical password prompt

On a desktop session, `pkexec` asks for the password in a polkit
dialog instead of the terminal, and the archive is still handed back to
the invoking user:

```bash
pkexec "$PWD/diagnose/collect_login_evidence.sh" --since 2026-09-08 --out /tmp
```

### On a machine without network access to the analyst

Run it locally and write straight to a USB stick:

```bash
sudo ./diagnose/collect_login_evidence.sh --since 2026-09-08 --out /media/$USER/<stick>
```

## Privacy

The archive contains real usernames (students, often minors), IP
addresses and login times. Treat it as personal data:

- never commit it (`login-evidence-*` is in `.gitignore`) and never
  upload it to shared or public storage;
- the archive is created with mode `0600`;
- anonymize anything quoted from it in issues, docs or commit messages
  (`99-summary.txt` is safe to share: it only holds counts);
- delete the copies from the client machines once analysed.

## Checking the script

It must pass `shellcheck` with no findings - see
[TESTING.md](TESTING.md#shell-scripts-shellcheck).
