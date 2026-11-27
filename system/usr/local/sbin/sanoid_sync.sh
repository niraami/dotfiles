#!/usr/bin/env bash
# Push the two sanoid-managed datasets to TrueNAS, one syncoid run each (sanoid-truenas-backup#S5-S10).
# Deployed by dotdrop (config-system.yml, profile mia); run by syncoid.service from syncoid.timer.
#
#   sanoid_sync.sh             push both datasets
#   sanoid_sync.sh --dry-run   print the two syncoid commands and the checks, change nothing
#
# Why these flags (all probed on 2026-11-27 against the real NAS):
#   --sendoptions=w                 raw send: the NAS stores the data still encrypted and cannot read it (S8)
#   --no-sync-snap                  push the autosnap_ snapshots sanoid made; syncoid makes none of its own
#   --use-hold                      newest pushed snapshot is held on both sides so the incremental base survives pruning
#   --delete-target-snapshots       NAS history mirrors local retention (S6)
#   --no-privilege-elevation        the NAS user has `zfs allow` rights but no sudo
#   --recvoptions=u                 never mount on the NAS
#   --compress=none                 raw data is already compressed/encrypted; ssh's own cipher is the cost
# Resumable receive is syncoid's default, so an interrupted push continues (S7).
# Exit status is non-zero if either dataset failed, so syncoid.service fails and last-success is not stamped (S10).
set -u -o pipefail

SYNCOID=${SYNCOID:-/usr/bin/syncoid}
NAS_HOST=${NAS_HOST:-10.90.240.1}                  # storage VLAN address (decision D6); pinned in root's known_hosts
NAS_USER=${NAS_USER:-zfsrecv-mia}
KEY=${KEY:-/root/.ssh/id_ed25519_zfsrecv_mia}      # never in a repo (N8)
DEST_ROOT=${DEST_ROOT:-main/Backups/mia}
# explicit allowlist: source dataset -> path under DEST_ROOT. Never --recursive (N1, N2).
DATASETS=("zroot/ROOT/default:ROOT/default" "zroot/data/home:data/home")

DRY=0
case "${1:-}" in
  "") ;;
  --dry-run) DRY=1 ;;
  *) echo "usage: $0 [--dry-run]" >&2; exit 2 ;;
esac

log() { printf '%s sanoid_sync: %s\n' "$(date -u +%FT%TZ)" "$*"; }

if (( ! DRY )); then
  [[ $EUID -eq 0 || ${SANOID_SYNC_TEST:-0} == 1 ]] || { log "must run as root"; exit 2; }   # SANOID_SYNC_TEST: test hook only
  [[ -r $KEY ]]     || { log "no readable key $KEY"; exit 2; }
fi

rc=0
for pair in "${DATASETS[@]}"; do
  src=${pair%%:*}; dst=$DEST_ROOT/${pair#*:}
  cmd=("$SYNCOID"
       --sendoptions=w --no-sync-snap --use-hold --delete-target-snapshots
       --no-privilege-elevation --recvoptions=u --compress=none
       --sshkey="$KEY"
       --sshoption=StrictHostKeyChecking=yes --sshoption=BatchMode=yes --sshoption=IdentitiesOnly=yes
       --sshoption=ConnectTimeout=15 --sshoption=ServerAliveInterval=30 --sshoption=ServerAliveCountMax=4
       "$src" "$NAS_USER@$NAS_HOST:$dst")
  if (( DRY )); then printf '+'; printf ' %q' "${cmd[@]}"; echo; continue; fi
  log "start $src -> $NAS_HOST:$dst"
  if "${cmd[@]}"; then log "ok    $src"; else s=$?; log "FAILED $src (exit $s)"; rc=1; fi
done
(( rc == 0 )) && (( ! DRY )) && log "both datasets pushed"
exit $rc
