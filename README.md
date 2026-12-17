# Tailscale on UniFi access points

Run Tailscale on a UniFi access point and reach its SSH service from your tailnet. Optionally advertise one IPv4 subnet. This unofficial installer selects a Tailscale 1.106.6 package using the kernel architecture and the BusyBox ELF class and byte order.

| AP | Firmware | Package | Lab result |
|---|---|---|---|
| U6-Lite | BZ.6.7.63 | `mipsle` | Browser enrollment, SSH, subnet routing and optional startup verified |
| U6 LR | BZ.6.7.63 | `arm64` | Temporary daemon and SSH listener verified up to `NeedsLogin` |
| U6 Enterprise, U6 Mesh | BZ.8.8.16 | `arm` | Temporary daemon and SSH listener verified up to `NeedsLogin` |
| UAP-AC-Lite, UAP-AC-Mesh | BZ.6.8.2 | `mips` | Insufficient RAM-backed storage for installation |

**Lab build 1.2.0-lab.** On the tested U6-Lite, optional startup survived software restarts. With the 1.1.0-lab script, all three physical PoE cycles passed with the original identity, SSH and subnet connectivity restored within 166 seconds of kernel uptime. Controller reprovisioning and upgrades remain unverified. Review [the boot observations](LAB.md) before enabling it. Binaries are rebuilt in RAM under `/tmp/unifi-tailscale`. Startup requires working outbound DNS, time synchronization and HTTPS access to the official release and Tailscale services. There is no external watchdog.

## Before installing

