#!/usr/bin/env bash
#
# collect_login_evidence.sh
#
# Read-only, machine-wide evidence collector for analysing login
# failures on LliureX clients joined to EDU.GVA.ES via SSSD.
#
# diagnose_login_wifigva.sh answers "why can't THIS user log in right
# now". This script instead gathers everything needed to compare login
# behaviour across several machines over a time window, into a single
# .tar.gz per machine that can be copied off (e.g. with scp) and
# analysed elsewhere.
#
# MAKES NO CHANGES to the system: it only reads logs, service status,
# package versions and configuration. It never restarts a service and
# never touches the network beyond DNS lookups and a short TCP connect
# test to the domain controllers. Every command has a timeout.
#
# What it collects (one text file per item inside the archive):
#   00  run metadata (host, time, root or not, options)
#   01  LliureX version, OS, tracked package versions, Main.qml sha256
#       (live + backup) vs. sddm-theme-patch/versions.yml
#   02  clock and time sync (Kerberos fails on clock skew)
#   03  network: addresses, routes, DNS, domain controller SRV records
#       and TCP reachability (88/kerberos, 389/ldap)
#   04  identity: nsswitch, sssd service state, sanitized sssd.conf
#       (no passwords/secrets), sssd cache file timestamps
#   05  login attempts: sddm + PAM journal, auth.log, last, lastb
#   06  sssd journal, including backend offline/online transitions
#   07  sssd log files (root only, last lines of each)
#   08  n4d / AccessExplainer journal, lliurex-access-control lists
#   99  summary counts (no usernames)
#
# PRIVACY: the archive contains real usernames (students, often minors)
# and IP addresses. Keep it off the repo and off shared storage, and
# anonymize anything quoted from it. The archive is created mode 0600.
#
# Usage:
#   sudo ./collect_login_evidence.sh [--since TIME] [--user NAME] [--out DIR]
#   ./collect_login_evidence.sh -h | --help
#
#   --since TIME  start of the time window, anything `date -d` accepts
#                 (default: "7 days ago"), e.g. "2026-12-14 08:00"
#   --user NAME   also run getent/id for this user and add a per-user
#                 filtered view of the login logs (optional)
#   --out DIR     where to write the .tar.gz (default: current directory)
#
# Works without root, but then sssd logs, sssd.conf, lastb and part of
# the journal are unreadable (recorded as such in the archive). When run
# through sudo or pkexec, the archive is chowned to the invoking user so it can be
# copied off without root.
#
# Example, from another machine:
#   ssh -t user@host 'sudo /usr/share/lliurex-access-explainer/diagnose/collect_login_evidence.sh --since "3 days ago" --out /tmp'
#   scp user@host:/tmp/login-evidence-*.tar.gz .
#
set -uo pipefail

SCRIPT_VERSION="1"
DOMAIN="EDU.GVA.ES"
SINCE_IN="7 days ago"
TARGET_USER=""
OUT_DIR="."

show_help() {
    sed -n '2,/^set -uo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) show_help; exit 0 ;;
        --since) SINCE_IN="${2:?--since needs a value}"; shift 2 ;;
        --user) TARGET_USER="${2:?--user needs a value}"; shift 2 ;;
        --out) OUT_DIR="${2:?--out needs a value}"; shift 2 ;;
        *) echo "Unknown argument: $1 (see --help)" >&2; exit 1 ;;
    esac
done

if ! SINCE="$(date -d "$SINCE_IN" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"; then
    echo "Cannot parse --since '$SINCE_IN'" >&2
    exit 1
fi
if [[ ! -d "$OUT_DIR" || ! -w "$OUT_DIR" ]]; then
    echo "Output directory '$OUT_DIR' does not exist or is not writable" >&2
    exit 1
fi

