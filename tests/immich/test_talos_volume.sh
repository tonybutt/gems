#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
talosctl gen secrets -o "$t/s.yaml" >/dev/null
talosctl gen config gems https://192.168.86.69:6443 --with-secrets "$t/s.yaml" \
  --config-patch @talos/patches/base.yaml --config-patch @talos/patches/controlplane-delete-node.yaml \
  --config-patch @talos/patches/controlplane.yaml --config-patch @talos/nodes/gem-master-0.yaml \
  --output-types controlplane -o "$t/m0.yaml" >/dev/null
talosctl validate -c "$t/m0.yaml" -m metal >/dev/null
v=$(yq 'select(.kind=="UserVolumeConfig" and .name=="photos")' "$t/m0.yaml")
[ "$(yq '.filesystem.type' <<<"$v")" = xfs ]
[ "$(yq '.provisioning.grow' <<<"$v")" = true ]
m=$(yq '.provisioning.diskSelector.match' <<<"$v")
grep -q 'disk.transport == "usb"' <<<"$m"; grep -q '!system_disk' <<<"$m"
for n in gem-master-1 gem-master-2 gem-worker-0 gem-worker-1; do ! grep -q 'name: photos' "talos/nodes/$n.yaml"; done
grep -q 'photos' nix/talos-configs-check.nix
mods=$(yq 'select(.machine) | .machine.kernel.modules[].name' "$t/m0.yaml")
grep -qx thunderbolt <<<"$mods"
s0=$(nix eval --impure --raw --expr '(builtins.elemAt (import ./nix/nodes.nix).nodes 0).schematic')
[ "$s0" = 383176e2d75a9760ae4026be245113e2fce56e397eb8dcf72dcf1889f9fdc334 ]
sd=$(nix eval --impure --raw --expr '(import ./nix/nodes.nix).schematic')
[ "$sd" = 376567988ad370138ad8b2698212367b8edcb69b5fd68c80be1f2ec7d603b4ba ]
echo PASS
