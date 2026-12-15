#!/usr/bin/env bash

set -e

# Run as root
# Running repeatedly will not create duplicate entries

if [ "$EUID" -ne 0 ]; then
  echo "Please run as root!"
  exit 1
fi

# Function to execute the sqlite3 queries.
#
# A 5s busy timeout makes sqlite wait out a transiently-locked TCC.db instead
# of failing immediately with "database is locked (5)". This happens when
# puppet runs at boot while cltbld's autologin session is still initializing
# and the system briefly holds a write lock on the user TCC.db — without the
# timeout that race fails the whole puppet apply (and fires a failure email),
# even though a retry 60s later succeeds. The timeout is a cap, not a fixed
# delay: sqlite returns the instant the lock frees, so the normal unlocked path
# is not slowed. 5s comfortably covers the brief session-startup lock while
# keeping the worst-case wait bounded on these CI hosts; a genuinely stuck lock
# still fails (after 5s) so real problems are surfaced.
execute_query() {
    local db_path=$1
    local query=$2
    sudo sqlite3 -cmd ".timeout 5000" "$db_path" "$query"
}

SEMAPHORE_FILE="/var/tmp/semaphore/tcc-perms-applied"

# cltbld's per-user TCC database. macOS 27 moved it out of ~/Library into a
# containermanagerd data container that tccd owns, e.g.
#   /private/var/containers/Data/ProtectedSystem/<UUID>/Data/Library/Application Support/com.apple.TCC/TCC.db
# and migrates the old DB there on first boot; the legacy path is never
# recreated. Prefer the container whenever it exists -- a leftover legacy file
# on 27 would accept writes that tccd ignores -- and fall back to the legacy
# path on 14/15/26.
resolve_user_tcc_db() {
    local legacy="/Users/cltbld/Library/Application Support/com.apple.TCC/TCC.db"
    local container
    container=$(find /private/var/containers/Data/ProtectedSystem \
        -path "*/Data/Library/Application Support/com.apple.TCC/TCC.db" \
        -user cltbld 2>/dev/null | head -n 1)
    if [ -n "$container" ]; then
        echo "$container"
    else
        echo "$legacy"
    fi
}

# Overridable so the defer path can be exercised without a SIP-on host.
: "${USER_TCC_DB:=$(resolve_user_tcc_db)}"

# How long to wait for cltbld's user TCC database to become writable before
# giving up and deferring to a later puppet run.
: "${USER_DB_WAIT_SECS:=60}"

# Can we actually open cltbld's user TCC database for writing?
#
# Two distinct failures hide behind "no":
#   database is locked (5)  -- transient, cltbld's autologin session is still
#                              starting. execute_query's 5s busy timeout covers
#                              the short version of this.
#   authorization denied    -- TCC itself is refusing. This is what a puppet run
#                              spawned from the org.mozilla.worker-runner
#                              LaunchDaemon hits: it has no user-session TCC
#                              domain, so sqlite3 cannot touch the user DB no
#                              matter how long it waits. An SSH-driven run works
#                              because it inherits sshd's domain.
# BEGIN IMMEDIATE acquires the write lock without modifying anything, and the
# ROLLBACK releases it -- so this proves both "TCC will let us open it" and "the
# database is not locked", without writing to TCC.db.
user_db_writable() {
    sudo sqlite3 -cmd ".timeout 5000" "$USER_TCC_DB" \
        "BEGIN IMMEDIATE; ROLLBACK;" >/dev/null 2>&1
}

# Wait briefly for the user DB, then defer rather than fail.
#
# This script runs under `set -e`, so any sqlite3 failure used to abort it with
# a non-zero exit. Puppet turned that into a failed Exec, run-puppet.sh saw
# "^Error:" and retried the whole apply every 60s -- and worker-runner.sh calls
# run-puppet.sh synchronously before starting the worker, so the host never took
# a task. On a SIP-enabled host, where the LaunchDaemon path can never get the
# TCC domain, that is not a retry, it is a permanent wedge: macmini-m4-84 sat
# there from 2026-04-15 to 2026-08-11 with 102k denials and no worker.
#
# Deferring instead means puppet succeeds, the worker starts, and the grants are
# reapplied by a later run that does have the domain. The semaphore is
# deliberately NOT written on this path, so `--check` keeps failing and the
# script keeps being retried until it genuinely succeeds.
wait_for_user_db_or_defer() {
    local waited=0
    while ! user_db_writable; do
        if [ "$waited" -ge "$USER_DB_WAIT_SECS" ]; then
            echo "WARNING: cannot write ${USER_TCC_DB} after ${USER_DB_WAIT_SECS}s." >&2
            echo "WARNING: skipping TCC grants this run; no semaphore written, so the" >&2
            echo "WARNING: next puppet run will retry. Not failing the run -- doing so" >&2
            echo "WARNING: blocks worker startup (see worker-runner.sh)." >&2
            exit 0
        fi
        sleep 5
        waited=$(( waited + 5 ))
    done
    if [ "$waited" -gt 0 ]; then
        echo "User TCC database became writable after ${waited}s."
    fi
}

