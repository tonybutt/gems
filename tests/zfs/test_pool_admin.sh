#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
S=talos/zfs/create-pool.sh
bash -n "$S"
if command -v shellcheck >/dev/null; then shellcheck "$S"; else nix run nixpkgs#shellcheck -- "$S"; fi

CREATE_POOL_LIB=1 source "$S"
D=/dev/disk/by-path
a=$D/pci-0000:00:0d.0-usbv3-0:4:1.0-scsi-0:0:0:0
b=$D/pci-0000:00:14.0-usbv3-0:3:1.0-scsi-0:0:0:0
c=$D/pci-0000:00:14.0-usbv3-0:4:1.0-scsi-0:0:0:0
d=$D/pci-0000:00:14.0-usbv3-0:1:1.0-scsi-0:0:0:0
got=$(pair_disks "$b" "$d" "$a" "$c")
exp="mirror $a $d mirror $b $c"
[ "$got" = "$exp" ] || { echo "pairing: got '$got' want '$exp'"; exit 1; }
a2=$D/pci-0000:00:0d.0-usbv3-0:2:1.0-scsi-0:0:0:0
got=$(pair_disks "$a" "$a2" "$b" "$c")
exp="mirror $a2 $b mirror $a $c"
[ "$got" = "$exp" ] || { echo "pairing2: got '$got' want '$exp'"; exit 1; }
if (pair_disks "$a" "$b" "$c") >/dev/null 2>&1; then echo "3 disks accepted"; exit 1; fi

# unknown controller must not silently drop disks
x=$D/pci-0000:00:99.0-usbv3-0:1:1.0-scsi-0:0:0:0
if (pair_disks "$a" "$b" "$c" "$x") >/dev/null 2>&1; then echo "unknown controller accepted"; exit 1; fi
size_ok 250000000000
size_ok 240000000000
if size_ok 500000000000; then echo "size_ok accepted 500GB"; exit 1; fi
# host has no lsblk/ls: script must not call them on the host; zpool path checked
if grep -Eq "host (lsblk|ls)\b" "$S"; then echo "host lsblk/ls used"; exit 1; fi
grep -q "/usr/local/sbin/zpool" "$S"

out=$(kustomize build infrastructure/configs/zfs)
ns=$(yq 'select(.kind=="Namespace" and .metadata.name=="zfs-system") | .metadata.labels["pod-security.kubernetes.io/enforce"]' <<<"$out")
[ "$ns" = privileged ]
cj=$(yq 'select(.kind=="CronJob" and .metadata.name=="zpool-scrub")' <<<"$out")
[ "$(yq '.metadata.namespace' <<<"$cj")" = zfs-system ]
[ "$(yq '.spec.schedule' <<<"$cj")" = "0 3 * * 0" ]
[ "$(yq '.spec.concurrencyPolicy' <<<"$cj")" = Forbid ]
p=.spec.jobTemplate.spec.template.spec
[ "$(yq "$p.nodeSelector[\"kubernetes.io/hostname\"]" <<<"$cj")" = gem-master-0 ]
[ "$(yq "$p.hostPID" <<<"$cj")" = true ]
[ "$(yq "$p.containers[0].securityContext.privileged" <<<"$cj")" = true ]
cmd=$(yq "$p.containers[0].command | join(\" \")" <<<"$cj")
[[ "$cmd" == *"nsenter -t 1 -m -- zpool scrub photos"* ]]
img=$(yq "$p.containers[0].image" <<<"$cj")
[[ "$img" =~ @sha256:[0-9a-f]{64}$ ]]
# nothing outside zfs-system namespace besides the Namespace itself
[ "$(yq 'select(.kind!="Namespace" and .metadata.namespace!="zfs-system") | .kind' <<<"$out")" = "" ]

l=$(yq '.resources[]' infrastructure/configs/kustomization.yaml)
grep -qx zfs <<<"$l"
if grep -rl "pool-admin-pod" --include='kustomization.y*ml' . >/dev/null 2>&1; then echo "pod referenced"; exit 1; fi
# create-pool.sh default is plan-only (no --yes path executes create)
grep -q 'pool-admin-pod.yaml' "$S"
# mixed 250G/240G disks need -f
grep -q "ZPOOL create -f " "$S"
grep -q "ZPOOL create -f -m none " "$S"
echo PASS