IS_ROOT=0
[[ "$(id -u)" -eq 0 ]] && IS_ROOT=1
# Who asked for this run: sudo sets SUDO_USER, pkexec sets PKEXEC_UID.
INVOKER="${SUDO_USER:-}"
[[ -z "$INVOKER" && -n "${PKEXEC_UID:-}" ]] && INVOKER="uid ${PKEXEC_UID}"
[[ -z "$INVOKER" ]] && INVOKER="$(id -un)"
HOST="$(hostname)"
STAMP="$(date '+%Y%m%d-%H%M%S')"
NAME="login-evidence-${HOST}-${STAMP}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

umask 077
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
DEST="$WORK/$NAME"
mkdir -p "$DEST"

# run FILE TIMEOUT CMD...: append "$ CMD", its output and exit status.
run() {
    local file="$DEST/$1" secs="$2"; shift 2
    {
        printf '$ %s\n' "$*"
        timeout "$secs" "$@" 2>&1
        printf '[exit %s]\n\n' "$?"
    } >>"$file"
}
# runsh FILE TIMEOUT 'shell snippet': same, for pipelines.
runsh() {
    local file="$DEST/$1" secs="$2" snippet="$3"
    {
        printf '$ %s\n' "$snippet"
        timeout "$secs" bash -c "$snippet" 2>&1
        printf '[exit %s]\n\n' "$?"
    } >>"$file"
}
note() { printf '%s\n' "$2" >>"$DEST/$1"; }
need_root() { [[ $IS_ROOT -eq 1 ]] || { note "$1" "(skipped: needs root) $2"; return 1; }; }
has() { command -v "$1" >/dev/null 2>&1; }
step() { printf '  %s\n' "$1" >&2; }

echo "Collecting login evidence on $HOST since $SINCE (root: $([[ $IS_ROOT -eq 1 ]] && echo yes || echo no))" >&2
[[ $IS_ROOT -eq 0 ]] && echo "  WARNING: not root - sssd logs, sssd.conf, lastb and part of the journal will be missing." >&2

#--------------------------------------------------------------- 00
step "00 metadata"
{
    echo "collector_version: $SCRIPT_VERSION"
    echo "host: $HOST"
    echo "collected_at: $(date --iso-8601=seconds)"
    echo "since: $SINCE (from '$SINCE_IN')"
    echo "running_as_root: $IS_ROOT"
    echo "invoked_by: $INVOKER"
    echo "target_user: ${TARGET_USER:-<none>}"
    echo "uptime: $(uptime)"
    echo "boot_time: $(uptime -s 2>/dev/null)"
    # Coverage: the window can't go further back than what each source
    # still holds (journal retention, weekly auth.log rotation, ...).
    echo "oldest_journal_boot: $(timeout 60 journalctl --list-boots --no-pager 2>/dev/null | head -n 1)"
    echo "auth_log_files:" /var/log/auth.log*
    echo "wtmp_files:" /var/log/wtmp*
} >"$DEST/00-meta.txt"

#--------------------------------------------------------------- 01
step "01 versions"
F=01-versions.txt
has lliurex-version && run $F 30 lliurex-version
run $F 5 uname -a
run $F 5 cat /etc/os-release
# shellcheck disable=SC2016  # ${...} is dpkg-query's format, not shell
run $F 10 dpkg-query -W -f='${Package} ${Version} ${Status}\n' \
    lliurex-sddm-theme n4d n4d-lliurex-access-control qml-module-edupals-n4d \
    lliurex-access-explainer sssd sssd-ad sssd-krb5 sssd-tools libpam-sss sddm
runsh $F 10 'sha256sum /usr/share/sddm/themes/lliurex/Main.qml /var/backups/lliurex-access-explainer/* 2>&1'
for yml in "$REPO_ROOT/sddm-theme-patch/versions.yml" /usr/share/lliurex-access-explainer/sddm-theme-patch/versions.yml; do
    if [[ -f "$yml" ]]; then
        runsh $F 10 "python3 - '$yml' <<'PYEOF'
import hashlib, sys, yaml
live = '/usr/share/sddm/themes/lliurex/Main.qml'
try:
    sha = hashlib.sha256(open(live, 'rb').read()).hexdigest()