# Read a binary's cdhash, or echo nothing if it cannot be read. codesign's
# failure output is fed to awk, so a missing binary yields empty, not an error.
cdhash_for_binary() {
    codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}'
}

# Binaries whose TCC entries are cdhash-anchored, and therefore need their
# grants rewritten whenever the binary changes.
CDHASH_ANCHORED_BINARIES=(
    /usr/local/bin/start-worker
    /usr/local/bin/generic-worker-multiuser
)

# Fingerprint of the cdhash-anchored binaries, recorded in the semaphore so that
# swapping one of them re-runs this script rather than leaving a stale csreq
# behind. Both a version bump and moving a pool onto Developer-ID-signed builds
# change these cdhashes. Getting this wrong is silent: TCC stores the stale
# grant row happily and then ignores it at policy evaluation time, so captures
# come back blank/denied while the row still sits in the DB looking correct.
worker_binary_fingerprint() {
    local bin
    for bin in "${CDHASH_ANCHORED_BINARIES[@]}"; do
        printf '%s %s\n' "$bin" "$(cdhash_for_binary "$bin")"
    done
}

# Idempotence check used as puppet's `unless` for this script: already applied
# AND applied against the binaries currently on disk.
if [ "${1:-}" = "--check" ]; then
    [ -f "$SEMAPHORE_FILE" ] || exit 1
    [ "$(worker_binary_fingerprint)" = "$(cat "$SEMAPHORE_FILE")" ] || exit 1
    exit 0
fi

# Build a TCC csreq blob (cdhash-anchored code requirement) for a given binary.
# The csreq format is:
#   FADE0C00 00000028 00000001 00000008 00000014 <20-byte cdhash>
# Echoes the SQL X'...' literal, or empty string if cdhash cannot be read.
#
# We capture cdhashes at runtime because ad-hoc-signed binaries
# (start-worker, generic-worker-multiuser) have cdhashes that change with
# every binary version bump. Hardcoding produced stale csreq blobs that
# TCC silently rejected — the grant row was stored but ignored at policy
# evaluation, manifesting as `NotAllowedError` in mediacapture-streams
# tests despite the user-DB entry appearing to exist.
csreq_for_binary() {
    local bin_path=$1
    local cdhash
    cdhash=$(cdhash_for_binary "$bin_path")
    if [ -z "$cdhash" ]; then
        echo "WARNING: could not read cdhash for ${bin_path}; skipping its TCC entries" >&2
        return 0
    fi
    printf "X'fade0c0000000028000000010000000800000014%s'" "$cdhash"
}

# Detect SIP state. On SIP-off hosts (existing pre-PR prod m4 fleet) we still
# need to write the system TCC DB directly via sqlite3 — preserves the
# behavior these workers have always had. On SIP-on hosts (the new
# SIP-compatible fleet) those writes silently fail; the equivalent
# system-level grants come from the org.mozilla.ci-tcc-pppc MDM profile
# deployed via SimpleMDM instead.
SIP_DISABLED=false
if csrutil status 2>/dev/null | grep -qi "disabled"; then
    SIP_DISABLED=true
fi

# Get the macOS version
macos_version=$(sw_vers -productVersion)
macos_major_version=$(echo "$macos_version" | cut -d'.' -f1)
macos_minor_version=$(echo "$macos_version" | cut -d'.' -f2)

# Define the queries for different macOS versions
queries_10_15_user=(
    "REPLACE INTO access VALUES('kTCCServiceAppleEvents','/usr/libexec/sshd-keygen-wrapper',1,1,1,X'fade0c000000003c0000000100000006000000020000001d636f6d2e6170706c652e737368642d6b657967656e2d7772617070657200000000000003',NULL,0,'com.apple.systemevents',X'fade0c000000003400000001000000060000000200000016636f6d2e6170706c652e73797374656d6576656e7473000000000003',NULL,1666043382);"
)

