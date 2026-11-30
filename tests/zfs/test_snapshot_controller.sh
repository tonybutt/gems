#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
d=infrastructure/controllers/snapshot-controller
v=$d/helm-values.yaml
grep -qx '# chart: piraeus-charts/snapshot-controller' $v
grep -qx '# repo: https://piraeus.io/helm-charts/' $v
grep -qx '# namespace: kube-system' $v
grep -qx '# release-name: snapshot-controller' $v
grep -qE '^# version: [0-9]+\.[0-9]+\.[0-9]+$' $v
# re-render must be byte-identical
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
cp $d/manifests/snapshot-controller.yaml "$tmp"
ver=$(sed -n 's/^# version: //p' $v)
helm template snapshot-controller piraeus-charts/snapshot-controller --namespace kube-system -f $v --version "$ver" | cmp -s - "$tmp"
m=$d/manifests/snapshot-controller.yaml
dep=$(yq 'select(.kind=="Deployment" and .metadata.name=="snapshot-controller")' $m)
[ "$(yq '.metadata.namespace' <<<"$dep")" = kube-system ]
[[ "$(yq '.spec.template.spec.containers[0].image' <<<"$dep")" =~ ^registry\.k8s\.io/sig-storage/snapshot-controller:v[0-9]+\.[0-9]+\.[0-9]+ ]]
# group snapshot CRDs are not installed, so the gate must be explicitly off
[ "$(yq '.spec.template.spec.containers[0].args[]' <<<"$dep" | grep -c -- "^--feature-gates=CSIVolumeGroupSnapshot=false$")" = 1 ]
! grep -q "CSIVolumeGroupSnapshot=true" $m
# no_duplicate_crds
[ "$(yq ea '[select(.kind=="CustomResourceDefinition")] | length' $m)" = 0 ]
kustomize build infrastructure/controllers >"$tmp.out"
trap 'rm -f "$tmp" "$tmp.out"' EXIT
for c in volumesnapshots volumesnapshotcontents volumesnapshotclasses; do
  n=$(yq ea "[select(.kind==\"CustomResourceDefinition\" and .metadata.name==\"$c.snapshot.storage.k8s.io\")] | length" "$tmp.out")
  [ "$n" = 1 ]
done
yq '.resources[]' infrastructure/controllers/kustomization.yaml | grep -qx snapshot-controller
[ "$(yq 'select(.kind=="Deployment" and .metadata.name=="snapshot-controller") | .kind' "$tmp.out")" = Deployment ]
echo PASS