except OSError as exc:
    sys.exit(f'cannot read {live}: {exc}')
for e in yaml.safe_load(open(sys.argv[1]))['supported_versions']:
    if sha == e['sha256_patched']:
        print('live Main.qml: CURRENT patch of', sys.argv[1]); break
    if sha == e['sha256_pristine']:
        print('live Main.qml: PRISTINE (not patched)'); break
    if sha in (e.get('sha256_previous_patched') or []):
        print('live Main.qml: OLDER patch, upgradable by install.sh'); break
else:
    print('live Main.qml: UNKNOWN state (see docs/CHECK_SDDM_VERSION.md)')
PYEOF"
        break
    fi
done

#--------------------------------------------------------------- 02
step "02 time"
F=02-time.txt
run $F 10 date --iso-8601=seconds
run $F 10 timedatectl status
run $F 10 timedatectl timesync-status
has chronyc && run $F 10 chronyc tracking

#--------------------------------------------------------------- 03
step "03 network"
F=03-network.txt
run $F 10 ip -brief address
run $F 10 ip route
has nmcli && run $F 15 nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device
has resolvectl && run $F 15 resolvectl status
run $F 5 cat /etc/resolv.conf
DC_HOSTS=""
if has dig; then
    lc_domain="${DOMAIN,,}"
    run $F 15 dig +short +time=3 +tries=1 SRV "_ldap._tcp.${lc_domain}"
    run $F 15 dig +short +time=3 +tries=1 SRV "_kerberos._tcp.${lc_domain}"
    DC_HOSTS="$(timeout 15 dig +short +time=3 +tries=1 SRV "_ldap._tcp.${lc_domain}" 2>/dev/null | awk '{print $4}' | sed 's/\.$//' | sort -u | head -n 3)"
fi
if [[ -n "$DC_HOSTS" ]]; then
    for dc in $DC_HOSTS; do
        for port in 88 389; do
            runsh $F 8 "timeout 5 bash -c '</dev/tcp/$dc/$port' && echo 'tcp $dc:$port reachable' || echo 'tcp $dc:$port NOT reachable'"
        done
    done
else
    note $F "(no domain controller SRV records resolved - DNS or network problem?)"
fi

#--------------------------------------------------------------- 04
step "04 identity"
F=04-identity.txt
runsh $F 5 "grep -E '^\s*(passwd|group|shadow):' /etc/nsswitch.conf"
run $F 10 systemctl status sssd --no-pager -l
run $F 5 systemctl is-enabled sssd
has sssctl && need_root $F "sssctl domain-status" && run $F 20 sssctl domain-status "$DOMAIN"
if need_root $F "sanitized sssd.conf"; then
    # Keep structure and behaviour-relevant keys; drop anything that
    # could hold a secret.
    runsh $F 5 "cat /etc/sssd/sssd.conf /etc/sssd/conf.d/*.conf 2>/dev/null | grep -viE '(pass|authtok|secret|key|token)' | grep -vE '^\s*(#|;|$)'"
    run $F 5 ls -la --time-style=full-iso /var/lib/sss/db/
fi
if [[ -n "$TARGET_USER" ]]; then
    run $F 20 getent passwd "$TARGET_USER"
    run $F 20 id "$TARGET_USER"
fi

#--------------------------------------------------------------- 05
step "05 login attempts (journal may take a while)"
F=05-logins.txt
# Long windows (months) over a multi-GB journal can take minutes.
run $F 600 journalctl --since "$SINCE" --no-pager -o short-iso -u sddm
run 05-pam-journal.txt 900 journalctl --since "$SINCE" --no-pager -o short-iso -g 'pam_sss|pam_unix|pam_lliurex|sddm-helper|Authentication failure|authentication failure'
# auth.log rotates weekly: read every rotated copy, oldest first.
runsh $F 120 "for f in \$(ls -r /var/log/auth.log* 2>/dev/null); do zgrep -hE 'pam_sss|sddm|authentication failure' \"\$f\"; done"
for w in /var/log/wtmp.1 /var/log/wtmp; do
    [[ -f "$w" ]] && run $F 30 last -F -w -x -f "$w" --since "$SINCE"
