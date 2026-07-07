#!/bin/bash
# uninstall.sh — remove the FD-limit daemon + worker script.
#
#   sudo ./uninstall.sh
#
# The live sysctls are left as-is; they revert to defaults on the next reboot.
# Pass --revert to also reset them now.
set -eu

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="${SRC_DIR}/log"

PLIST_DEST="/Library/LaunchDaemons/io.github.jonahbraun.macos-fd-raise-limit.plist"
SCRIPT_DEST="/usr/local/sbin/fd-limits.sh"

# Append all output to the same datestamped local run log as install.sh (see the
# note there). `log` is gitignored.
exec > >(tee -a "$LOG") 2>&1
echo
echo "===== uninstall.sh @ $(date) ====="

if [ "$(id -u)" -ne 0 ]; then
  echo "uninstall.sh: must run as root — try:  sudo $0" >&2
  exit 1
fi

launchctl bootout system "$PLIST_DEST" 2>/dev/null || true
rm -f "$PLIST_DEST" "$SCRIPT_DEST"
echo "removed ${PLIST_DEST} and ${SCRIPT_DEST}"

if [ "${1:-}" = "--revert" ]; then
  echo "==> reverting sysctls to macOS defaults"
  # Lower maxfilesperproc before maxfiles so we never transiently leave
  # maxfilesperproc > maxfiles (correct-by-construction even if the ceilings in
  # fd-limits.sh were customized above the default maxfiles).
  sysctl -w kern.maxfilesperproc=245760 kern.maxfiles=491520 kern.maxvnodes=263168
else
  echo "live sysctls left in place (revert on reboot, or re-run with --revert)"
fi
