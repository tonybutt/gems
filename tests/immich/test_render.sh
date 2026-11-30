#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
v=apps/immich/app/helm-values.yaml; m=apps/immich/app/manifests/immich.yaml
grep -q '^# chart: ' $v; grep -Eq '^# version: [0-9]+\.[0-9]+\.[0-9]+$' $v
grep -q '^# namespace: immich$' $v; grep -q '^# release-name: immich$' $v
t=$(mktemp); trap 'rm -f "$t"' EXIT; cp $m "$t"
bash scripts/render-helm.sh $v >/dev/null
cmp -s "$t" $m
for d in immich-server immich-machine-learning; do
  [ "$(yq "select(.kind==\"Deployment\" and .metadata.name==\"$d\") | .metadata.name" $m)" = "$d" ]; done
[ -n "$(yq 'select((.kind=="Deployment" or .kind=="StatefulSet") and .metadata.name=="immich-valkey") | .metadata.name' $m)" ]
[ "$(yq 'select(.kind=="Service" and .metadata.name=="immich-server") | .spec.ports[0].port' $m)" = 2283 ]
! yq '.metadata.name' $m | grep -qi postgres
s='select(.kind=="Deployment" and .metadata.name=="immich-server") | .spec.template.spec'
yq "$s | .containers[0].env[] | select(.name==\"DB_HOSTNAME\") | .value" $m | grep -qx immich-postgres
yq "$s | .volumes[] | .persistentVolumeClaim.claimName" $m | grep -qx immich-library
echo PASS
