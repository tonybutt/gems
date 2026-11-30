#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
d=docs/zfs.md
# line_of prints the first line number containing the fixed string, or nothing
line_of() { awk -v s="$1" 'index($0, s) {print NR; exit}' "$d"; }
need() {
  l=$(line_of "$1")
  if [ -z "$l" ]; then echo "missing in $d: $1" >&2; return 1; fi
  echo "$l"
}
# headings exist and appear in this order
prev=0
for h in "## Before you start" "## Back up Immich's setup files" "## Talos upgrade" "## Wipe the disks" "## Create the pool" "## Merge and verify" "## Pool health" "## Replace a failed disk" "## Restore from a snapshot"; do
  l=$(need "$h")
  [ "$l" -gt "$prev" ]
  prev=$l
done
# commands and facts that must be in the runbook
for c in "talosctl -n gem-master-0 wipe disk" "talos/zfs/create-pool.sh --plan-only" "talos/zfs/create-pool.sh --yes" "zpool status photos" "upgrade-gem-master-0" "direnv reload" "flux suspend kustomization app-immich" "kubectl -n immich scale deploy/immich-server --replicas=0" "talosctl -n gem-master-0 get disks" "talos-gen configs" "apply-gem-master-0" "zpool replace photos" "zfs rollback" "Sabrent" "Kingston" "immich-library" "immich-photos" "zfs-photos" "zpool-scrub" "pci-0000:00:0d.0-usbv3-0:4:1.0-scsi-0:0:0:0"; do
  need "$c" >/dev/null
done
# order_is_safe: wipe only after the Talos upgrade (photos volume gone, zfs loaded) and after the app is stopped
talos_h=$(need "## Talos upgrade")
wipe_h=$(need "## Wipe the disks")
pool_h=$(need "## Create the pool")
merge_h=$(need "## Merge and verify")
backup_h=$(need "## Back up Immich's setup files")
upg=$(need "upgrade-gem-master-0")
apply=$(need "apply-gem-master-0")
disks=$(need "talosctl -n gem-master-0 get disks")
wipe=$(need "talosctl -n gem-master-0 wipe disk")
suspend=$(need "flux suspend kustomization app-immich")
scale=$(need "kubectl -n immich scale deploy/immich-server --replicas=0")
plan=$(need "talos/zfs/create-pool.sh --plan-only")
yes=$(need "talos/zfs/create-pool.sh --yes")
[ "$backup_h" -lt "$talos_h" ]
[ "$suspend" -lt "$scale" ]
[ "$scale" -lt "$talos_h" ]
[ "$talos_h" -lt "$upg" ] && [ "$upg" -lt "$wipe_h" ]
[ "$apply" -lt "$wipe_h" ]
[ "$wipe_h" -lt "$disks" ] && [ "$disks" -lt "$wipe" ] && [ "$wipe" -lt "$pool_h" ]
[ "$pool_h" -lt "$plan" ] && [ "$plan" -lt "$yes" ] && [ "$yes" -lt "$merge_h" ]
# old PV cleanup, extension check, markers restore before server restart, fsGroup in temp pod
for c in "kubectl delete pv" "get extensions | grep zfs" "find /data -name .immich" "fsGroup: 1000"; do need "$c" >/dev/null; done
[ "$(need "kubectl delete pv")" -gt "$(need "flux reconcile kustomization app-immich")" ]
# the admin pod is deleted by create-pool.sh: no exec on it right after, only in later sections
[ "$(need "kubectl -n zfs-system exec zpool-admin")" -gt "$(need "## Pool health")" ]
echo PASS
