# Tailscale on UniFi APs

Install Tailscale on supported UniFi access points and reach the AP through SSH over your tailnet. The installer uses userspace networking and leaves UniFi DNS, forwarding, Wi-Fi and management settings unchanged.

## Quick start

Run this on the AP over LAN SSH.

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

On the tested U6-Lite, BZ.6.7.63, save startup after the first login.

```sh
sh "$f" --enable-startup
```

Confirm the configuration save. The AP then restores Tailscale after software reboots and PoE power cycles. Startup can take several minutes while networking, time and HTTPS become available.

Startup persistence is supported only on the tested U6-Lite firmware. Keep a configuration backup and local recovery access.

## Tested CPU variants

| Devices | Firmware | Package | Result |
|---|---|---|---|
| U6-Lite | BZ.6.7.63 | MIPSLE | Full install, browser login, subnet routing and startup |
| U6 LR | BZ.6.7.63 | ARM64 | Browser enrollment, Tailscale connection and SSH listener tested. Temporary install only |
| U6 Enterprise | BZ.8.8.16 | ARMv7 | Browser enrollment, Tailscale connection and SSH listener tested. Lab-only startup test passed three software reboots |
| U6 Mesh | BZ.8.8.16 | ARMv7 | Install tested. Browser approval pending |
| UAP-AC-Lite, UAP-AC-Mesh | BZ.6.8.2 | Big-endian MIPS | RAM-backed `/tmp` is too small |

Startup through the published installer is enabled only on the tested U6-Lite firmware. Enterprise startup was tested separately with a lab-only build and has not been enabled in the published installer. U6 Mesh browser approval is pending. Startup has not been tested on big-endian MIPS.

## Important limits

- Tailscale uses userspace networking because these APs do not provide `/dev/net/tun`.
- Userspace subnet routing does not support every IP protocol.
- The AP needs outbound HTTPS, DNS, correct time and enough RAM-backed `/tmp`.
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

