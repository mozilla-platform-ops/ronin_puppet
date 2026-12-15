#!/bin/bash
# Reset root's LaunchServices database when it grows past a threshold.
#
# Every task registers its Firefox.app under a new /opt/worker/tasks/task_<id>/
# path in root's database and nothing removes it. runningboardd resolves each
# new process's bundle against that database on a serial queue, so once it
# holds tens of thousands of stale registrations, every process launch waits
# behind it and a whole xpcshell run stalls on one busy core.
#
# Usage: lsdb-reset.sh check <threshold_mb>   exit 0 = under threshold
#        lsdb-reset.sh reset                  move the database aside, reboot
set -u

dv="$(getconf DARWIN_USER_DIR)com.apple.LaunchServices.dv"
aside=/var/root/lsdb-aside

# The live store is the newest one; older OS versions leave stores with other
# numbers behind (e.g. -1080-v2), and the "(…~)" files are backups.
live_db() {
  local f newest=""
  for f in "$dv"/com.apple.LaunchServices-*.csstore; do
    [ -f "$f" ] || continue
    case "$f" in *'~'*) continue ;; esac
    if [ -z "$newest" ] || [ "$f" -nt "$newest" ]; then newest=$f; fi
  done
  echo "$newest"
}

case "${1:-}" in
  check)
    # A reset in the last day means the new database should be small; never
    # reset twice in a row, so something unexpected can't cause a reboot loop.
    if [ -n "$(find "$aside" -maxdepth 0 -mtime -1 2>/dev/null)" ]; then exit 0; fi
    db=$(live_db)
    [ -n "$db" ] || exit 0
    size_mb=$(( $(stat -f %z "$db") / 1048576 ))
    [ "$size_mb" -lt "$2" ]
    ;;
  reset)
    db=$(live_db)
    echo "lsdb-reset: $db is $(( $(stat -f %z "$db") / 1048576 )) MB, moving $dv to $aside and rebooting"
    rm -rf "$aside"
    if ! mv "$dv" "$aside"; then
      # Don't reboot or fail puppet (the worker waits on a clean run).
      echo "lsdb-reset: mv failed, leaving the database in place" >&2
      exit 0
    fi
    touch "$aside"
    # The daemons hold the old database open; a reboot makes them build a new one.
    shutdown -r now
    ;;
  *)
    echo "usage: $0 check <threshold_mb> | reset" >&2
    exit 64
    ;;
esac
