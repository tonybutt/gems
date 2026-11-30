#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build apps/immich)
[ "$(yq 'select(.kind=="Namespace" and .metadata.name=="immich") | .metadata.labels["pod-security.kubernetes.io/enforce"]' <<<"$out")" = restricted ]
[ "$(yq ea '[select(.kind != "Namespace" and .metadata.namespace != "immich")] | length' <<<"$out")" = 0 ]
k=$(yq '.kind + "/" + .metadata.name' <<<"$out")
for x in StatefulSet/immich-postgres Deployment/immich-server HTTPRoute/immich HTTPRoute/immich-lan PersistentVolumeClaim/immich-library; do grep -qx "$x" <<<"$k"; done
f=clusters/gems/apps/immich.yaml
[ "$(yq '.metadata.name' $f)" = app-immich ]
[ "$(yq '.spec.sourceRef.name' $f)" = app-immich ]
[ "$(yq '.spec.dependsOn[0].name' $f)" = infrastructure-configs ]
[ "$(yq '.spec.decryption.provider' $f)" = sops ]
x=$(yq '.resources[]' clusters/gems/apps/kustomization.yaml); grep -qx immich.yaml <<<"$x"
x=$(yq 'select(.kind=="ArtifactGenerator") | .spec.artifacts[] | select(.name=="app-immich") | .copy[0].from' clusters/gems/artifacts.yaml); grep -qxF '@monorepo/apps/immich/**' <<<"$x"
kustomize build clusters/gems/apps >/dev/null
echo PASS
