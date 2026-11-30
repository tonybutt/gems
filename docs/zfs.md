# ZFS photos runbook

Immich's library moves from the single Sabrent SSD to a ZFS pool named `photos` on gem-master-0. The pool is four disks in two mirrors. Talos loads the ZFS module, a one-shot pod creates the pool, and OpenEBS ZFS LocalPV serves the volumes.

Wiping is irreversible. Work through the steps in order, and stop if a step does not match what it says.

## Before you start

The disks on gem-master-0 are:

| Disk | Size   | Model                 | By-path                                                         |
| ---- | ------ | --------------------- | --------------------------------------------------------------- |
| sda  | 250 GB | Sabrent (photos SSD)  | `/dev/disk/by-path/pci-0000:00:0d.0-usbv3-0:4:1.0-scsi-0:0:0:0` |
| sdb  | 240 GB | Kingston SA400S37240G | `/dev/disk/by-path/pci-0000:00:14.0-usbv3-0:3:1.0-scsi-0:0:0:0` |
| sdc  | 240 GB | Kingston SA400S37240G | `/dev/disk/by-path/pci-0000:00:14.0-usbv3-0:4:1.0-scsi-0:0:0:0` |
| sdd  | 240 GB | Kingston SA400S37240G | `/dev/disk/by-path/pci-0000:00:14.0-usbv3-0:1:1.0-scsi-0:0:0:0` |

1. The Sabrent SSD is on the Thunderbolt port. It currently holds only Immich's empty setup files. It is wiped with the Kingston disks, so back up those files first.
2. Have `talosctl`, `kubectl`, `flux`, and the devshell ready.
3. Create the folder for the backup on the laptop: `mkdir -p ~/zfs-photos-backup`.

## Back up Immich's setup files

1. Stop Flux from applying Immich: `flux suspend kustomization app-immich`.
2. Scale the Immich server to zero: `kubectl -n immich scale deploy/immich-server --replicas=0`.
3. Start a temporary pod on the old library volume. Save this as `photos-setup.yaml` and apply it with `kubectl apply -f photos-setup.yaml`:

   ```yaml
   apiVersion: v1
   kind: Pod
   metadata:
     name: photos-setup
     namespace: immich
   spec:
     restartPolicy: Never
     securityContext:
       runAsNonRoot: true
       runAsUser: 1000
       runAsGroup: 1000
       fsGroup: 1000
       seccompProfile:
         type: RuntimeDefault
     containers:
       - name: copy
         image: ghcr.io/immich-app/immich-server:v3.4.2@sha256:fc880c1bf665b4aab1e74c15e56ab871225989cd546536e6b77e771869af06bd
         command: ["sleep", "3600"]
         securityContext:
           allowPrivilegeEscalation: false
           capabilities:
             drop: ["ALL"]
         volumeMounts:
           - name: library
             mountPath: /data
     volumes:
       - name: library
         persistentVolumeClaim:
           claimName: immich-library
   ```

4. Wait until it runs: `kubectl -n immich wait --for=condition=Ready pod/photos-setup --timeout=120s`.
5. Copy the setup files to the laptop: `kubectl -n immich exec photos-setup -- tar -C /data -cf - . > ~/zfs-photos-backup/immich-setup.tar`.
6. Check the archive lists files: `tar -tf ~/zfs-photos-backup/immich-setup.tar`. If the list is empty, stop and do not continue.
7. Delete the temporary pod: `kubectl -n immich delete pod photos-setup`.

## Talos upgrade

This step loads the ZFS module and removes the photos volume from the node config.

1. Regenerate the node configs from the repo root: `talos-gen configs`.
2. Apply the config to gem-master-0: `apply-gem-master-0`.
3. Reload the devshell: `direnv reload`.
4. Upgrade the node. It reboots: `upgrade-gem-master-0`.
5. Wait for the node to come back: `talosctl -n gem-master-0 health --wait-timeout 10m`.
6. Check the zfs extension is installed: `talosctl -n gem-master-0 get extensions | grep zfs`. Check the module is loaded: `talosctl -n gem-master-0 read /proc/modules | grep zfs`. Check the tools exist: `talosctl -n gem-master-0 ls /usr/local/sbin` lists `zpool`.
7. Check the photos volume is gone: `talosctl -n gem-master-0 get volumestatus`. No photos volume should be listed.