queries_10_15_system=(
    "REPLACE INTO access VALUES('kTCCServiceSystemPolicyAllFiles','/usr/sbin/sshd',1,1,1,NULL,NULL,NULL,'UNUSED',NULL,0,1612998569);"
    "REPLACE INTO access VALUES('kTCCServicePostEvent','com.apple.screensharing.agent',0,1,1,NULL,NULL,NULL,'UNUSED',NULL,0,1613096512);"
    "REPLACE INTO access VALUES('kTCCServiceScreenCapture','com.apple.screensharing.agent',0,1,1,NULL,NULL,NULL,'UNUSED',NULL,0,1613096512);"
    "REPLACE INTO access VALUES('kTCCServiceAccessibility','/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/AE.framework/Versions/A/Support/AEServer',1,0,1,NULL,NULL,NULL,'UNUSED',NULL,0,1613096512);"
    "REPLACE INTO access VALUES('kTCCServiceSystemPolicyAllFiles','/usr/libexec/sshd-keygen-wrapper',1,1,1,X'fade0c000000003c0000000100000006000000020000001d636f6d2e6170706c652e737368642d6b657967656e2d7772617070657200000000000003',NULL,NULL,'UNUSED',NULL,0,1613151623);"
    "REPLACE INTO access VALUES('kTCCServiceDeveloperTool','com.apple.Terminal',0,0,1,NULL,NULL,NULL,'UNUSED',NULL,0,1613151749);"
    "REPLACE INTO access VALUES('kTCCServiceScreenCapture','/bin/bash',1,1,1,X'fade0c000000002c0000000100000006000000020000000e636f6d2e6170706c652e62617368000000000003',NULL,NULL,'UNUSED',NULL,0,1630007351);"
    "REPLACE INTO access VALUES('kTCCServiceScreenCapture','com.apple.Terminal',0,1,1,X'fade0c000000003000000001000000060000000200000012636f6d2e6170706c652e5465726d696e616c000000000003',NULL,NULL,'UNUSED',NULL,0,1695227249);"
)

queries_11_12_13=(
    "REPLACE INTO access VALUES('kTCCServiceScreenCapture','/bin/bash',1,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,1705002326);"
    "REPLACE INTO access VALUES('kTCCServiceScreenCapture','com.apple.Terminal',0,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,1705002339);"
    "REPLACE INTO access VALUES('kTCCServiceSystemPolicyAllFiles','/usr/libexec/sshd-keygen-wrapper',1,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,1705002842);"
    "REPLACE INTO access VALUES('kTCCServiceSystemPolicyAllFiles','/usr/sbin/sshd',1,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,1705002869);"
)

# macOS 14/15 user-DB entries — written on every host. Root can always
# write user TCC DBs in cltbld's home regardless of SIP state.
queries_14_user=(
    "REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceAppleEvents','/usr/libexec/sshd-keygen-wrapper',1,2,3,1,X'fade0c000000003c0000000100000006000000020000001d636f6d2e6170706c652e737368642d6b657967656e2d7772617070657200000000000003',NULL,0,'com.apple.systemevents',X'fade0c000000003400000001000000060000000200000016636f6d2e6170706c652e73797374656d6576656e7473000000000003',NULL,1724935189,NULL,NULL,'UNUSED',1724935189);"
)

# macOS 14/15 system-DB entries — written ONLY when SIP is disabled.
# On SIP-on hosts the equivalent grants are supplied by the
# org.mozilla.ci-tcc-pppc MDM profile (SystemPolicyAllFiles for sshd /
# sshd-keygen-wrapper). ScreenCapture cannot be expressed in PPPC on
# macOS 15 (ErrorCode 22), so it stays SIP-off-only here.
queries_14_system=(
    "REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','/bin/bash',1,2,4,1,X'fade0c000000002c0000000100000006000000020000000e636f6d2e6170706c652e62617368000000000003',NULL,0,'UNUSED',NULL,0,1712861877,NULL,NULL,'UNUSED',0);"
    "REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','com.apple.Terminal',0,2,4,1,X'fade0c000000003000000001000000060000000200000012636f6d2e6170706c652e5465726d696e616c000000000003',NULL,0,'UNUSED',NULL,0,1712861890,NULL,NULL,'UNUSED',0);"
    "REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceSystemPolicyAllFiles','/usr/libexec/sshd-keygen-wrapper',1,2,4,1,X'fade0c000000003c0000000100000006000000020000001d636f6d2e6170706c652e737368642d6b657967656e2d7772617070657200000000000003',NULL,0,'UNUSED',NULL,0,1710355061,NULL,NULL,'UNUSED',1710355061);"
    "REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceSystemPolicyAllFiles','/usr/sbin/sshd',1,2,4,1,X'fade0c000000002c0000000100000006000000020000000e636f6d2e6170706c652e73736864000000000003',NULL,0,'UNUSED',NULL,0,1712862105,NULL,NULL,'UNUSED',0);"
)

