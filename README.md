# Tailscale on UniFi APs

Install Tailscale on supported UniFi access points and reach the AP through SSH over your tailnet. The installer uses userspace networking and leaves UniFi DNS, forwarding, Wi-Fi and management settings unchanged.

**Tested with automatic startup** on UniFi AC LR (UAP-AC-LR), U6-Lite, U6 Enterprise and U6 Mesh. U6 LR and U6+ support temporary installs. Check the [firmware table](#tested-cpu-variants) first.

**[UniFi AC LR installation](#ac-lr)** uses one compact MIPS executable. Choose AP-only access or share the attached LAN through Tailscale. Automatic reconnection was tested in both modes on BZ.6.7.35.

## Quick start

Change any factory SSH password before enabling remote access. Run this on the AP over LAN SSH.

```sh
f=$(mktemp /tmp/unifi-tailscale.XXXXXX) && curl -q -fsSL --proto '=https' https://raw.githubusercontent.com/mondychan/unifi-tailscale/main/unifi-tailscale.sh -o "$f" && sh "$f"
```

On UAP-AC-LR BZ.6.7.35 and BZ.6.8.2 the script selects the [experimental compact build](#ac-lr). On other supported models choose AP only, AP plus the detected `br0` LAN, or a manually entered subnet. The subnet is shown and confirmed before advertising.

During first enrollment, open the private Tailscale login URL in a browser and approve the device. Later starts reuse the saved identity.

## AC LR

The **UAP-AC-LR** running **BZ.6.7.35** or **BZ.6.8.2** uses big-endian MIPS. The U6 LR uses ARM64. Check the exact model and firmware before installing.

Use LAN SSH or the UniFi device's Debug terminal. Keep independent access during setup. In the quick start above, replace the final `sh "$f"` with `sh "$f" --check` for a preflight. Then run these commands individually in the same shell.

```sh
sh "$f" --install
# Open the private login link and approve the AP, then verify the connection.
sh "$f" --status
# Optional flash write after backing up the AP configuration
sh "$f" --enable-startup
```

- Allow 40 MiB free in `/tmp` and 64 MiB of available RAM. Check with `df -k /tmp` and `grep MemAvailable /proc/meminfo`. Never force the full two-file package onto this AP.
- Mode 1 keeps access on the AP. Mode 2 advertises the IPv4 network detected on `br0`. Verify the displayed network and confirm. Manual subnets, DNS changes, incoming routes and `--set` are disabled for this profile.
- In [Tailscale Machines](https://login.tailscale.com/admin/machines), open **Edit route settings** on the AP, approve the exact LAN prefix and save. Check tailnet access rules and enable route acceptance on the connecting client. Test a known LAN host from outside the site. A Tailscale ping to the AP alone only tests the AP link.
- Run `--enable-startup` after changing mode. The service checks the saved LAN against the current bridge before advertising it. If the LAN changed, run the installer again and confirm the new prefix.
- Without the explicit save, reboot loses the runtime identity. With startup saved, the UniFi scheduler can download the [pinned build](https://github.com/mondychan/unifi-tailscale/releases/tag/ac-lr-router-v1.106.6) over HTTPS and reuse the saved identity. The schedule takes effect on reboot. GitHub release downloads, DNS and correct time must be available. Allow several minutes. One software reboot restored access without another login. PoE power cycling remains untested.
- Check after startup with `sh /etc/persistent/tailscale/service.sh --status`. If offline, check free memory, time, connectivity, key expiry and the saved schedule from LAN or UniFi before retrying. Re-save startup after reauthentication. Avoid reboot testing without a recovery path.
- See [measurements and build instructions](LAB.md#ac-lr-single-binary-trial). The package is an unofficial build from Tailscale source.

### AC LR recovery after a firmware update

On one upgrade from BZ.6.7.35 to BZ.6.8.2 the saved identity survived, but the UniFi scheduler entry disappeared. Installer 1.5.0 also selected the larger generic MIPS package on the new firmware. Use version 1.5.1 or later for BZ.6.8.2.

1. Use LAN SSH or UniFi Debug and keep the existing identity under `/etc/persistent/tailscale` private. Avoid removing it or factory resetting the AP.
2. Download the current script as above and run `sh "$f" --check`. Confirm that AC LR uses the compact router package. Stop if the generic package is selected.
3. Run `sh "$f" --install`, confirm the intended mode and verify the node address and route. Run `sh "$f" --enable-startup` to save the updated script and schedule.
4. The saved schedule takes effect on reboot. After a planned restart check `sh /etc/persistent/tailscale/service.sh --status` and test a known LAN destination. Arrange independent recovery access before updating remote APs. If managing firmware manually, review security updates regularly.

### Upgrading from AC LR 1.4.0

Use LAN SSH or the controller terminal. The old AP-only binary has different checksums. Before replacing it, use the saved 1.4.0 service script to remove the old install interactively. This removes its node identity and saved startup. Decline the reboot prompt. Install the new version, enroll the replacement node, approve the route and save startup again. Retire the obsolete node after verifying access. Avoid this procedure if Tailscale is your only way back in.

## DNS and incoming routes

On models with configurable preferences, both options default to off. The installer asks about them after the access mode.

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

On a tested UAP-AC-LR, U6-Lite, U6 Enterprise or U6 Mesh, save startup after the first login.

```sh
sh "$f" --enable-startup
```

Confirm the configuration save. The AP restores Tailscale after software reboots. Startup can take several minutes while networking, time and HTTPS become available. PoE power-cycle recovery was verified on the U6-Lite only.

Startup persistence is tested on UAP-AC-LR BZ.6.7.35, U6-Lite BZ.6.7.63 and U6 Enterprise and U6 Mesh BZ.8.8.16. It uses UniFi's saved schedule and writes the node identity to configuration flash. Keep a configuration backup and LAN recovery access.

## Tested CPU variants

| Devices | Firmware | Package | Result |
|---|---|---|---|
| U6-Lite | BZ.6.7.63 | MIPSLE | Full install, browser login, subnet routing and startup |
| U6 LR | BZ.6.7.63 | ARM64 | Browser enrollment, Tailscale connection and SSH listener tested. Temporary install only |
| U6+ | BZ.6.7.54 | ARM64 | Compact install, fresh browser enrollment, Tailscale ping and SSH tested. Startup disabled |
| U6 Enterprise | BZ.8.8.16 | ARMv7 | Browser enrollment, Tailscale, SSH and startup tested across three software reboots |
| U6 Mesh | BZ.8.8.16 | ARMv7 | Browser enrollment, Tailscale, SSH and startup tested across three software reboots |
| UAP-AC-LR | BZ.6.7.35 | MIPS single binary | Software reboot tested with and without subnet routing |
| UAP-AC-LR | BZ.6.8.2 | MIPS single binary | Existing identity, LAN routing, flash readback and live scheduler verified. Reboot untested |
| UAP-AC-Lite, UAP-AC-Mesh | BZ.6.8.2 | Big-endian MIPS | Compact binaries run individually, but extracting both triggered out-of-memory kills. Install is unsupported |

The AC LR has experimental startup support on the exact firmware shown. Startup remains disabled on other unverified combinations.

## Important limits

- Tailscale uses userspace networking because these APs do not provide `/dev/net/tun`.
- Userspace subnet routing does not support every IP protocol.
- The AP needs outbound HTTPS, DNS, correct time and enough RAM-backed `/tmp`.
- The U6+ uses a compact build pinned to Tailscale 1.106.6. One live test left about 37 MiB available RAM. Long-term memory behavior is untested.
- A bridge route is restored only when the current `br0` network matches the confirmed network.
- Review Tailscale key expiry before unattended deployment.
- Firmware upgrades can remove the scheduler entry. Check startup after upgrades and controller reprovisioning.
- Do not advertise a network without its owner's permission.

## Removal

Removal stops only the installer-owned daemon and loopback SSH listener. It removes installer-owned binaries, state, cache, logs, sockets and startup data. Original Dropbear on port 22 remains.

Use LAN SSH for removal. `--remove --yes` reboots the AP after cleanup.

## More detail

- [Lab boot and reboot report](LAB.md)
- [Installer source](unifi-tailscale.sh)
- [Local tests](tests/check.sh)
- [Tailscale userspace networking](https://tailscale.com/docs/reference/kernel-vs-userspace-routers)

