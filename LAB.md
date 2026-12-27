# U6-Lite boot investigation

Lab scope: BZ.6.7.63, Linux 4.4.198, BusyBox 1.25.1, MT7621. The AP remained adopted. Measurements use observer UTC and Linux boot IDs because the AP clock jumped several days during NTP sync.

## Boot sequence observed on this AP

1. Preinit (`/lib/preinit/99_21_ubnt_ubntconf`) restores the active configuration and the archived `persistent` directory under `/etc`. A failed read falls back to the backup slot. The active configuration is sanitized and sorted. A separate readback into a private directory matched both the system configuration and the existing Tailscale state byte for byte.
2. PID 1 is procd. Its inittab sysinit handler drives the ordered `/etc/rc.d/S*` list. No standalone `/etc/init.d/rcS` was present. S00ubnt_sysinit sources the platform sysinit, S10boot prepares runtime files and modules, and S12ubnt_plugins calls `/usr/etc/rc.d/rc`.
3. The latter resets inittab from its stock template, runs ubntconf, runs the platform plugins including cron, sources `/usr/etc/rc.postconf` and reloads init. The supplied postconf updates a radio channel list. Generated inittab includes crond and LAN Dropbear. The native ubus service list was limited to system, ubus and Bluetooth services.
4. S95done invokes `/etc/rc.local`. This hook and service scripts live outside the restored directory. Unsaved markers under `/etc`, `/etc/init.d`, `/etc/persistent` and `/tmp` all vanished on the baseline reboot. The archived rc.poststart file returned but its diagnostic log did not. No firmware script needed patching.
5. The previously saved schedule contained only the platform scan. A second job saved alongside a harmless timestamp script was present in flash readback, in the generated admin crontab and in its output 135 seconds into the next boot. This explains why a temporary configuration edit alone cannot establish persistence. The precise cause of earlier failed attempts is unknown.

The cfg partition is 1 MiB, shared with firmware configuration and backup data. A writable root filesystem does not make edits durable. Avoid saving runtime caches or logs. Flash writes are limited to explicit configuration changes and cleanup. A config backup can retain old node secrets. Revoke retired devices in the tailnet.

## Trial results

| Trial | UTC check on 2026-12-17 | Boot ID prefix | Result |
|---|---|---|---|
| Baseline | 12:23:09 | 613aa5a2 | State restored, no daemon |
| Timestamp job | 12:27:00 | 94c26162 | Scheduler executed |
| Lab script 1 | 12:33:56 | 12223bac | Ready at 144 s |
| Lab script 2 | 12:40:08 | 20d8d5bc | Ready at 203 s |
| Lab script 3 | 12:43:56 | 2b629c60 | Ready at 179 s |
| Integrated installer | 12:56:04 | 0ab1a413 | Observed online by 161 s |
| Integrated after cleanup fix | 13:09:08 | 53ef2ebd | Verified by 176 s |
| PoE cycle 1 | 13:16:02 | 7002093a | Online by 150 s |
| PoE cycle 2 | 13:21:01 | a28ffc93 | Online by 166 s |
| PoE cycle 3 | 13:25:56 | 23eb6dae | Online by 163 s |

Each reboot trial used an existing signed-in profile. Checks included the stable node ID and IP, a Tailscale ping, an authenticated SSH session on port 2222 reporting the new boot ID, advertised and approved subnet, a Tailscale ICMP ping to the LAN gateway, ordinary LAN SSH, and UniFi connected status. The client already had another VPN route to this LAN, so the subnet check explicitly used the Tailscale stack.

A controlled daemon termination on the first trial produced a new PID and retained the original loopback SSH listener. Repeating startup enablement on the integrated installer skipped the flash write. No controller reprovision, firmware upgrade or factory reset was performed. Ordinary controller reconnection provides no guarantee of survival after a new provision.

## References

