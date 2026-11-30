#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
v=infrastructure/controllers/openebs/helm-values.yaml
m=infrastructure/controllers/openebs/manifests/openebs.yaml
[ "$(sed -n 2p $v)" = "# version: 4.4.0" ]
[ "$(yq '.engines.local.zfs.enabled' $v)" = true ]
# render_is_current: same command as scripts/render-helm.sh, without writing/staging
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
helm template openebs openebs/openebs --namespace openebs -f $v --version 4.4.0 > "$tmp"
cmp -s "$tmp" $m
[ "$(yq 'select(.kind=="CSIDriver" and .metadata.name=="zfs.csi.openebs.io") | .metadata.name' $m)" = zfs.csi.openebs.io ]
[ "$(yq 'select(.kind=="DaemonSet") | .spec.template.spec.containers[].image' $m | grep -c zfs-driver)" -ge 1 ]
[ "$(yq 'select(.kind=="CustomResourceDefinition" and .metadata.name=="zfsvolumes.zfs.openebs.io") | .metadata.name' $m)" = zfsvolumes.zfs.openebs.io ]
[ "$(yq 'select(.kind=="DaemonSet" and .metadata.name=="openebs-zfs-localpv-node") | .spec.template.spec.nodeSelector["kubernetes.io/hostname"]' $m)" = gem-master-0 ]
# no new StorageClasses, no snapshot CRDs rendered
[ "$(yq 'select(.kind=="StorageClass") | .metadata.name' $m | grep -c .)" = 0 ]
# hostpath provisioner unchanged vs HEAD
h=$(mktemp); trap 'rm -f "$tmp" "$h"' EXIT
git show HEAD:$m > "$h"
sel='select(.metadata.name == "openebs-localpv-provisioner") | select(.kind != null)'
[ "$(yq -o=json -I=0 "$sel" $m | grep -c Deployment)" -ge 1 ]
[ "$(yq -o=json -I=0 "$sel" $m)" = "$(yq -o=json -I=0 "$sel" "$h")" ]
# each snapshot CRD exactly once (openebs-crds is the single source; prune:true would delete them otherwise)
for c in volumesnapshots volumesnapshotcontents volumesnapshotclasses; do
  [ "$(yq "select(.kind==\"CustomResourceDefinition\" and .metadata.name==\"$c.snapshot.storage.k8s.io\") | .metadata.name" $m | grep -c .)" = 1 ]
done
# exactly one snapshot-controller: the chart's embedded sidecar is removed by kustomize patch
ob=$(mktemp); trap 'rm -f "$tmp" "$h" "$ob"' EXIT
kustomize build infrastructure/controllers/openebs >"$ob"
[ "$(yq 'select(.kind=="Deployment" and .metadata.name=="openebs-zfs-localpv-controller") | .spec.template.spec.containers[].name' "$ob" | grep -c '^snapshot-controller$' || true)" = 0 ]
[ "$(yq 'select(.kind=="Deployment" and .metadata.name=="openebs-zfs-localpv-controller") | .spec.template.spec.containers[].name' "$ob" | grep -c '^csi-snapshotter$')" = 1 ]
# Talos root is read-only outside /var: keys hostPath must live under /var, never /home
kp=$(yq 'select(.kind=="DaemonSet" and .metadata.name=="openebs-zfs-localpv-node") | .spec.template.spec.volumes[] | select(.name=="encr-keys") | .hostPath.path' $m)
[ "$kp" = /var/openebs/zfs-keys ]
! yq 'select(.kind=="DaemonSet") | .spec.template.spec.volumes[].hostPath.path' $m | grep -q "^/home"
# host zfs wrapper chroots into the host, so host libc is used (no glibc/musl mismatch)
[ "$(yq 'select(.kind=="ConfigMap" and .metadata.name=="openebs-zfspv-bin") | .data.zfs' $m | grep -c '/usr/local/sbin/zfs')" -ge 1 ]
echo PASS
