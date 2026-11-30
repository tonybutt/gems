#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=$(kustomize build apps/immich/postgres)
ss=$(yq 'select(.kind=="StatefulSet" and .metadata.name=="immich-postgres")' <<<"$out")
yq '.spec.template.spec.containers[0].image' <<<"$ss" | grep -Eq '^ghcr.io/immich-app/postgres:.+@sha256:[0-9a-f]{64}$'
[ "$(yq '.spec.template.metadata.labels["gems.abutt.dev/role"]' <<<"$ss")" = postgres ]
[ "$(yq '.spec.template.spec.securityContext.runAsNonRoot' <<<"$ss")" = true ]
[ "$(yq '.spec.template.spec.containers[0].securityContext.readOnlyRootFilesystem' <<<"$ss")" = true ]
[ "$(yq '.spec.volumeClaimTemplates[0].spec.storageClassName' <<<"$ss")" = openebs-hostpath ]
[ "$(yq 'select(.kind=="Service" and .metadata.name=="immich-postgres") | .spec.ports[0].port' <<<"$out")" = 5432 ]
yq -e '.spec.template.spec.volumes[] | select(.name=="etc-postgresql") | .emptyDir' <<<"$ss" >/dev/null
yq -e '.spec.template.spec.containers[0].volumeMounts[] | select(.mountPath=="/etc/postgresql")' <<<"$ss" >/dev/null
f=apps/immich/postgres/secrets/immich-db.encrypted.yaml
[ "$(yq '.metadata.name' "$f")" = immich-db ]
for k in DB_USERNAME DB_PASSWORD DB_DATABASE_NAME; do yq -e ".stringData.$k" "$f" >/dev/null; done
! yq '.stringData[]' "$f" | grep -vq '^ENC\['
echo PASS
