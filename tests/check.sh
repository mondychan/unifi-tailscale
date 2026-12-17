#!/bin/sh
# Run in the repository root on Linux. Never run the installer against real paths.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed '/^main "\$@"$/d' unifi-tailscale.sh > "$tmp/functions"
# shellcheck disable=SC1091
. "$tmp/functions"
R=$tmp/runtime S=$tmp/state L=$tmp/lock
id() { echo 0; }
pidof() { return 1; }
reboot() { touch "$tmp/reboot"; }
sync() { :; }
reject() {
    if ( "$@" ) >/dev/null 2>&1; then echo "Unexpected success $*"; exit 1; fi
}
[ "$(network 192.168.82.33/24)" = 192.168.82.0/24 ]
[ "$(network 172.31.255.1/13)" = 172.24.0.0/13 ]
[ "$(network 10.0.0.255/31)" = 10.0.0.254/31 ]
[ "$(network 10.0.0.1/32)" = 10.0.0.1/32 ]
for bad in 1.2.3/24 1.2.3.4.24 1.2.3.256/24 01.2.3.4/24 1.2.3.4/00 1.2.3.4/33 0.0.0.0/0 1.2.3.4/-1 1.2.3.4/24/2; do
    reject network "$bad"
done
[ "$(architecture mips 7f454c460101)" = mipsle ]
reject architecture mips 7f454c460102
reject architecture arm 7f454c460101
reject architecture mips 7f454c460201
ip() { echo "inet 192.168.82.33/24 brd 192.168.82.255"; }
# shellcheck disable=SC2154
(choose; [ "$route" = 192.168.82.0/24 ]) <<EOF
2
y
EOF
reject choose <<EOF
3
10.0.0.1/24
EOF
(main --help >/dev/null)
(main --version)
(main --status)
reject main --yes
reject main --install --yes
reject main --remove --status
reject main --remove --yes --yes
reject main --unknown
mkdir "$L"
reject main --status
rmdir "$L"
touch "$tmp/system"
ln -s "$tmp/system" "$R"
reject main --remove --yes
[ -f "$tmp/system" ]
unlink "$R"
mkdir "$S"
reject main --remove --yes
rmdir "$S"
df() { echo 'tmpfs 128000 100 127900 1% /tmp'; }
curl() { echo truncated > "$R/package"; return "$download_rc"; }
attempt() {
    mkdir "$L"
    # shellcheck disable=SC2034
    rollback=yes new_r=yes new_s=no new_db=no new_td=no
    trap cleanup EXIT
    make_dir "$R"
    download
}
for download_rc in 18 0; do
    reject attempt
    [ ! -e "$R" ] && [ ! -e "$L" ] || exit 1
done
# Simulate a root-owned managed directory in an unprivileged fixture.
stat() { echo 0:700; }
make_dir "$R"
make_dir "$S"
touch "$S/tailscaled.state"
ln -s "$tmp/system" "$S/link"
echo "$$" > "$R/ssh.pid"
(main --remove --yes)
[ -f "$tmp/reboot" ]
[ -f "$tmp/system" ]
[ ! -e "$R" ]
[ ! -e "$S" ]
[ ! -e "$L" ]
echo PASS