- [Ubiquiti U6 Lite installation guide](https://dl.ui.com/qig/u6-lite/) for the hardware. No vendor guarantee of third-party startup was established.
- [OpenWrt procd inittab](https://github.com/openwrt/procd/blob/master/inittab.c) and [rcS](https://github.com/openwrt/procd/blob/master/rcS.c) explain upstream behavior. The running firmware and boot logs are the primary evidence here.
- [OpenWrt U6-Lite device tree](https://github.com/openwrt/openwrt/blob/main/target/linux/ramips/dts/mt7621_ubnt_unifi-6-lite.dts) identifies the hardware. No alternative firmware was installed.
- [unifi-on-boot](https://github.com/unredacted/unifi-on-boot) addresses a different UniFi software environment. Its package procedure was not used.


## Recovery and cleanup

A simulated HTTPS failure using an unreachable proxy for one launch left no managed runtime directory or lock. The next automatic run rebuilt the runtime, with SSH and subnet checks succeeding at 13:01:58 UTC. This covered a failed download with an available gateway. It did not reproduce a full WAN outage.

Removal verified the active archive, deleted the managed directories and restored the original admin crontab. Two runtime configuration copies initially retained records. The corrected synchronization function restored both original hashes on the AP. A subsequent reinstall and software reboot ran the corrected build. A first ping during convergence timed out and a later retry passed. The complete removal transaction with the final synchronization change has not been repeated.

## Physical power loss

The operator cycled PoE three times. On each boot the first LAN observations found no running daemon. The AP subsequently restored the same node ID, IP and approved route. SSH over the tailnet reported the same new boot ID as LAN SSH each time. WireGuard ICMP replies from the LAN gateway took 79, 90 and 83 ms respectively. The observer only queried status and connectivity. It never started services during these tests. Times are upper bounds from sampled kernel uptime.

All three boots used the same service SHA-256, `000d1b8d4ea877d03feb5ca35218e40d9021167dd815c6b39b112cf74016e29f`. These results cover one AP and one network with its controller reachable. Controller absence, reprovisioning, firmware upgrades and an unrelated remote LAN remain unverified.

## Separate first-time enrollment test

The operator installed the published script from GitHub on a U6-Lite running BZ.6.7.63 after removing the device from the tailnet. Browser login and manual device approval succeeded with Tailscale 1.106.6. The AP received an IPv4 address without an auth key, advertised the selected subnet and started the loopback SSH listener. The installer reported startup disabled. Enabling persistence is a separate action. The earlier PoE tests used a previously enrolled identity.

## CPU compatibility checks for 1.2.0-lab

The U6 LR (BZ.6.7.63) selected ARM64. Both the U6 Enterprise and U6 Mesh (BZ.8.8.16) selected 32-bit ARMv7. Each downloaded the matching official archive, verified the archive and executable hashes, and started a userspace daemon with a temporary state directory. The CLI read `NeedsLogin` over the socket. The test verified the extra Dropbear process and loopback bind, then removed the temporary installation before enrollment. LAN SSH remained available. These tests did not cover tailnet access, subnet forwarding or persistence on ARM.

Both AC models (BZ.6.8.2) reported big-endian MIPS. Their 62,788 KiB tmpfs cannot hold the two 1.106.6 executables together (about 74 MiB), even before allowing for the archive. The installer refused the download. Both verified binaries ran their version commands separately on each AC model. Each executable was removed before transferring the next. The U6-Lite selected MIPSLE and verified its existing binaries. No new firmware startup tests were run for this release.

## AC Lite and AC Mesh compact MIPS trial

The official Tailscale 1.106.6 big-endian MIPS archive checksum matched its pinned hash. On both AC Lite and AC Mesh running BZ.6.8.2, experimental binaries trimmed to their final loadable ELF segments matched local SHA-256 pins and ran `tailscale version` and `tailscaled --version`. These checks were performed one binary at a time and do not establish that a daemon can run reliably.

A streaming extraction trial was attempted on both APs without starting Tailscale or creating persistent state. On both devices, extraction caused kernel out-of-memory events before both binaries were ready. Firmware processes including `hostapd`, `stahtd`, `sysmon`, and `mcad` were killed. The firmware supervisors restarted the observed services and both APs remained reachable over LAN SSH. The test harness removed its partial binaries and temporary files. No working installation resulted. Because the APs have little spare memory and this trial disrupted firmware services, the two-file compact MIPS install remains unsupported on those two models. Do not retry unless a substantially lower-memory method is available and can be tested with a safe recovery plan.

## U6+ space check

On an unadopted U6+ running BZ.6.7.54, the entire RAM-backed `/tmp` was 115,044 KiB. The normal installer requires 117,000 KiB. Available RAM was about 99,000 KiB with no swap.

The U6+ path requires 72 MiB free in `/tmp` and 88 MiB available RAM. It downloads two HTTPS ranges, verifies the combined archive, then extracts one binary per pass. It drops the first range during the second pass. The compact binaries retain data through the last loadable ELF segment and clear section table references. The offsets and resulting SHA-256 pins are specific to the 1.106.6 ARM64 release. Recalculate both before changing releases.

The compact binaries passed both pinned hashes and version commands. A clean installation completed browser enrollment and manual approval. It received a Tailscale IPv4 address in AP-only mode, with DNS and accepted routes disabled. `tailscale ping`, TCP/2222, and SSH through the tailnet all passed. LAN SSH on port 22 remained functional. Status showed the same address and no advertised route.

The two binaries used 49,136 KiB. With the daemon connected, `/tmp` had 64,968 KiB free and the AP had 37,204 KiB `MemAvailable` out of 230,092 KiB, with no swap. The daemon RSS was 38,472 KiB. This proves the install fits and works for a live session. Memory under sustained load and startup remain untested. The temporary enrollment-link capture was deleted after approval.

## U6+ software reboot trial on the suspect lab unit

The operator reports that this particular U6+ is defective and suspects a memory problem. We have not diagnosed the fault. Before one software reboot, `/etc/persistent/tailscale/` and `/tmp/system.cfg` were recorded and privately backed up. After reboot, the Tailscale directory and `/tmp/unifi-tailscale/` were absent, and this AP was offline in the tailnet. LAN SSH still worked, the `br0` address was unchanged, and `/tmp/system.cfg` retained its previous SHA-256. This is an observation about the suspect lab unit only. It does not establish reboot behavior for healthy U6+ devices. The private backup remains outside the repository for rollback.

## DNS and route preferences

Temporary unauthenticated daemons on the U6 LR and U6 Mesh accepted all four DNS and route combinations. The CLI reported the expected CorpDNS and RouteAll values in each case. The active U6-Lite reported both disabled. Its settings were left unchanged. These tests verified preference handling only. DNS resolution, accepted route traffic and persistence of newly enabled preferences after reboot remain untested.

## U6 LR and U6 Enterprise enrollment and startup follow-up

The operator completed fresh browser enrollment on the U6 LR, BZ.6.7.63, ARM64. The first attempt to advertise the local LAN was declined and cancelled before installation. A second installation selected AP-only mode, completed browser authentication and manual approval, received a Tailscale IPv4 address, and started SSH on `127.0.0.1:2222`. The operator then removed the installation and accepted a reboot. The cleanup removed the managed state and listener. No LR startup test was performed.

The U6 Enterprise, BZ.8.8.16, ARMv7, was freshly enrolled and approved. Tailscale ping, TCP port 2222, SSH over Tailscale, and LAN SSH on port 22 all worked. AP-only mode was selected, so subnet routing was not part of this Enterprise test.

An experimental startup test was then run using a temporary copy of the installer with only the firmware guard bypassed. Before the first flash write, the active and backup configuration and all of `/etc/persistent/tailscale/` were copied to the workstation. `cfgmtd` readback verified the saved cron configuration and service files. The job uses the already-existing UniFi crond service and runs once per minute. The first reboot did not restore Tailscale. Investigation showed that BZ.8.8.16 BusyBox `timeout` uses positional seconds and rejects `timeout -t 90`. The installer was updated to detect and support both syntax variants.

With that lab-only service, three subsequent software reboots each restored the same Tailscale identity and IPv4 within about 2 minutes 20 seconds. Tailscale ping, SSH over port 2222 and LAN SSH on port 22 all worked after the third reboot. Killing the daemon was also recovered by the next cron run within about 70 seconds. No subnet route was advertised.

The U6 Mesh, BZ.8.8.16, was manually approved for the tailnet. Browser enrollment, Tailscale ping, TCP port 2222, SSH over Tailscale and ordinary LAN SSH all worked. A second installer run retained the same address and daemon/listener PIDs. Before saving startup, the active and backup config plus all of `/etc/persistent/tailscale/` were copied off-device. `cfgmtd` readback confirmed only the expected startup schedule and service data. Two experimental software reboots restored the same IP within about 2 minutes. Killing `tailscaled` also triggered recovery by the next cron run in about 70 seconds. The final installer version was then used to replace the lab-only service. Startup enablement was repeated and correctly reported `Startup already saved` without another flash write. A third software reboot restored the same IP. Tailscale ping, port 2222, SSH over Tailscale and LAN SSH all worked. Neither ARM device advertised a subnet during these tests. The same BZ.8.8.16 schedule mechanism passed on both models. The installer supports only the exact board names and firmware versions tested.

After updating the Enterprise's saved service to the final installer version, a fourth software reboot restored the same Tailscale identity and address. Ping and SSH over the tailnet and LAN SSH were verified. Repeating startup enablement on both ARM APs reported `Startup already saved` and did not write configuration again.

## AC LR single binary trial

UAP-AC-LR, BZ.6.7.35, QCA956x, big-endian MIPS, Linux 4.4.153. The firmware reported 125,580 KiB total RAM, 71,956 KiB available RAM and 61,916 KiB free on a 62,788 KiB tmpfs. The official two-file layout needs 117,000 KiB free during install. The earlier AC Lite and Mesh failures above remain relevant. This profile only matches the exact AC LR board, ELF architecture and firmware.

### Original AP-only build

For the original AP-only trial, use the ac-lr-v1.106.6 tag. The current branch builds the router version. On Linux amd64 with Go 1.27.5 and GNU gzip 1.14, run these from the repository root.

```sh
sh tests/check.sh
sh build/ac-lr.sh /tmp/ac-lr-build
```

The build script verifies the Tailscale v1.106.6 module sum, compiles `cmd/tailscaled` with `ts_include_cli`, the omissions in `build/ac-lr.tags`, soft float and no cgo, and checks both output hashes. The release includes the gzip archive and notices. This custom build omits features including Tailscale SSH, subnet advertisement, Serve, Taildrop and the web client. SSH uses the AP's own Dropbear through userspace networking. The existing LAN SSH service stays on port 22.

The gzip file is 9,071,181 bytes. The single executable is 23,396,543 bytes. The installer verifies SHA-256 before extraction and again before execution, then hard-links the CLI name to the daemon. A fresh download requires at least 40 MiB free tmpfs and 64 MiB available RAM. At least 52 MiB of RAM must remain just before extraction. These are conservative trial thresholds. GOMEMLIMIT=14MiB is a soft Go runtime target, not a process memory cap. GOGC=40, GOMAXPROCS=1 and an elevated daemon OOM score favor the firmware. Long-term memory behavior under load remains untested.

### Runtime and recovery

Enrollment succeeded with DNS and routes disabled. Tailscale ping via DERP and the SSH handshake on port 2222 succeeded. Available RAM after enrollment was around 42 MiB. The AP downloaded the GitHub release over HTTPS and matched the pinned digest.

The AC LR has a 256 KiB cfg partition. Startup uses the existing UniFi schedule, with a second job running once per minute. The installer limits the raw staged tar to 160 KiB, checks saved versus live configuration and verifies flash readback. The saved identity is sensitive. Keep backups private. The live daemon uses a copy under `/tmp`. Re-run `--enable-startup` after identity changes. Firmware changes may disable this exact-match profile.

After saving, the test stopped just the managed daemon and loopback listener, cleared the temporary runtime and ran the saved service. It fetched the package and returned with the same Tailscale address and SSH fingerprint without another login.

A subsequent software reboot of the AP verified automatic startup. UniFi reconnected to its configured inform endpoint, the restored cron entry was active, and Tailscale rejoined without approval using the same address. A DERP ping and SSH host-key comparison on port 2222 succeeded. At about 166 seconds uptime the AP reported 43,708 KiB available RAM. DNS and route acceptance remained off. This was one software reboot, with no PoE power-cycle, reprovisioning or firmware upgrade test.

### AC LR subnet router

Installer 1.5.0 adds mode 2 on the same board and firmware. The build drops the ts_omit_advertiseroutes tag. The gzip file is 9,082,625 bytes and the shared executable is 23,462,079 bytes. The AP downloaded the new build and reconnected using its existing saved identity. The test confirmed the bridge prefix in live preferences, saved the bridge policy, verified configuration readback and checked the active scheduler. About 42 MiB of RAM remained available. The previous reboot test used the AP-only build. Route approval is separate from device enrollment.

### AC LR firmware upgrade recovery

On BZ.6.7.35, a subsequent software reboot with routing enabled restored the approved bridge route. A ping to the LAN gateway via the AP succeeded without another login.

After an overnight upgrade to BZ.6.8.2, the state, preferences, route and service script remained under /etc/persistent/tailscale. The second cron job was absent from both saved and live configuration. The old installer rejected startup and requested 117,000 KiB for the generic MIPS package. Version 1.5.1 shares one exact platform check between package selection and startup. The existing compact router build restored the original node and LAN access. Flash readback succeeded. The live crontab was refreshed separately to avoid interrupting Wi-Fi. A complete reboot on BZ.6.8.2 remains untested.
