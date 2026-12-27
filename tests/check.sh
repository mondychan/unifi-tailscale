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
[ "$(architecture mips 7f454c460102)" = mips ]
[ "$(architecture armv7l 7f454c460101)" = arm ]
[ "$(architecture aarch64 7f454c460201)" = arm64 ]
reject architecture armv7l 7f454c460102
reject architecture aarch64 7f454c460101
reject architecture mipsel 7f454c460102
for a in mipsle mips arm arm64; do
    select_package "$a"
    [ "$TS" = "$R/tailscale_1.106.6_$a/tailscale" ]
    [ "$TD" = "$R/tailscale_1.106.6_$a/tailscaled" ]
done
reject select_package unknown
(
    lr_platform BZ.6.7.35 mips UAP-AC-LR
    lr_platform BZ.6.8.2 mips UAP-AC-LR
    startup_platform_supported BZ.6.8.2 mips UAP-AC-LR
    reject startup_platform_supported BZ.6.8.2 mips UAP-AC-Lite
    reject lr_platform BZ.6.8.2 mips UAP-AC-Mesh
    reject lr_platform BZ.6.8.2 mipsle UAP-AC-LR
    reject lr_platform BZ.6.8.3 mips UAP-AC-LR
    reject lr_platform BZ.6.7.35 mips UAP-AC-Lite
    reject lr_platform BZ.6.7.35 mipsle UAP-AC-LR
    reject lr_platform BZ.6.7.36 mips UAP-AC-LR
    startup_platform_supported BZ.6.7.35 mips UAP-AC-LR
    reject startup_platform_supported BZ.6.7.36 mips UAP-AC-LR
    R=$tmp/lr
    select_package mips
    select_lr
    [ "$S" != "$R" ] && [ "$BIN" = "$R" ] || exit 1
    make_dir "$R"
    df() { echo "tmpfs 62788 872 $space 1% /tmp"; }
    available_ram() { echo "$memory"; }
    space=40959 memory=65536
    reject check_space
    space=40960 memory=65535
    reject check_space
    memory=65536
    check_space
    curl() { cp "$tmp/sample.gz" "$R/package.gz"; }
    echo sample > "$tmp/sample"
    gzip -nc "$tmp/sample" > "$tmp/sample.gz"
    reject download
    [ ! -e "$TD" ]
    HASH=$(sha256sum "$tmp/sample.gz" | cut -d' ' -f1)
    reject download
    [ ! -e "$TS" ]
    daemon_hash=$(sha256sum "$tmp/sample" | cut -d' ' -f1)
    cli_hash=$daemon_hash
    download
    binaries
    [ "$(stat -c %i "$TD")" = "$(stat -c %i "$TS")" ]
    [ ! -e "$R/package.gz" ]
    echo corrupt >> "$TS"
    reject binaries
    detect_package() { select_package mips; select_lr; }
    reject main --install --accept-routes=true
    reject main --set --accept-dns=true
)
# shellcheck disable=SC2329
detect_package() { select_package arm; }
reject architecture arm 7f454c460101
reject architecture mips 7f454c460201
startup_platform_supported BZ.6.7.63 mipsle U6-Lite
startup_platform_supported BZ.8.8.16 arm U6-Enterprise
startup_platform_supported BZ.8.8.16 arm U6-Mesh
reject startup_platform_supported BZ.8.8.16 arm U6-Lite
reject startup_platform_supported BZ.6.7.63 arm U6-Enterprise
reject startup_platform_supported BZ.8.8.16 arm64 U6-Enterprise
reject startup_platform_supported BZ.6.7.54 arm64 U6+
# shellcheck disable=SC2329,SC2034
(
    compact=yes
    df() { echo "tmpfs 115044 732 $space 1% /tmp"; }
    available_ram() { echo "$memory"; }
    space=114312 memory=99252
    check_space
    memory=85000
    reject check_space
    memory=99252 space=70000
    reject check_space
    compact=no space=114312
    reject check_space
)
(
    # shellcheck disable=SC2329
    timeout() {
        if [ "$1" = 1 ]; then return 0; fi
        [ "$1" = 90 ] && [ "$2" = true ]
    }
    run_timeout 90 true
)
(
    # shellcheck disable=SC2329
    timeout() {
        if [ "$1" = 1 ]; then return 1; fi
        [ "$1" = -t ] && [ "$2" = 90 ] && [ "$3" = true ]
    }
    run_timeout 90 true
)
ip() { echo "inet 192.168.82.33/24 brd 192.168.82.255"; }
(
    select_lr
    choose <<EOF
2
y
EOF
    [ "$policy:$route" = bridge:192.168.82.0/24 ]
    reject choose <<EOF
3
10.0.0.0/8
y
EOF
    choose <<EOF
1
EOF
    [ -z "$route" ]
)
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
# Reject a failed second range and corrupt archive before extraction.
# shellcheck disable=SC2329,SC2034
(
    compact=yes
    available_ram() { echo 99000; }
    curl() {
        while [ "$1" != -o ]; do shift; done
        echo invalid > "$2"
        [ "$2" = "$R/first" ] || return "$download_rc"
    }
    tar() { touch "$tmp/unexpected-extraction"; }
    for download_rc in 18 0; do
        reject attempt
        [ ! -e "$R" ] && [ ! -e "$L" ] || exit 1
        [ ! -e "$tmp/unexpected-extraction" ]
    done
)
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
# Schedule ownership and bridge changes must fail closed.
echo 'cron.1.job.1.status=enabled' > "$tmp/base"
{
    cat "$tmp/base"
    echo "$JOB.cmd=$COMMAND"
    echo "$JOB.schedule=* * * * *"
    echo "$JOB.status=enabled"
} > "$tmp/valid"
strip_job "$tmp/valid" > "$tmp/result"
cmp "$tmp/base" "$tmp/result"
echo "$JOB.cmd=other" >> "$tmp/valid"
reject strip_job "$tmp/valid"
echo "$JOB.status=enabled" > "$tmp/partial"
reject strip_job "$tmp/partial"
# Exercise the selection used when moving a bridge policy to a different LAN.
(
    mkdir "$S"
    echo bridge > "$S/policy"
    echo 192.168.82.0/24 > "$S/route"
    echo fixture > "$S/tailscaled.state"
    # shellcheck disable=SC2034
    BOOT=$0
    # shellcheck disable=SC2329
    install() { say "$route" > "$tmp/observed"; }
    # shellcheck disable=SC2329
    ip() {
        if [ "$1" = route ]; then echo 'default via 10.0.0.1'; else echo "inet $bridge_ip"; fi
    }
    bridge_ip=192.168.82.15/24
    run_service
    [ "$(cat "$tmp/observed")" = 192.168.82.0/24 ]
    bridge_ip=10.0.0.3/24
    run_service
    [ -z "$(cat "$tmp/observed")" ]
)
reject main --set
reject main --set --accept-dns=on
reject main --install --accept-routes=false --accept-routes=true
reject main --remove --accept-dns=true
(
    dns=false routes=false
    S=$tmp/settings
    mkdir "$S"
    parse_preferences
    choose_preferences <<EOF


EOF
    [ "$dns:$routes" = false:false ]
    choose_preferences <<EOF
y
n
EOF
    [ "$dns:$routes" = true:false ]
    save_preferences
    parse_preferences --accept-routes=true
    choose_preferences <<EOF

EOF
    [ "$dns:$routes" = true:true ]
    parse_preferences --accept-routes=true --accept-dns=false
    choose_preferences </dev/null
    [ "$dns:$routes" = false:true ]
    # shellcheck disable=SC2329
    owned() { return 0; }
    # shellcheck disable=SC2329
    binaries() { return 0; }
    # shellcheck disable=SC2329
    cli() {
        case $1 in
            set) echo "$*" > "$tmp/args" ;;
            debug) printf '%s\n' '"CorpDNS": true,' '"RouteAll": false,' ;;
        esac
    }
    parse_preferences --accept-dns=true
    set_preferences
    [ "$(cat "$tmp/args")" = "set --accept-dns=true" ]
    [ "$(cat "$S/preferences")" = true:false ]
    echo invalid > "$S/preferences"
    reject load_preferences
)
echo PASS
