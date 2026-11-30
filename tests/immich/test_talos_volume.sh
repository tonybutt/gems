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
# (a) no photos UserVolumeConfig in the generated config
v=$(yq 'select(.kind=="UserVolumeConfig" and .name=="photos")' "$t/m0.yaml")
[ -z "$v" ]
# (b) kernel modules thunderbolt and zfs are loaded
mods=$(yq 'select(.machine) | .machine.kernel.modules[].name' "$t/m0.yaml")
grep -qx thunderbolt <<<"$mods"
grep -qx zfs <<<"$mods"
# (c) schematics: gem-master-0 uses thunderbolt + zfs, cluster default stays vanilla
s0=$(nix eval --impure --raw --expr '(builtins.elemAt (import ./nix/nodes.nix).nodes 0).schematic')
[ "$s0" = 85640eb7fbf50f5798b19dc14a2e446aa40254df0f5df6378b9184bca815002f ]
sd=$(nix eval --impure --raw --expr '(import ./nix/nodes.nix).schematic')
[ "$sd" = 376567988ad370138ad8b2698212367b8edcb69b5fd68c80be1f2ec7d603b4ba ]
# (d) no other talos node file mentions zfs
for f in talos/nodes/*.yaml; do
  if [ "$f" != talos/nodes/gem-master-0.yaml ] && grep -q zfs "$f"; then
    echo "zfs found in $f" >&2
    exit 1
  fi
done
echo PASS