Do not go on to the wipe until steps 5 to 7 pass. `talosctl wipe disk` refuses a disk that is still used as a volume, so a refusal here means the photos volume is not gone yet: stop.

## Wipe the disks

1. Confirm the disk names right before the wipe: `talosctl -n gem-master-0 get disks`.
2. Check that sda is the 250 GB Sabrent, and sdb, sdc and sdd are the 240 GB Kingston disks. If any name or size is different, stop.
3. Wipe only these four disks. This cannot be undone: `talosctl -n gem-master-0 wipe disk sda sdb sdc sdd`.

## Create the pool

The pool has these settings: `ashift=12`, `autotrim=on`, `mountpoint=none` (the Talos root fs is read-only, and zfs-localpv mounts volume datasets itself), and a root dataset with `compression=lz4 atime=off xattr=sa acltype=posixacl`. Its layout is `mirror A B mirror C D`, with the disks given by their by-path names.

1. Print the plan. It changes nothing: `talos/zfs/create-pool.sh --plan-only`.
2. Read the plan. Each mirror should get one disk from controller `pci-0000:00:0d.0` and one from `pci-0000:00:14.0` where possible. Only sda is on `pci-0000:00:0d.0`, so sda pairs with one Kingston disk, and the other two Kingston disks pair together. Check every by-path in the plan against the table above. If one does not match, stop.
3. Create the pool: `talos/zfs/create-pool.sh --yes`. The script passes `-f` to `zpool create` because mirror A mixes 250G and 240G disks.
4. The script prints `zpool status photos` at the end and then deletes the admin pod. Check that every disk and both mirrors say `ONLINE`. Later checks use the pod again, see "Pool health".
5. If create fails with 'cannot mount /photos', the pool exists: run `zfs set mountpoint=none photos` from the admin pod.

## Merge and verify

1. Merge the branch. Flux installs the zfs-localpv engine, the `zfs-photos` StorageClass, and the `zfs-photos` VolumeSnapshotClass.
2. Check the classes: `kubectl get storageclass zfs-photos` and `kubectl get volumesnapshotclass zfs-photos`.
3. Check the ZFS pods are running: `kubectl get pods -A | grep -i zfs`.
4. Resume Immich: `flux resume kustomization app-immich`. Flux prunes the old `immich-library` claim and creates the `immich-photos` PVC (400Gi, `zfs-photos`).
5. Scale the server to zero until the markers are back: `kubectl -n immich scale deploy/immich-server --replicas=0`. Immich has already been set up, so on start it checks for its `.immich` marker files in each folder under /data and exits if they are missing. A server that starts early on the empty volume only crash-loops and writes nothing. Do not set `IMMICH_IGNORE_MOUNT_CHECK_ERRORS`.
6. Start a second temporary pod on the new library volume. Use the same YAML as the backup section, but set `claimName: immich-photos` (the pod name stays `photos-setup`). Apply it with `kubectl apply -f photos-setup.yaml`. This pod is the first consumer, so it also binds the volume.
7. Wait until it runs: `kubectl -n immich wait --for=condition=Ready pod/photos-setup --timeout=120s`.
8. Copy the files back: `kubectl -n immich exec -i photos-setup -- tar -C /data -xf - < ~/zfs-photos-backup/immich-setup.tar`. Check the markers are there: `kubectl -n immich exec photos-setup -- find /data -name .immich`.
9. Delete the temporary pod: `kubectl -n immich delete pod photos-setup`.
10. Start Immich again: `flux reconcile kustomization app-immich --with-source`. This sets the server back to one replica. Check it stays up: `kubectl -n immich get pods`.
11. Delete the old volume. The `immich-library` claim is gone, but its PersistentVolume has reclaim policy Retain and points at the wiped disk: `kubectl get pv | grep immich-library`, then `kubectl delete pv <pv-name>` using the name from that list. Check it is the one with claim `immich/immich-library` and not any other volume.

## Pool health

