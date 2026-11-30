#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
d=docs/immich.md
for h in "## Fit the disk" "## Apply the Talos change" "## DNS" "## First admin" "## Pixel app" "## Disk space" "## Upgrading the chart" "## Restore"; do grep -qF "$h" $d; done
grep -qF "## Google login" $d
grep -q 'talosctl -n gem-master-0 get volumestatus' $d
grep -q 'talos-gen configs' $d
grep -q '192.168.86.10' $d; grep -q 'immich-lan.abutt.dev' $d
grep -q 'restricted' $d
echo PASS
