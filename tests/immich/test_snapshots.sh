#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build apps/immich/snapshots)
grep -q snapshots apps/immich/kustomization.yaml
cj=$(yq 'select(.kind=="CronJob" and .metadata.name=="immich-photos-snapshot")' <<<"$out")
[ "$(yq '.spec.schedule' <<<"$cj")" = "0 4 * * *" ]
[ "$(yq '.spec.concurrencyPolicy' <<<"$cj")" = Forbid ]
pod='.spec.jobTemplate.spec.template'
[ "$(yq "$pod.metadata.labels[\"gems.abutt.dev/role\"]" <<<"$cj")" = snapshot ]
[ "$(yq "$pod.spec.automountServiceAccountToken" <<<"$cj")" = true ]
[ "$(yq "$pod.spec.serviceAccountName" <<<"$cj")" = immich-photos-snapshot ]
[ "$(yq 'select(.kind=="ServiceAccount") | .automountServiceAccountToken' <<<"$out")" = false ]
[ "$(yq "$pod.spec.securityContext.runAsNonRoot" <<<"$cj")" = true ]
[ "$(yq "$pod.spec.securityContext.seccompProfile.type" <<<"$cj")" = RuntimeDefault ]
c="$pod.spec.containers[0]"
[ "$(yq "$c.securityContext.allowPrivilegeEscalation" <<<"$cj")" = false ]
[ "$(yq "$c.securityContext.readOnlyRootFilesystem" <<<"$cj")" = true ]
[ "$(yq "$c.securityContext.capabilities.drop[0]" <<<"$cj")" = ALL ]
yq "$c.image" <<<"$cj" | grep -Eq '@sha256:[0-9a-f]{64}$'
script=$(yq "$c.args[0]" <<<"$cj")
grep -q 'volumeSnapshotClassName: zfs-photos' <<<"$script"
grep -q 'persistentVolumeClaimName: immich-photos' <<<"$script"
grep -q 'gems.abutt.dev/snapshot: immich-photos' <<<"$script"
grep -q -- "-l gems.abutt.dev/snapshot=immich-photos" <<<"$script"
grep -q "1209600" <<<"$script"
[ "$(grep -c 'kubectl delete' <<<"$script")" = 1 ]
role=$(yq 'select(.kind=="Role")' <<<"$out")
[ "$(yq '.rules | length' <<<"$role")" = 1 ]
[ "$(yq '.rules[0].apiGroups | join(",")' <<<"$role")" = snapshot.storage.k8s.io ]
[ "$(yq '.rules[0].resources | join(",")' <<<"$role")" = volumesnapshots ]
[ "$(yq '.rules[0].verbs | join(",")' <<<"$role")" = create,get,list,delete ]
rb=$(yq 'select(.kind=="RoleBinding")' <<<"$out")
[ "$(yq '.subjects[0].name' <<<"$rb")" = immich-photos-snapshot ]
[ "$(yq '.subjects[0].kind' <<<"$rb")" = ServiceAccount ]
[ "$(yq '.roleRef.name' <<<"$rb")" = "$(yq '.metadata.name' <<<"$role")" ]
# busybox date (alpine/k8s) has no "N days ago" and cannot parse ISO "T..Z": script must avoid both
script=$(yq 'select(.kind=="CronJob") | .spec.jobTemplate.spec.template.spec.containers[0].args[0]' <<<"$out")
[ "$(grep -c 'days ago' <<<"$script" || true)" = 0 ]
[ "$(grep -c 'date -u -d "\$ts"' <<<"$script" || true)" = 0 ]
[ "$(grep -c '1209600' <<<"$script")" = 1 ]
# behavioral check of the pruning logic under busybox, when available
if command -v busybox >/dev/null 2>&1; then
  c=$(busybox date -u -d @$(( $(busybox date -u +%s) - 1209600 )) +%Y-%m-%dT%H:%M:%SZ)
  [ -n "$c" ]
fi
echo PASS
