#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build apps/immich/app)
for w in server:immich-server ml:immich-machine-learning valkey:immich-valkey; do
  o=$(yq "select((.kind==\"Deployment\" or .kind==\"StatefulSet\") and .metadata.name==\"${w#*:}\")" <<<"$out")
  [ "$(yq '.spec.template.metadata.labels["gems.abutt.dev/role"]' <<<"$o")" = "${w%%:*}" ]
  [ "$(yq '.spec.template.spec.securityContext.runAsNonRoot' <<<"$o")" = true ]
  [ "$(yq '.spec.template.spec.securityContext.seccompProfile.type' <<<"$o")" = RuntimeDefault ]
  for q in '.securityContext.readOnlyRootFilesystem != true' '.securityContext.allowPrivilegeEscalation != false' '.securityContext.capabilities.drop[0] != "ALL"' '(.image | test("@sha256:[0-9a-f]{64}$")) | not'; do
    [ "$(yq "[.spec.template.spec.containers[] | select($q)] | length" <<<"$o")" = 0 ]; done
done
for w in immich-server immich-machine-learning immich-valkey; do
  o=$(yq "select((.kind==\"Deployment\" or .kind==\"StatefulSet\") and .metadata.name==\"${w}\")" <<<"$out")
  n=$(yq "[.spec.template.spec.containers[] | (.envFrom // [])[] | select(.secretRef.name==\"immich-db\")] | length" <<<"$o")
  m=$(yq "[.spec.template.spec.containers[] | (.env // [])[] | select(.valueFrom.secretKeyRef.name==\"immich-db\")] | length" <<<"$o")
  if [ "$w" = immich-server ]; then [ "$n" -ge 1 ]; else [ "$n" = 0 ] && [ "$m" = 0 ]; fi
done
yq 'select(.kind=="Deployment" and .metadata.name=="immich-server") | .spec.template.spec.nodeSelector["kubernetes.io/hostname"]' <<<"$out" | grep -qx gem-master-0
p=$(yq 'select(.kind=="PersistentVolumeClaim" and .metadata.name=="immich-photos")' <<<"$out")
[ "$(yq '.spec.storageClassName' <<<"$p")" = zfs-photos ]
[ "$(yq '.spec.resources.requests.storage' <<<"$p")" = 400Gi ]
[ "$(yq '.spec.accessModes[0]' <<<"$p")" = ReadWriteOnce ]
[ -z "$(yq 'select(.kind=="PersistentVolumeClaim" and .metadata.name=="immich-library") | .kind' <<<"$out" | grep -v "^null$")" ]
yq 'select(.kind=="PersistentVolumeClaim" and .metadata.name=="immich-ml-cache") | .spec.storageClassName' <<<"$out" | grep -qx openebs-hostpath
for w in immich-server immich-machine-learning; do
  o=$(yq "select(.kind==\"Deployment\" and .metadata.name==\"${w}\")" <<<"$out")
  img=$(yq '.spec.template.spec.containers[0].image' <<<"$o")
  [[ "$img" =~ ^ghcr\.io/immich-app/${w}:v3\.4\.2@sha256:[0-9a-f]{64}$ ]]
done
o=$(yq 'select(.kind=="Deployment" and .metadata.name=="immich-machine-learning")' <<<"$out")
rev=$(yq '.spec.template.spec.containers[0].env[] | select(.name=="MACHINE_LEARNING_MODEL_REVISION") | .value' <<<"$o")
[ "$rev" = v2 ]
sec=$(yq 'select(.kind=="Secret" and .metadata.name=="immich-config")' <<<"$out")
[ "$(yq '.stringData | has("immich.json")' <<<"$sec")" = true ]
cf=apps/immich/app/secrets/immich-config.encrypted.yaml
[ "$(yq '.sops | has("age")' "$cf")" = true ]
[ "$(yq '[.stringData[] | select(test("^ENC\[") | not)] | length' "$cf")" = 0 ]
[ "$(yq '.stringData | length' "$cf")" -ge 1 ]
srv=$(yq 'select(.kind=="Deployment" and .metadata.name=="immich-server")' <<<"$out")
[ "$(yq '.spec.template.spec.containers[] | select(.name=="main") | .env[] | select(.name=="IMMICH_CONFIG_FILE") | .value' <<<"$srv")" = /config/immich.json ]
[ "$(yq '.spec.template.spec.containers[] | select(.name=="main") | .volumeMounts[] | select(.mountPath=="/config") | .readOnly' <<<"$srv")" = true ]
cv=$(yq '.spec.template.spec.containers[] | select(.name=="main") | .volumeMounts[] | select(.mountPath=="/config") | .name' <<<"$srv")
[ "$(yq ".spec.template.spec.volumes[] | select(.name==\"${cv}\") | .secret.secretName" <<<"$srv")" = immich-config ]
[ "$(yq '.metadata.annotations["secret.reloader.stakater.com/reload"]' <<<"$srv")" = immich-config ]
for w in immich-machine-learning immich-valkey; do
  o=$(yq "select((.kind==\"Deployment\" or .kind==\"StatefulSet\") and .metadata.name==\"${w}\")" <<<"$out")
  [ "$(yq '[.. | select(tag == "!!str" and . == "immich-config")] | length' <<<"$o")" = 0 ]
done
[ "$(yq '.spec.strategy.type' <<<"$srv")" = Recreate ]
echo PASS