done
if need_root $F "lastb"; then
    for b in /var/log/btmp.1 /var/log/btmp; do
        [[ -f "$b" ]] && run $F 30 lastb -F -w -f "$b" --since "$SINCE"
    done
fi
if [[ -n "$TARGET_USER" ]]; then
    runsh "05-logins-${TARGET_USER}.txt" 60 "grep -hF -- '$TARGET_USER' '$DEST/05-logins.txt' '$DEST/05-pam-journal.txt'"
fi

#--------------------------------------------------------------- 06
step "06 sssd journal"
F=06-sssd-journal.txt
run $F 600 journalctl --since "$SINCE" --no-pager -o short-iso -u sssd

#--------------------------------------------------------------- 07
step "07 sssd log files"
F=07-sssd-logs.txt
if need_root $F "/var/log/sssd"; then
    run $F 5 ls -la --time-style=full-iso /var/log/sssd/
    mkdir -p "$DEST/07-sssd-logs"
    # Current logs: last 200k lines each (debug_level can make them
    # huge). Rotated copies: as-is, unless one is over 50 MB.
    for log in /var/log/sssd/*.log; do
        [[ -f "$log" ]] || continue
        tail -n 200000 "$log" >"$DEST/07-sssd-logs/$(basename "$log")" 2>&1
    done
    for log in /var/log/sssd/*.log.*; do
        [[ -f "$log" ]] || continue
        if [[ $(stat -c %s "$log") -le 52428800 ]]; then
            cp -p "$log" "$DEST/07-sssd-logs/"
        else
            note $F "(skipped, over 50 MB) $log"
        fi
    done
fi

#--------------------------------------------------------------- 08
step "08 n4d / access control"
F=08-n4d-access.txt
run $F 10 systemctl is-active n4d
# n4d logs every RPC call (tens of MB over months); drop the routine
# polling noise and keep plugin output, errors and service events.
runsh $F 600 "journalctl --since '$SINCE' --no-pager -o short-iso -u n4d | grep -vE '\"POST /|Executing Core\\.(get_n4d_id|register_client|get_variable|get_methods|variable_exists) |calling ShutdownerManager\\.is_cron_enabled'"
ACL_DIR=/etc/lliurex-access-control
if [[ -d "$ACL_DIR" ]]; then
    run $F 5 ls -laR --time-style=full-iso "$ACL_DIR"
    for f in "$ACL_DIR"/cdc-info "$ACL_DIR"/users-lists/* "$ACL_DIR"/groups-lists/* "$ACL_DIR"/login.*.deny; do
        [[ -f "$f" ]] && run $F 5 cat "$f"
    done
fi
[[ -f /etc/lliurex-access-explainer/display_seconds.conf ]] && run $F 5 cat /etc/lliurex-access-explainer/display_seconds.conf

#--------------------------------------------------------------- 99
step "99 summary"
count() { grep -ciE -- "$2" "$DEST/$1" 2>/dev/null || true; }
{
    echo "Counts since $SINCE (no usernames). Raw lines are in the other files."
    echo
    echo "Journal PAM lines (05-pam-journal.txt):"
    echo "  pam_sss authentication failure: $(grep -iE 'pam_sss' "$DEST/05-pam-journal.txt" 2>/dev/null | grep -ciE 'authentication failure')"
    echo "  pam_sss user not known: $(count 05-pam-journal.txt 'User not known')"
    echo "  pam_sss permission denied (account phase): $(grep -iE 'pam_sss' "$DEST/05-pam-journal.txt" 2>/dev/null | grep -ciE 'permission denied')"
    echo "  pam_sss auth info unavailable: $(count 05-pam-journal.txt 'cannot retrieve authentication info|authinfo unavail|Authentication service cannot')"
    echo "  pam_sss authentication failures by PAM service (sddm = login screen;"
    echo "  sudo/kde/polkit = already logged-in users, not login failures):"
    grep -iE 'pam_sss.*authentication failure' "$DEST/05-pam-journal.txt" 2>/dev/null | grep -oE 'pam_sss\([^)]*\)' | sort | uniq -c | sort -rn | sed 's/^/    /'
    echo "  pam_sss failures per month:"
    grep -iE 'pam_sss.*authentication failure' "$DEST/05-pam-journal.txt" 2>/dev/null | grep -E '^[0-9]{4}-' | cut -c1-7 | sort | uniq -c | sed 's/^/    /'
    echo "sddm login failures (ERROR_AUTHENTICATION, wrong credentials or rejected account): $(count 05-logins.txt 'ERROR_AUTHENTICATION')"
    # sddm logs ERROR_INTERNAL "Process crashed" twice per event; most are
    # the session being killed by a shutdown/reboot, not a failed login.
    internal_events=$(( $(count 05-logins.txt 'ERROR_INTERNAL') / 2 ))
    internal_at_stop=$(grep -A4 'ERROR_INTERNAL' "$DEST/05-logins.txt" 2>/dev/null | grep -c 'Stopping Simple Desktop Display Manager' || true)
    echo "sddm ERROR_INTERNAL events (sddm-helper crashed): ~${internal_events}, of which ${internal_at_stop} right before sddm was stopped (shutdown/reboot with a session open)"
    echo "sddm ERROR_AUTHENTICATION per month:"
    grep 'ERROR_AUTHENTICATION' "$DEST/05-logins.txt" 2>/dev/null | grep -E '^[0-9]{4}-' | cut -c1-7 | sort | uniq -c | sed 's/^/    /'
    echo "sssd backend went offline: $(count 06-sssd-journal.txt 'Backend is offline')"
    echo "sssd backend came online: $(count 06-sssd-journal.txt 'Backend is online')"
    if [[ -d "$DEST/07-sssd-logs" ]]; then
        echo "Kerberos KDC errors in sssd logs:"
        grep -rhoE 'KRB5KDC_ERR_[A-Z_]+|KRB5KRB_AP_ERR_[A-Z_]+|Clock skew too great' "$DEST/07-sssd-logs" 2>/dev/null | sort | uniq -c | sed 's/^/  /'
    fi
    echo "AccessExplainer explanations requested by the greeter (explain_login_failure calls): $(count 08-n4d-access.txt 'AccessExplainer.explain_login_failure')"
    echo "sssd debug_level values (0 = Kerberos KDC errors are NOT logged): $(grep -hoE 'debug_level *= *[0-9]+' "$DEST/04-identity.txt" 2>/dev/null | sort | uniq -c | tr -s ' ' | tr '\n' ';')"
    echo "graphical/console sessions opened (last, tty*): $(grep -vE '^(reboot|runlevel|shutdown)' "$DEST/05-logins.txt" 2>/dev/null | grep -cE '^[^ ]+ +tty[0-9]' || true)"
    echo "reboots (last): $(grep -cE '^reboot ' "$DEST/05-logins.txt" 2>/dev/null || true)"
} >"$DEST/99-summary.txt"

#---------------------------------------------------------- archive
ARCHIVE="$(cd "$OUT_DIR" && pwd)/${NAME}.tar.gz"
tar -C "$WORK" -czf "$ARCHIVE" "$NAME"
chmod 600 "$ARCHIVE"
# Give the archive back to whoever invoked us: sudo sets SUDO_USER,
# pkexec sets PKEXEC_UID.
OWNER="${SUDO_USER:-${PKEXEC_UID:-}}"
if [[ $IS_ROOT -eq 1 && -n "$OWNER" ]]; then
    chown "$OWNER" "$ARCHIVE" 2>/dev/null || true
fi
echo "Done: $ARCHIVE ($(du -h "$ARCHIVE" | cut -f1))" >&2
echo "It contains real usernames - keep it private and out of the repo." >&2
