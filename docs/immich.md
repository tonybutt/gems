# Immich runbook

Immich is the photo backup app for the family phones. It runs in the `immich` namespace on the gems cluster. The library lives on a dedicated USB SSD plugged into gem-master-0. Flux deploys the app, and the manual steps are below, in the order you do them.

## Fit the disk

The library disk is a Sabrent 232.9G USB SSD (serial 2611202508111286). It is blank, and Talos formats it on first use.

1. Plug the SSD into a USB 3.2 port on gem-master-0. The port does not need to be a specific one, because Talos finds the disk by its type and size, not by the port.
2. Do not plug other blank 200-300 GB USB disks into gem-master-0. Talos will claim the first one that matches.

## Apply the Talos change

The Talos change is a user volume that formats the whole SSD as XFS and mounts it at `/var/mnt/photos`.

1. Regenerate the node configs from the repo root with `talos-gen configs`. This writes the new config to `talos/gen/`.
2. Apply the config to gem-master-0 with `apply-gem-master-0`, from the devshell.
3. Check the volume with `talosctl -n gem-master-0 get volumestatus`. The photos volume should show ready and mounted at `/var/mnt/photos`.

If the volume does not show ready, do not merge the Flux change yet. The app will not start until the library disk exists.

## DNS

Two hostnames serve Immich.

- `immich.abutt.dev` goes through the Cloudflare tunnel. The tunnel's wildcard rule for `*.abutt.dev` already sends it to the cluster gateway, so no tunnel change is needed.
- `immich-lan.abutt.dev` goes straight to the cluster on home Wi-Fi. Add one DNS record for it: an A record for `immich-lan.abutt.dev` pointing to `192.168.86.10`, set to DNS only (not proxied).

Some routers block public names that resolve to private addresses. This is called DNS rebinding protection. If `immich-lan.abutt.dev` does not resolve on home Wi-Fi, look for the rebinding setting on the router and allow `immich-lan.abutt.dev` (or `abutt.dev`) as an exception.

## First admin

1. Open `https://immich.abutt.dev` in a browser.
2. Sign up. The first account created becomes the admin.
3. Create a local account for each family member. Logins are local Immich accounts, not Kanidm.

## Google login

Immich reads its login settings from a SOPS-encrypted Secret, `apps/immich/app/secrets/immich-config.encrypted.yaml`. It holds the Google OAuth settings and keeps password login on. The Secret ships with placeholder values, so Google login does not work until you put in the real ones.

1. In Google Cloud Console, set up the OAuth consent screen as External, and add each family member as a test user.
2. Create an OAuth client of type Web application, with these authorised redirect URIs:
   - `https://immich.abutt.dev/auth/login`
   - `https://immich.abutt.dev/user-settings`
   - `https://immich.abutt.dev/api/oauth/mobile-redirect`
3. Put the client ID and secret in with `sops apps/immich/app/secrets/immich-config.encrypted.yaml`. Replace `REPLACE_ME_CLIENT_ID` and `REPLACE_ME_CLIENT_SECRET` inside the `immich.json` value, then save.
4. Commit and push. Flux applies the Secret and Reloader restarts the Immich server.

System settings are now read-only in the admin UI. Change them in the Secret through Git.

Auto-register is off. Create each family account first in Immich, with the same email as their Google account. Google login then links to that account.

## Pixel app

1. Install the Immich app on each Pixel and set the server URL to `https://immich.abutt.dev`.
2. Turn on automatic URL switching. Set the home Wi-Fi SSID to use `https://immich-lan.abutt.dev`, and the tunnel address everywhere else.
3. Turn on background backup for the photos and videos you want kept.
4. Turn off battery optimisation for the Immich app, so Android does not stop the backup.

Uploads over 100MB fail through Cloudflare. The app switches to `immich-lan.abutt.dev` on home Wi-Fi, so large videos upload at home.

## Disk space

The library is about 150G of existing photos. Immich adds thumbnails and some web-friendly video copies, so expect 165-180G used after the import. That leaves about 45-60G free for new photos on the 232.9G disk.

Check the free space from the repo root with:

```sh
kubectl -n immich exec deploy/immich-server -- df -h /data
```

Video transcoding is set to "only when needed", so it does not copy every clip. If the disk gets close to full, move the library to a bigger disk. This is a manual copy of the library folder, then a change to the volume config and a restart of the server.

## Upgrading the chart

1. Bump the chart version in `apps/immich/app/helm-values.yaml`.
2. Render the manifests with `bash scripts/render-helm.sh apps/immich/app/helm-values.yaml`.
3. Run `bash tests/immich/test_render.sh` and `bash tests/immich/test_app.sh`.

The patches target resources by name. If an upgrade renames one, the build fails instead of quietly dropping the patch. Fix the patch target and run the steps again.

## Restore

Immich writes a nightly database dump to `/data/backups`, and keeps the last 14. To restore the database, use the dump from that folder with Immich's restore steps.

There is no off-cluster backup yet. The disk is the only copy of the library, and the phones are the source of truth until off-cluster backup is added. If gem-master-0 or the SSD dies, the library is lost.

If the USB disk drops off, re-plug it and restart the Immich server pod. Immich checks for its marker files at startup and refuses to run without them, so it stops instead of filling the system drive.

## Pod security

The `immich` namespace enforces the Kubernetes `restricted` pod security standard. Every pod runs as non-root with a read-only root filesystem and writable scratch folders. If a pod is rejected, the fallback is to relax the namespace label to `baseline`. Record that change in the runbook when you make it.