The admin pod is deleted after pool creation. Start it when you need it, with `kubectl apply -f talos/zfs/pool-admin-pod.yaml` and `kubectl -n zfs-system wait --for=condition=Ready pod/zpool-admin`, and delete it afterwards with `kubectl -n zfs-system delete pod zpool-admin`. Zpool commands run on the host as `kubectl -n zfs-system exec zpool-admin -- nsenter -t 1 -m -- /usr/local/sbin/zpool <args>`.

1. Check the pool: `kubectl -n zfs-system exec zpool-admin -- nsenter -t 1 -m -- /usr/local/sbin/zpool status photos`. A healthy pool says `ONLINE`, all four disks say `ONLINE`, and the error counts are zero.
2. The scrub runs every Sunday at 03:00 from the `zpool-scrub` CronJob in `zfs-system`. Check it with `kubectl -n zfs-system get cronjob zpool-scrub` and `kubectl -n zfs-system get jobs`.
3. Read a scrub's output: `kubectl -n zfs-system logs job/<job-name>`, using a job name from the list above.
4. `DEGRADED` means one disk in a mirror is missing or faulted. The data is still there, because the other disk in that mirror has a full copy. But that mirror now has no spare copy, and a second failure in the same mirror loses the pool. Replace the disk soon.
5. If the error counts are not zero, list the affected files: `kubectl -n zfs-system exec zpool-admin -- nsenter -t 1 -m -- /usr/local/sbin/zpool status -v photos`.

## Replace a failed disk

1. Find the failed disk: `kubectl -n zfs-system exec zpool-admin -- nsenter -t 1 -m -- /usr/local/sbin/zpool status photos`. Look for a disk in state `FAULTED`, `UNAVAIL` or `REMOVED`. Copy its name exactly as it is shown.
2. Plug in the new disk. Find its name with `talosctl -n gem-master-0 get disks`. Then find its by-path link: `talosctl -n gem-master-0 ls /dev/disk/by-path`.
3. Check the disk name is right, then wipe the new disk if it has old data. Use its sdX name from step 2: `talosctl -n gem-master-0 wipe disk sdX`.
4. Replace the disk. `<old>` is the name from step 1, and `<new>` is the by-path name from step 2: `kubectl -n zfs-system exec zpool-admin -- nsenter -t 1 -m -- /usr/local/sbin/zpool replace photos <old> /dev/disk/by-path/<new>`.
5. Watch the resilver until it finishes and the pool says `ONLINE`: `kubectl -n zfs-system exec zpool-admin -- nsenter -t 1 -m -- /usr/local/sbin/zpool status photos`.

## Restore from a snapshot

The CronJob `immich-photos-snapshot` takes a snapshot of `immich-photos` every day at 04:00 and keeps the last 14. Snapshot names look like `immich-photos-YYYYMMDD`.

1. List the snapshots: `kubectl -n immich get volumesnapshots -l gems.abutt.dev/snapshot=immich-photos`.
2. Make a new PVC from the snapshot you want. Save this as `immich-photos-restore.yaml`, put the snapshot name in `dataSource.name`, then run `kubectl apply -f immich-photos-restore.yaml`:

   ```yaml
   apiVersion: v1
   kind: PersistentVolumeClaim
   metadata:
     name: immich-photos-restore
     namespace: immich
   spec:
     accessModes: ["ReadWriteOnce"]
     storageClassName: zfs-photos
     resources:
       requests:
         storage: 400Gi
     dataSource:
       apiGroup: snapshot.storage.k8s.io
       kind: VolumeSnapshot
       name: <snapshot-name>
   ```

3. Copy the files you need from `immich-photos-restore` back into `immich-photos`, using the same tar steps as the backup and the restore above.
4. When you are done, delete the restore PVC: `kubectl -n immich delete pvc immich-photos-restore`.

Do not run `zfs rollback` on the pool to restore the library. It throws away every change made after the snapshot, and destroys every newer snapshot. Use it only if the whole library is lost, and only after you have checked the rollback target.

zfs-photos volumes mount in one pod at a time, so workloads using them need `strategy: Recreate`, and one-off pods that mount the library need the server scaled to 0 first.