- Keep working LAN SSH access and a backup. Run as UID 0 over LAN. The installer needs outbound HTTPS, a valid clock and CA store, a Tailscale account, and at least 117000 KiB free on executable `/tmp` for a fresh install. Check `df -k /tmp` and `free`. Memory pressure can interrupt AP service.
- Use the stock tools including curl, sha256sum, tar, hexdump, awk, ip, stat, netstat with PID support, nohup and Dropbear with `/var/run/dropbear_rsa_host_key`. Port 2222 must be available.
- **Existing manual installation?** The installer refuses unmarked state or runtime directories, symlinks and conflicting daemons. Stop your previous installation separately and preserve its directories under separate names before starting fresh. Do not add ownership markers to legacy data. Keep backups private and never run two copies of one node identity.
- Review the [script](unifi-tailscale.sh) before running it as root. The command follows the current main branch. For reproducible deployments replace `main` with a reviewed commit hash. The script pins each [official static package](https://pkgs.tailscale.com/stable/) and verifies SHA-256 for the archive and both executables. Updates require reviewing new hashes.

## Install

Run in an interactive AP shell. Keep that shell open so `$f` still points to your downloaded script.

```sh
f=$(mktemp /tmp/unifi-tailscale.XXXXXX) && curl -q -fsSL --proto '=https' https://raw.githubusercontent.com/mondychan/unifi-tailscale/main/unifi-tailscale.sh -o "$f" && sh "$f"
```

Confirm installation, then choose a mode.

1. **AP only** is the default. Clears previously advertised routes.
2. **AP and LAN** calculates the network from the single IPv4 address and prefix on `br0`. For example, `192.168.82.1/24` gives `192.168.82.0/24`.
3. **AP and another subnet** accepts one network-aligned IPv4 CIDR with prefix 1–32. Choose a network the AP can already reach.

Modes 2 and 3 display the network and require explicit confirmation. Declining cancels installation. Each selection replaces the previous advertised list. Approve routes as needed in the Tailscale admin console and restrict access through tailnet policy.
### DNS and incoming routes

Both preferences default to **off** on a fresh installation. After choosing the access mode, answer each question with `y` or `n`. Enter keeps the saved choice. The flags below skip the corresponding questions. You still choose and confirm any subnet you advertise.

- `--accept-dns=true` lets Tailscale accept DNS settings from the tailnet.
- `--accept-routes=true` lets Tailscale accept routes from other subnet routers. Advertising your own LAN works with this option off.

These are Tailscale preferences. Userspace networking limits their effect on native AP applications. The installer does not configure forwarding for Wi-Fi clients or edit UniFi DNS and routing files. Keep both off unless needed and check for overlapping networks before accepting routes.

```sh
sh "$f" --install --accept-dns=false --accept-routes=true
sh "$f" --set --accept-dns=true
sh "$f" --set --accept-dns=false --accept-routes=false
sh "$f" --status
```

On a running managed AP, `--set` changes only the specified settings and preserves the advertised subnet. Use `--status` to inspect live values. On the supported U6-Lite, run `--enable-startup` again to save new preferences for the next reboot.

### First-time enrollment

Open the private login URL in a browser during initial enrollment or when reauthentication is required. Approve the device if prompted. A valid saved identity reconnects without another browser login. Device approval and subnet route approval are separate steps.

A fresh GitHub installation on a U6-Lite running BZ.6.7.63 with Tailscale 1.106.6 passed browser authentication and manual approval. The AP was initially absent from the tailnet and received a Tailscale IPv4 address without an auth key. The installer also reported the selected subnet and started the loopback SSH listener.

**Startup disabled** is expected after a fresh install. On the tested U6-Lite, run `sh "$f" --enable-startup` separately to save startup before rebooting.

From an authorized tailnet client, substitute the displayed IP in `ssh -p 2222 admin@100.x.y.z`. Verify the host key against a trusted LAN connection. The additional Dropbear process binds to `127.0.0.1:2222` with a separate PID file. It uses normal AP SSH credentials. Limit access to this port and other local services through tailnet policy.

## Optional startup on BZ.6.7.63

After interactive sign-in and route approval, run `sh "$f" --enable-startup` and confirm the flash save. Use only on a lab AP with a configuration backup and local recovery access. The operation uses the UniFi configuration utility, stages a copy of the saved archive and checks readback. Flash writes can fail or wear storage. The installer rejects a conflicting second job in the existing admin schedule. It does not edit the firmware init scripts. A software reboot activates the generated cron entry. Allow several minutes for address assignment, time sync, download, verification and login.

Run `sh /etc/persistent/tailscale/service.sh --status` after reboot. The local scheduler checks each minute and retries missing processes. The check does not detect every hung process or expired key. Review key expiry and the tailnet access policy before deployment. Key rotation and other changes to the running state do not continuously update flash. Re-run `--enable-startup` after changing approved settings or refreshing the identity. Only the service, identity, ownership marker, DNS and route settings are explicitly saved by the installer.

Bridge mode restores the confirmed route only if the attached network matches it at startup. A different network falls back to AP access alone. Explicit CIDRs are restored as configured. Never advertise a third-party LAN without its operator's permission. No lab result guarantees service on a network with captive portals, blocked outbound access, overlapping routes or insufficient RAM.

## Commands and removal

```sh
sh "$f"             # interactive installation
sh "$f" --check     # identify the package and check free space or existing binaries
sh "$f" --install   # skip the initial confirmation, still choose a mode
sh "$f" --enable-startup  # lab-only, confirm configuration save
sh "$f" --status    # daemon, SSH, peers, IPv4 and configured advertisements
sh "$f" --version
sh "$f" --help
sh "$f" --remove    # confirm removal, then separately choose whether to reboot
```

**Warning** — `sh "$f" --remove --yes` deletes the installation and automatically reboots the AP after successful removal. Use LAN SSH for removal. The tailnet session will disconnect.

For an enabled service, removal writes the configuration again to remove the saved schedule and managed archive, and filters the exact job out of the runtime crontab. Removal withdraws advertisements on the running daemon, checks executable paths, arguments and PIDs before stopping managed processes, and deletes both managed directories including state, logs, caches, received files, socket and binaries. It leaves the original LAN Dropbear service alone. Delete the device separately in the Tailscale admin console if desired. The downloaded installer belongs to your shell session. Remove it with `rm -f "$f"` when finished.

## Limitations and troubleshooting

- The AP lacks `/dev/net/tun`. [Userspace networking](https://tailscale.com/docs/reference/kernel-vs-userspace-routers) proxies TCP and UDP and emulates ping. Other IP protocols and transparent layer-3 forwarding are unavailable.
- If the bridge has zero or multiple IPv4 addresses, verify your network manually. Status shows configured routes, independent of admin approval.
- A failed fresh download is discarded. If the installer is forcibly killed, check for an active installer before clearing an abandoned empty lock with `rmdir /tmp/unifi-tailscale-installer.lock`. Investigate ownership or PID errors before retrying. Existing state may change when Tailscale runs.
- AP-only installation, reuse of a signed-in profile, repeat execution, status, SSH and removal without reboot were exercised on a U6-Lite. The lab also exercised subnet advertisement and autonomous recovery after software reboots and power loss using a signed-in profile. The ARM trials stopped before authentication. Startup remains restricted to the tested U6-Lite firmware.
- Run `busybox ash tests/check.sh` from the repository root on Linux for local checks with simulated downloads, removal and reboot.