# Dynamically-csreq'd entries for ad-hoc-signed worker binaries. Microphone
# always goes to user DB (no SIP impact). ScreenCapture goes to system DB on
# SIP-off (matches the legacy fleet's prior behavior so existing prod m4
# workers don't regress) and to user DB on SIP-on as a best-effort fallback
# while we wait on Developer ID signing
# (https://github.com/taskcluster/taskcluster/issues/7413).
start_worker_csreq=$(csreq_for_binary /usr/local/bin/start-worker)
gw_multiuser_csreq=$(csreq_for_binary /usr/local/bin/generic-worker-multiuser)

if [ -n "$start_worker_csreq" ]; then
    queries_14_user+=("REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceMicrophone','/usr/local/bin/start-worker',1,2,2,1,${start_worker_csreq},NULL,NULL,'UNUSED',NULL,0,1733939621,NULL,NULL,'UNUSED',0);")
    if [ "$SIP_DISABLED" = "true" ]; then
        queries_14_system+=("REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','/usr/local/bin/start-worker',1,2,4,1,${start_worker_csreq},NULL,0,'UNUSED',NULL,0,1733939636,NULL,NULL,'UNUSED',0);")
    else
        queries_14_user+=("REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','/usr/local/bin/start-worker',1,2,4,1,${start_worker_csreq},NULL,0,'UNUSED',NULL,0,1733939636,NULL,NULL,'UNUSED',0);")
    fi
fi

if [ -n "$gw_multiuser_csreq" ]; then
    queries_14_user+=("REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceMicrophone','/usr/local/bin/generic-worker-multiuser',1,2,2,1,${gw_multiuser_csreq},NULL,NULL,'UNUSED',NULL,0,1776863417,NULL,NULL,'UNUSED',0);")
    if [ "$SIP_DISABLED" = "true" ]; then
        queries_14_system+=("REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','/usr/local/bin/generic-worker-multiuser',1,2,4,1,${gw_multiuser_csreq},NULL,0,'UNUSED',NULL,0,1776863417,NULL,NULL,'UNUSED',0);")
    else
        queries_14_user+=("REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','/usr/local/bin/generic-worker-multiuser',1,2,4,1,${gw_multiuser_csreq},NULL,0,'UNUSED',NULL,0,1776863417,NULL,NULL,'UNUSED',0);")
    fi
fi

# macOS 10.15 has a 12-column access table. Under the multiuser engines the
# worker binaries, not /bin/bash, are the responsible process for task
# processes, so they need the same grants as on 14+.
for anchored in "start-worker:${start_worker_csreq}" "generic-worker-multiuser:${gw_multiuser_csreq}"; do
    bin="/usr/local/bin/${anchored%%:*}"
    csreq="${anchored#*:}"
    [ -n "$csreq" ] || continue
    queries_10_15_system+=("REPLACE INTO access VALUES('kTCCServiceScreenCapture','${bin}',1,1,1,${csreq},NULL,NULL,'UNUSED',NULL,0,1765800000);")
    queries_10_15_user+=("REPLACE INTO access VALUES('kTCCServiceMicrophone','${bin}',1,1,1,${csreq},NULL,NULL,'UNUSED',NULL,0,1765800000);")
done

# Execute the appropriate queries based on the macOS version
if [[ "$macos_major_version" -eq 10 && "$macos_minor_version" -eq 15 ]]; then
    wait_for_user_db_or_defer
    for query in "${queries_10_15_user[@]}"; do
        execute_query "$USER_TCC_DB" "$query"
    done
    for query in "${queries_10_15_system[@]}"; do
        execute_query "/Library/Application Support/com.apple.TCC/TCC.db" "$query"
    done
elif [[ "$macos_major_version" -eq 11 || "$macos_major_version" -eq 12 || "$macos_major_version" -eq 13 ]]; then
    for query in "${queries_11_12_13[@]}"; do
        execute_query "/Library/Application Support/com.apple.TCC/TCC.db" "$query"
    done
elif [[ "$macos_major_version" -eq 14 || "$macos_major_version" -eq 15 || "$macos_major_version" -eq 26 || "$macos_major_version" -eq 27 ]]; then
    wait_for_user_db_or_defer
    for query in "${queries_14_user[@]}"; do
        execute_query "$USER_TCC_DB" "$query"
    done
    # System-DB writes only on SIP-off hosts. On SIP-on hosts the equivalent
    # grants come from the org.mozilla.ci-tcc-pppc MDM profile.
    if [ "$SIP_DISABLED" = "true" ]; then
        for query in "${queries_14_system[@]}"; do
            execute_query "/Library/Application Support/com.apple.TCC/TCC.db" "$query"
        done
    fi
else
    echo "Unsupported macOS version: $macos_version"
    exit 1
fi

echo "Permissions updated successfully."
mkdir -p "$(dirname "$SEMAPHORE_FILE")"
worker_binary_fingerprint > "$SEMAPHORE_FILE"
