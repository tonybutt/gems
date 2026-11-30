#!/usr/bin/env bash
# Create the `photos` zpool on gem-master-0 via a privileged admin pod.
# Default is plan-only: prints the zpool command. Pass --yes to run it.
# `zpool create -f` is needed because mirror A mixes a 250G and a 240G disk.
# The script's own checks guard against touching the wrong disk: exactly 4
# usbv3 by-path disks, 240-260GB, all blank, and no existing pool `photos`.
set -euo pipefail

CTRL_A="pci-0000:00:0d.0"
CTRL_B="pci-0000:00:14.0"

# port_of PATH: USB port number from "usbv3-0:<port>:".
port_of() {
  local p=${1##*usbv3-0:}
  echo "${p%%:*}"
}

# sorted_for CONTROLLER PATHS...: paths on that controller, sorted by port.
sorted_for() {
  local ctrl=$1 p
  shift
  for p in "$@"; do
    [[ "$p" == *"$ctrl"* ]] && echo "$(port_of "$p") $p"
  done | sort -n | cut -d' ' -f2
}

# pair_disks PATHS...: print "mirror A B mirror C D". Exactly 4 disks.
# Each mirror takes one disk per controller while possible; leftovers pair.
pair_disks() {
  if [ "$#" -ne 4 ]; then
    echo "pair_disks: need exactly 4 disks, got $#" >&2
    return 1
  fi
  local -a a b rest out=()
  mapfile -t a < <(sorted_for "$CTRL_A" "$@")
  mapfile -t b < <(sorted_for "$CTRL_B" "$@")
  while [ "${#a[@]}" -gt 0 ] && [ "${#b[@]}" -gt 0 ]; do
    out+=(mirror "${a[0]}" "${b[0]}")
    a=("${a[@]:1}")
    b=("${b[@]:1}")
  done
  rest=("${a[@]}" "${b[@]}")
  while [ "${#rest[@]}" -ge 2 ]; do
    out+=(mirror "${rest[0]}" "${rest[1]}")
    rest=("${rest[@]:2}")
  done
  if [ "${#out[@]}" -ne 6 ]; then
    echo "pair_disks: could not form 2 mirrors (unknown controller?)" >&2
    return 1
  fi
  echo "${out[*]}"
}

# size_ok BYTES: succeeds when 240-260 GB.
size_ok() {
  [ "$1" -ge 240000000000 ] && [ "$1" -le 260000000000 ]
}

[ -n "${CREATE_POOL_LIB:-}" ] && return 0 2>/dev/null || true

YES=0
case "${1:---plan-only}" in
  --plan-only) ;;
  --yes) YES=1 ;;
  *)
    echo "usage: $0 [--plan-only|--yes]" >&2
    exit 2
    ;;
esac

DIR=$(cd "$(dirname "$0")" && pwd)
NS=zfs-system
POD=zpool-admin
ZPOOL=/usr/local/sbin/zpool
# The Talos host has no lsblk or ls. Discovery runs inside the privileged pod
# through /proc/1/root (host root, via hostPID) and /sys (host sysfs). Only
# zpool runs in the host mount namespace.
HOSTROOT=/proc/1/root

cleanup() { kubectl -n "$NS" delete pod "$POD" --ignore-not-found --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT

pod() { kubectl -n "$NS" exec "$POD" -- "$@"; }
host() { pod nsenter -t 1 -m -- "$@"; }

kubectl get ns "$NS" >/dev/null 2>&1 || kubectl create ns "$NS"
kubectl label ns "$NS" pod-security.kubernetes.io/enforce=privileged --overwrite >/dev/null
kubectl apply -f "$DIR/pool-admin-pod.yaml"
kubectl -n "$NS" wait --for=condition=Ready "pod/$POD" --timeout=180s

if ! pod test -x "$HOSTROOT$ZPOOL"; then
  echo "refusing: $ZPOOL missing on the host; upgrade gem-master-0 with the zfs extension first" >&2
  exit 1
fi

if host "$ZPOOL" list photos >/dev/null 2>&1; then
  echo "refusing: pool photos already exists" >&2
  exit 1
fi

links=$(pod ls "$HOSTROOT/dev/disk/by-path")
disks=()
while IFS= read -r name; do
  [[ "$name" == *-usbv3-* && "$name" != *-part* ]] && disks+=("/dev/disk/by-path/$name")
done <<<"$links"

if [ "${#disks[@]}" -ne 4 ]; then
  echo "refusing: expected exactly 4 usbv3 disks, found ${#disks[@]}" >&2
  exit 1
fi

for d in "${disks[@]}"; do
  dev=$(pod readlink -f "$HOSTROOT$d" | tr -d '\r')
  name=${dev##*/}
  sectors=$(pod cat "/sys/class/block/$name/size" | tr -d '[:space:]')
  size=$((sectors * 512))
  if ! size_ok "$size"; then
    echo "refusing: $d size $size outside 240-260 GB" >&2
    exit 1
  fi
  if grep -qE -- "^$(basename "$d")-part[0-9]+$" <<<"$links"; then
    echo "refusing: $d has partitions" >&2
    exit 1
  fi
  parts=$(pod find "/sys/class/block/$name/" -maxdepth 1 -name "$name?*" -type d)
  if [ -n "$parts" ]; then
    echo "refusing: $d has partitions" >&2
    exit 1
  fi
done

layout=$(pair_disks "${disks[@]}")
# Root dataset is not mounted: Talos root fs is read-only; zfs-localpv mounts volume datasets itself.
cmd="$ZPOOL create -f -m none -o ashift=12 -o autotrim=on -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl photos $layout"
echo "Planned command: $cmd"

if [ "$YES" -ne 1 ]; then
  echo "Plan only. Re-run with --yes to create the pool."
  exit 0
fi

# shellcheck disable=SC2086
host $cmd
host "$ZPOOL" status photos
