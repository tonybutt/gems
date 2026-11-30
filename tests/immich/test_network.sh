#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build apps/immich/network)
r=$(yq 'select(.kind=="HTTPRoute" and .metadata.name=="immich")' <<<"$out")
[ "$(yq '.spec.hostnames[0]' <<<"$r")" = immich.abutt.dev ]
[ "$(yq '.spec.parentRefs[0].sectionName' <<<"$r")" = http ]
[ "$(yq '.spec.rules[0].backendRefs[0].name' <<<"$r"):$(yq '.spec.rules[0].backendRefs[0].port' <<<"$r")" = immich-server:2283 ]
l=$(yq 'select(.kind=="HTTPRoute" and .metadata.name=="immich-lan")' <<<"$out")
[ "$(yq '.spec.hostnames[0]' <<<"$l")" = immich-lan.abutt.dev ]
[ "$(yq '.spec.parentRefs[0].sectionName' <<<"$l")" = https-immich-lan ]
x=$(yq 'select(.kind=="Certificate") | .spec.dnsNames[0]' <<<"$out"); grep -qx immich-lan.abutt.dev <<<"$x"
x=$(yq 'select(.kind=="ReferenceGrant") | .spec.to[0].name' <<<"$out"); grep -qx immich-lan-tls <<<"$x"
g=$(kustomize build infrastructure/configs/cilium | yq 'select(.kind=="Gateway") | .spec.listeners[] | select(.name=="https-immich-lan")')
[ "$(yq '.hostname' <<<"$g")" = immich-lan.abutt.dev ]
[ "$(yq '.tls.certificateRefs[0].name' <<<"$g")/$(yq '.tls.certificateRefs[0].namespace' <<<"$g")" = immich-lan-tls/immich ]
[ "$(yq '.allowedRoutes.namespaces.selector.matchLabels["kubernetes.io/metadata.name"]' <<<"$g")" = immich ]
np=$(yq 'select(.kind=="CiliumNetworkPolicy")' <<<"$out")
roles=$(yq '.. | select(tag=="!!map" and has("gems.abutt.dev/role")) | .["gems.abutt.dev/role"]' <<<"$np"); for role in server ml postgres valkey; do grep -qx $role <<<"$roles"; done
ports=$(yq '.. | select(tag=="!!map" and has("port")) | .port' <<<"$np"); for p in 2283 3003 5432 6379; do grep -qx "$p" <<<"$ports"; done
echo PASS
