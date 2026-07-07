#!/bin/sh
# fd-limits.sh — raise macOS FD/vnode kernel ceilings.
#
# Why: an Apple Virtualization.framework VM that bind-mounts a host directory via
# VirtioFS pins ONE host FD per guest-touched file on that share (a large package
# store dominates) and only releases them on VM teardown — so long or concurrent
# VM sessions climb toward the kernel FD and vnode caps and exhaust the host. This
# raises those caps. See README.md.
#
# Runs at boot via the LaunchDaemon io.github.jonahbraun.macos-fd-raise-limit,
# and is safe to run by hand as root. Setting a sysctl to its current value is a
# no-op, so idempotent.
set -eu

# --- target ceilings (tuned generously for a host with plenty of RAM, e.g. 64 GB) ---
#   maxfilesperproc : single-process open-FD cap   (default 245,760 -> 2x)
#   maxvnodes       : distinct-file cap — the co-limit most people miss. A vnode
#                     is per-FILE (shared by every FD/VM pointing at it), so it
#                     bottlenecks a single heavy VM at ~the distinct files it
#                     touches. Raising maxfilesperproc WITHOUT this barely helps.
#                                                    (default 263,168 -> ~4x)
#   maxfiles        : system-wide FD cap            (default 491,520 -> 8x,
#                     i.e. 8x per-proc => headroom for ~8 maxed VMs)
MAXFILESPERPROC=491520
MAXVNODES=1048576
MAXFILES=3932160

rc=0
/usr/sbin/sysctl -w \
  "kern.maxfiles=${MAXFILES}" \
  "kern.maxfilesperproc=${MAXFILESPERPROC}" \
  "kern.maxvnodes=${MAXVNODES}" || rc=$?

# Log what actually took effect, not just what we asked for. If one key is ever
# rejected at boot (e.g. a future macOS making kern.maxvnodes boot-only), sysctl
# still applies the others AND the LaunchDaemon still reports "loaded" — so the
# daemon's state is NOT a success signal; the read-back "achieved" trio is. We
# capture the failure (rc) instead of aborting before this log, then still exit
# non-zero so a partial apply is visible (achieved != requested). See README.
now="$(/bin/date '+%Y-%m-%dT%H:%M:%S%z')"
echo "fd-limits [${now}]: requested maxfiles=${MAXFILES} maxfilesperproc=${MAXFILESPERPROC} maxvnodes=${MAXVNODES}"
echo "fd-limits [${now}]: achieved  maxfiles=$(/usr/sbin/sysctl -n kern.maxfiles) maxfilesperproc=$(/usr/sbin/sysctl -n kern.maxfilesperproc) maxvnodes=$(/usr/sbin/sysctl -n kern.maxvnodes)"

exit "$rc"
