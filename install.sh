#!/bin/bash
# install.sh — idempotently install & apply the FD/vnode limit raise.
#
#   sudo ./install.sh
#
# Re-runnable: copies overwrite, the daemon is booted-out before bootstrap, and
# sysctl -w to the same value is a no-op. See README.md.
set -eu

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT_SRC="${SRC_DIR}/fd-limits.sh"
PLIST_SRC="${SRC_DIR}/io.github.jonahbraun.macos-fd-raise-limit.plist"
LOG="${SRC_DIR}/log"

SCRIPT_DEST="/usr/local/sbin/fd-limits.sh"
PLIST_DEST="/Library/LaunchDaemons/io.github.jonahbraun.macos-fd-raise-limit.plist"
LABEL="io.github.jonahbraun.macos-fd-raise-limit"

# Append all output (stdout+stderr) to a datestamped local run log, so there's a
# record of what was installed and when. Process substitution (not a plain pipe
# to tee — hence the bash shebang) preserves the script's own exit status. `log`
# is gitignored.
exec > >(tee -a "$LOG") 2>&1
echo
echo "===== install.sh @ $(date) ====="

if [ "$(id -u)" -ne 0 ]; then
  echo "install.sh: must run as root — try:  sudo $0" >&2
  exit 1
fi

for f in "$SCRIPT_SRC" "$PLIST_SRC"; do
  [ -f "$f" ] || { echo "install.sh: missing source file: $f" >&2; exit 1; }
done

echo "==> installing worker script -> ${SCRIPT_DEST}"
# root-owned, not group/other-writable: launchd refuses to run a root program
# that a non-root user could modify.
install -d -o root -g wheel -m 755 /usr/local/sbin

# launchd runs this script as root at every boot, so its containing directory
# must not let a non-root user swap the file. On a stock Apple-Silicon Mac
# /usr/local/sbin is root-owned (Homebrew lives in /opt/homebrew), but assert it
# rather than trust it — refuse (don't silently rewrite ambient perms) if not.
DEST_DIR="$(dirname "$SCRIPT_DEST")"
if [ "$(stat -f '%u' "$DEST_DIR")" -ne 0 ]; then
  echo "install.sh: refusing — ${DEST_DIR} is not root-owned; fix: sudo chown root:wheel ${DEST_DIR}" >&2
  exit 1
fi
if [ -n "$(find "$DEST_DIR" -maxdepth 0 \( -perm -020 -o -perm -002 \))" ]; then
  echo "install.sh: refusing — ${DEST_DIR} is group/other-writable; fix: sudo chmod go-w ${DEST_DIR}" >&2
  exit 1
fi

# install(8) follows a symlink at the destination, so remove any pre-existing
# file/link first (the dir is now asserted root-only, closing the swap window).
rm -f "$SCRIPT_DEST"
install -o root -g wheel -m 755 "$SCRIPT_SRC" "$SCRIPT_DEST"

echo "==> installing LaunchDaemon -> ${PLIST_DEST}"
install -o root -g wheel -m 644 "$PLIST_SRC" "$PLIST_DEST"

# Apply the ceilings NOW, before (re)loading the daemon: if the daemon reload
# flakes (the bootout/bootstrap race below), the live ceilings are still set this
# session — the daemon only exists to re-apply them at future boots. The worker
# exits non-zero if a sysctl was rejected; surface it but don't abort the install
# (we still want the daemon loaded for next boot).
echo "==> applying ceilings now"
"$SCRIPT_DEST" || echo "install.sh: worker returned non-zero (a sysctl may have been rejected) — compare the requested/achieved values above" >&2

# bootout is asynchronous — launchd may still be tearing the old job down when we
# bootstrap the replacement, which fails with "Bootstrap failed: 5: ...". Retry a
# few times to let the teardown drain instead of aborting the whole install.
echo "==> (re)loading daemon ${LABEL}"
launchctl bootout system "$PLIST_DEST" 2>/dev/null || true
for attempt in 1 2 3 4 5; do
  if launchctl bootstrap system "$PLIST_DEST" 2>/dev/null; then
    break
  fi
  if [ "$attempt" -eq 5 ]; then
    echo "install.sh: launchctl bootstrap failed after 5 attempts — check /var/log/fd-limits.log" >&2
    exit 1
  fi
  sleep 1
done

echo "==> verify"
sysctl kern.maxfiles kern.maxfilesperproc kern.maxvnodes
if launchctl print "system/${LABEL}" >/dev/null 2>&1; then
  echo "daemon ${LABEL}: loaded (re-applies at every boot)"
else
  echo "daemon ${LABEL}: NOT loaded — check /var/log/fd-limits.log" >&2
fi
echo "done. Relaunch any running VM so it inherits the new ceilings."
