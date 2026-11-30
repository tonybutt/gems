#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build infrastructure/configs/openebs)

sc=$(yq 'select(.kind=="StorageClass" and .metadata.name=="zfs-photos")' <<<"$out")
[ -n "$sc" ]
[ "$(yq '.provisioner' <<<"$sc")" = zfs.csi.openebs.io ]
[ "$(yq '.reclaimPolicy' <<<"$sc")" = Retain ]
[ "$(yq '.volumeBindingMode' <<<"$sc")" = WaitForFirstConsumer ]
[ "$(yq '.allowVolumeExpansion' <<<"$sc")" = true ]
[ "$(yq '.parameters.poolname' <<<"$sc")" = photos ]
[ "$(yq '.parameters.fstype' <<<"$sc")" = zfs ]
[ "$(yq '.parameters.recordsize' <<<"$sc")" = 1M ]
[ "$(yq '.parameters.compression' <<<"$sc")" = lz4 ]
[ "$(yq '.parameters.dedup' <<<"$sc")" = off ]
[ "$(yq '.parameters.thinprovision' <<<"$sc")" = yes ]
[ "$(yq '.allowedTopologies[0].matchLabelExpressions[0].key' <<<"$sc")" = kubernetes.io/hostname ]
[ "$(yq '.allowedTopologies[0].matchLabelExpressions[0].values[0]' <<<"$sc")" = gem-master-0 ]
[ "$(yq '.metadata.annotations["storageclass.kubernetes.io/is-default-class"] // "false"' <<<"$sc")" = false ]

vsc=$(yq 'select(.kind=="VolumeSnapshotClass" and .metadata.name=="zfs-photos")' <<<"$out")
[ -n "$vsc" ]
[ "$(yq '.driver' <<<"$vsc")" = zfs.csi.openebs.io ]
[ "$(yq '.deletionPolicy' <<<"$vsc")" = Delete ]

photos_ssd=$(yq 'select(.kind=="StorageClass" and .metadata.name=="photos-ssd")' <<<"$out")
[ -z "$photos_ssd" ]
[ ! -e infrastructure/configs/openebs/storageclass-photos-ssd.yaml ]

defaults=$(yq 'select(.kind=="StorageClass" and .metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name' <<<"$out")
[ "$defaults" = openebs-hostpath ]

echo PASS
