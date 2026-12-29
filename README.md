# devbox &nbsp; [![bluebuild build badge](https://github.com/kli66/devbox/actions/workflows/build.yml/badge.svg)](https://github.com/kli66/devbox/actions/workflows/build.yml)

A Fedora Silverblue development server with [headless GNOME Remote Login](docs/headless-remote-desktop.md) and optional local niri sessions.

Use a Btrfs root and a Btrfs subvolume for `/var/home`. The image enables Zstandard compression and Snapper home snapshots.

## Headless operation

The system disables suspend and hibernation to keep services reachable between sessions. Screen locking and display blanking remain independent.

Use `tmux` for persistent terminal sessions. The image also includes `git`, OpenSSH clients, `rsync`, `btop`, Syncthing and Restic.

- **Syncthing:** To run before desktop login, use `sudo systemctl enable --now syncthing@kai.service` after creating the `kai` account. Do not also enable the user unit. Configure devices and folders through the loopback web interface. From your laptop, run `ssh -N -L 8384:127.0.0.1:8384 kai@<devbox-ip>` and open `http://127.0.0.1:8384`.
- **Restic:** Configure the backup repository, credentials, schedule and retention on the host. No backups run by default. Keep an independent backup outside the synchronized folders.

## Diagnostics and maintenance

- Cockpit's Metrics page uses local archives with a 14-day retention policy. Use `journalctl -b -1` to inspect the previous boot. Persistent journal limits are 2 GiB, 5 GiB of free space and 30 days.
- Check `journalctl -u devbox-btrfs-scrub.service` for monthly checksum checks. Weekly TRIM runs on supported storage. Neither job schedules a full balance or defragmentation.
- Use `smartctl`, `nvme`, `sensors`, `sar` and `iostat` for hardware and storage diagnostics. `perf` and `hyperfine` support profiling and benchmarking. Select `ccache` or `sccache` per project.
- To forward an individual Wayland application, install Waypipe on the client too. Run `waypipe ssh user@host application` from a local Wayland session.

## Installation

> [!WARNING]  
> [This is an experimental feature](https://www.fedoraproject.org/wiki/Changes/OstreeNativeContainerStable), try at your own discretion.

To rebase an existing atomic Fedora installation to the latest build:

- First rebase to the unsigned image, to get the proper signing keys and policies installed:
  ```
  bootc switch ghcr.io/kli66/devbox:latest
  ```
- Reboot to complete the rebase:
  ```
  systemctl reboot
  ```
- Then rebase to the signed image, like so:
  ```
  bootc switch --enforce-container-sigpolicy ghcr.io/kli66/devbox:latest
  ```
- Reboot again to complete the installation
  ```
  systemctl reboot
  ```

The `latest` tag will automatically point to the latest build. That build will still always use the Fedora version specified in `recipe.yml`, so you won't get accidentally updated to the next major version.

## Maintenance access

SSH, Cockpit and GNOME Remote Login accept clients from `192.168.2.0/24` and authorized Headscale peers on `tailscale0`. No desktop login is required. Keep console access until you verify connectivity.

1. On devbox, sign in locally as `kai`. The image does not create the account or install keys.
2. Copy your client's **public** key to `~/client.pub` on devbox. Run these commands as `kai`:

   ```sh
   install -d -m 700 ~/.ssh
   (umask 077; cat ~/client.pub >> ~/.ssh/authorized_keys)
   chmod 600 ~/.ssh/authorized_keys
   restorecon -RF ~/.ssh
   ```

3. Check `sudo firewall-cmd --info-policy=devbox-lan` and `systemctl is-active firewalld sshd cockpit.socket` after boot. Existing local overrides can survive a rebase.
4. From the LAN, run `ssh kai@<devbox-ip>`. SSH accepts public keys only. Verify the host fingerprint against the local console.
5. Open `https://<devbox-ip>:9090` for Cockpit. Verify the server certificate before entering your local account password. Cockpit uses system authentication, not the SSH key.

If either network changes, update the firewalld policies, SSH `AllowUsers` and the systemd filters for Cockpit and GNOME Remote Desktop together.

### Headscale access from outside the LAN

The image starts `tailscaled` after firewalld. Keep enrollment keys, peer addresses and deployment settings outside the repository.

1. Restrict SSH, Cockpit and RDP to authorized clients in the [Headscale policy](https://headscale.net/stable/ref/policy/). Without a policy, all enrolled peers can attempt authentication.
2. Set `HEADSCALE_URL` to your HTTPS endpoint. Enroll the host with `sudo tailscale up --login-server="$HEADSCALE_URL" --accept-dns=false --accept-routes=false --ssh=false` and approve the registration.
3. Verify that `sudo firewall-cmd --get-zone-of-interface=tailscale0` returns `devbox-ts`. Check `sudo firewall-cmd --info-policy=devbox-ts-in` for the allowed source ranges and ports.
4. Test access from an authorized client. Direct connections and relay fallback use the same tailnet addresses. Check `tailscale status` to see the active path.

### Headless GNOME Remote Login

The image enables the system service. It does not include a private key or RDP password. Provision each host once from the console or over SSH.

1. Check `systemctl status display-manager.service`. If an old local override still selects greetd, run `sudo systemctl enable --force gdm.service` and reboot.
2. Run `sudo devbox-rdp-setup` in an interactive terminal. Choose a separate RDP username and password. Save the displayed SHA-256 certificate fingerprint.
3. In Remmina, connect via RDP to the workstation's LAN address on TCP 3389. Verify the fingerprint before trusting the certificate. Use the RDP credentials first, then sign in at GDM as `kai` with the Linux password.
4. Test a cold boot without a monitor or local login. Verify that you can reconnect after disconnecting. Do not rely on simultaneous local and remote graphical sessions for `kai`.

The setup command reuses the host certificate when you change RDP credentials. Check `sudo grdctl --system status` for service status. If the system waits for disk unlock during boot, remote login cannot start until you unlock it.
## ISO

If build on Fedora Atomic, you can generate an offline ISO with the instructions available [here](https://blue-build.org/how-to/generate-iso/#_top). These ISOs cannot unfortunately be distributed on GitHub for free due to large sizes, so for public projects something else has to be used for hosting.

## Verification

These images are signed with [Sigstore](https://www.sigstore.dev/)'s [cosign](https://github.com/sigstore/cosign). You can verify the signature by downloading the `cosign.pub` file from this repo and running the following command:

```bash
cosign verify --key cosign.pub ghcr.io/kli66/devbox
```
