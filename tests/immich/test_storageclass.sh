#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build infrastructure/configs/openebs)
sc=$(yq 'select(.kind=="StorageClass" and .metadata.name=="photos-ssd")' <<<"$out")
[ "$(yq '.provisioner' <<<"$sc")" = openebs.io/local ]
[ "$(yq '.reclaimPolicy' <<<"$sc")" = Retain ]
[ "$(yq '.volumeBindingMode' <<<"$sc")" = WaitForFirstConsumer ]
[ "$(yq '.parameters.hostpath' <<<"$sc")" = /var/mnt/photos ]
x=$(yq '.metadata.annotations["cas.openebs.io/config"]' <<<"$sc"); grep -q 'value: /var/mnt/photos' <<<"$x"
[ "$(yq '.allowedTopologies[0].matchLabelExpressions[0].key' <<<"$sc")" = kubernetes.io/hostname ]
[ "$(yq '.allowedTopologies[0].matchLabelExpressions[0].values[0]' <<<"$sc")" = gem-master-0 ]
[ "$(yq '.metadata.annotations["storageclass.kubernetes.io/is-default-class"] // "false"' <<<"$sc")" = false ]
x=$(yq 'select(.metadata.name=="openebs-hostpath") | .metadata.annotations["storageclass.kubernetes.io/is-default-class"]' <<<"$out"); grep -qx true <<<"$x"
echo PASS
