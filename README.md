# Tailscale on UniFi APs

Install Tailscale on supported UniFi access points and reach the AP through SSH over your tailnet. The installer uses userspace networking and leaves UniFi DNS, forwarding, Wi-Fi and management settings unchanged.

## Quick start

Change any factory SSH password before enabling remote access. Run this on the AP over LAN SSH.

```sh
f=$(mktemp /tmp/unifi-tailscale.XXXXXX) && curl -q -fsSL --proto '=https' https://raw.githubusercontent.com/mondychan/unifi-tailscale/main/unifi-tailscale.sh -o "$f" && sh "$f"
```

Choose AP only, AP plus the detected `br0` LAN, or a manually entered subnet. The subnet is shown and confirmed before advertising.

During first enrollment, open the private Tailscale login URL in a browser and approve the device. Later starts reuse the saved identity.

## DNS and incoming routes

Both options default to off. The installer asks about them after the access mode.

- `accept-dns` allows Tailscale to apply DNS settings.
- `accept-routes` allows routes advertised by other tailnet devices.

Answer y or n. Enter keeps the shown value.

```sh
sh "$f" --install --accept-dns=false --accept-routes=false
sh "$f" --set --accept-dns=true
sh "$f" --set --accept-routes=true
sh "$f" --set --accept-dns=false --accept-routes=false
```

The `--set` command changes only the options you provide. Check current values with `--status`.

## Connect

The installer prints the Tailscale IPv4 address.

```sh
ssh -p 2222 admin@100.x.y.z
```

The extra listener uses `127.0.0.1:2222`. Original LAN SSH on port 22 remains unchanged.

## Commands

```sh
sh "$f" --install
sh "$f" --check
sh "$f" --status
sh "$f" --version
sh "$f" --help
sh "$f" --remove
sh "$f" --remove --yes
```

## Automatic startup

On a tested U6-Lite, U6 Enterprise or U6 Mesh, save startup after the first login.

```sh
sh "$f" --enable-startup
```

Confirm the configuration save. The AP restores Tailscale after software reboots. Startup can take several minutes while networking, time and HTTPS become available. PoE power-cycle recovery was verified on the U6-Lite only.

Startup persistence is tested on U6-Lite BZ.6.7.63 and U6 Enterprise and U6 Mesh BZ.8.8.16. It uses UniFi's saved schedule and writes the node identity to configuration flash. Keep a configuration backup and LAN recovery access.

## Tested CPU variants

| Devices | Firmware | Package | Result |
|---|---|---|---|
| U6-Lite | BZ.6.7.63 | MIPSLE | Full install, browser login, subnet routing and startup |
| U6 LR | BZ.6.7.63 | ARM64 | Browser enrollment, Tailscale connection and SSH listener tested. Temporary install only |
| U6+ | BZ.6.7.54 | ARM64 | Compact install and enrollment work. After one software reboot, its Tailscale state was gone and the AP was offline |
| U6 Enterprise | BZ.8.8.16 | ARMv7 | Browser enrollment, Tailscale, SSH and startup tested across three software reboots |
| U6 Mesh | BZ.8.8.16 | ARMv7 | Browser enrollment, Tailscale, SSH and startup tested across three software reboots |
| UAP-AC-Lite, UAP-AC-Mesh | BZ.6.8.2 | Big-endian MIPS | RAM-backed `/tmp` is too small |

Startup through the installer is enabled only for the three exact model and firmware combinations listed above. Other ARM and big-endian MIPS models remain temporary installs.

## Important limits

- Tailscale uses userspace networking because these APs do not provide `/dev/net/tun`.
- Userspace subnet routing does not support every IP protocol.
- The AP needs outbound HTTPS, DNS, correct time and enough RAM-backed `/tmp`.
- The U6+ uses a compact build pinned to Tailscale 1.106.6. One live test left about 37 MiB available RAM. Long-term memory behavior is untested.
- On the tested U6+, one software reboot removed `/etc/persistent/tailscale`. It must be installed and enrolled again after reboot. Startup is unavailable on this model.
- A bridge route is restored only when the current `br0` network matches the confirmed network.
- Review Tailscale key expiry before unattended deployment.
- Controller reprovisioning and firmware upgrades have not been tested.
- Do not advertise a network without its owner's permission.

## Removal

Removal stops only the installer-owned daemon and loopback SSH listener. It removes installer-owned binaries, state, cache, logs, sockets and startup data. Original Dropbear on port 22 remains.

Use LAN SSH for removal. `--remove --yes` reboots the AP after cleanup.

## More detail

- [Lab boot and reboot report](LAB.md)
- [Installer source](unifi-tailscale.sh)
- [Local tests](tests/check.sh)
- [Tailscale userspace networking](https://tailscale.com/docs/reference/kernel-vs-userspace-routers)

