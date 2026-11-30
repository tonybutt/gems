#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
f=scripts/talos-gen.sh
# every NODES-entry read has 4 variables (name ip type schematic)
reads=$(grep -E "IFS=':' read -r .* <<< \"\\\$node\"" "$f")
[ "$(wc -l <<<"$reads")" = 3 ]
while IFS= read -r l; do
  vars=$(sed -E "s/.*read -r (.*) <<<.*/\1/" <<<"$l")
  [ "$(wc -w <<<"$vars")" = 4 ] || { echo "FAIL: $l"; exit 1; }
done <<<"$reads"
# node loop uses the per-node schematic for the install image
loop=$(sed -n '/Generate per-node configs/,/Generate talosconfig/p' "$f")
grep -q 'metal-installer/\$schematic:v\$TALOS_VERSION' <<<"$loop"
! grep -q 'TALOS_SCHEMATIC' <<<"$loop"
# talosconfig generation keeps the shared schematic
grep -q 'metal-installer/\$TALOS_SCHEMATIC:v' "$f"
# packages.nix emits the 4th field, resolved per node
nodes=$(nix eval --impure --raw --expr '
  let n = import ./nix/nodes.nix;
  in builtins.concatStringsSep " " (map (x: "${x.name}:${x.ip}:${x.type}:${x.schematic or n.schematic}") n.nodes)')
grep -q 'gem-master-0:192.168.86.35:controlplane:383176e2d75a9760ae4026be245113e2fce56e397eb8dcf72dcf1889f9fdc334' <<<"$nodes"
grep -q 'gem-worker-1:192.168.86.33:worker:376567988ad370138ad8b2698212367b8edcb69b5fd68c80be1f2ec7d603b4ba' <<<"$nodes"
grep -q 'n.schematic or nodes.schematic' nix/packages.nix
grep -q 'node.schematic or nodeConfig.schematic' nix/shell.nix
echo PASS
