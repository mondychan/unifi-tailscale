#!/bin/sh
# UniFi APs / BusyBox ash.
set -u
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
R=/tmp/unifi-tailscale
S=/etc/persistent/tailscale
L=/tmp/unifi-tailscale-installer.lock
SOCK=$R/tailscaled.sock
DB=/usr/sbin/dropbear
KEY=/var/run/dropbear_rsa_host_key
ADDR=127.0.0.1:2222
MARK=unifi-tailscale-v1


say() { printf '%s\n' "$*"; }
die() { say "Error: $*" >&2; exit 1; }
ask() { printf '%s ' "$1" >&2; IFS= read -r answer || die "Input closed"; }
confirm() {
    ask "$1 [y/N]"
    case $answer in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}
usage() {
    cat <<'EOF'
sh unifi-tailscale.sh [option]
  (no option)      Confirm installation, then choose access mode
  --install        Skip installation confirmation, still choose mode
  --install [--accept-dns=true|false] [--accept-routes=true|false]
                    Set Tailscale preferences. Omitted flags prompt.
  --set [--accept-dns=true|false] [--accept-routes=true|false]
                    Change specified preferences only on a running node
  --check          Report CPU build and space for installation
  --enable-startup Save startup on supported models (writes flash, prompts first)
  --status         Show managed processes, IP and advertised routes
  --remove         Delete managed state and runtime, then offer reboot
  --remove --yes   Delete without prompts and REBOOT automatically
  --version        Print installer version
  --help           Show help
Modes: 1 AP only, 2 advertise br0, 3 enter an IPv4 network.
Advertising requires confirmation. Enable startup explicitly after installing.
EOF
}

architecture() {
    case "$1:$2" in
        mips:7f454c460101|mipsel:7f454c460101|mipsle:7f454c460101) say mipsle ;;
        mips:7f454c460102) say mips ;;
        armv7l:7f454c460101) say arm ;;
        aarch64:7f454c460201) say arm64 ;;
        *) return 1 ;;
    esac
}

# SHA-256 pins for the archive, CLI and daemon. Never guess from uname alone.
select_package() {
    compact=no lr=no
    case "$1" in
        mipsle)
            size=36721476
            HASH=36b447847894dd056c958ed95401f1a2783221f88fee87ad94e3f26f1bebad33
            cli_hash=ab9a8e195e96b4c06a94aec8af1fdc1fbb2cdba23fc5b96469ce761bfaa2eaa6
            daemon_hash=5f152c68e01ec2b2a27f1a1e22b38b618000270ffb00a4e5e6aa42f33bc8c4f1 ;;
        mips)
            size=37085780
            HASH=7bb61c6c4d02474f1ab94d7fdb419917243c4c1c70c2b5f2b213803a45f75324
            cli_hash=2ae7f13a9a5c828c167d7b0f36d2c2dea66a0cbbd4b241f9f39715586dafe561
            daemon_hash=b15f78142c49570768fdb6d1585d5ece85de0752e4b6d2a2d1389b5e8712185f ;;
        arm)
            size=37522513
            HASH=ea9d0c86cc5018233ad4a0669e0ddda5de9b38c97d86782ff59cbfee04d620fc
            cli_hash=30f2c5c9e33c469e4de7e3dd0f4ef0950aab498790979f9937525d5562fd0675
            daemon_hash=70626890384a076347c6c1ad503d6445f0d9343989216f2773a26e897d7ade71 ;;
        arm64)
            size=38461748
            HASH=76acc25127c51ea02241030e996e986144d8b9e1097140bba84bd37853ed0c28
            cli_hash=d260234fea46a964294aa893207d5b1ad8c38e04f5a025a70487ffc3ad53967b
            daemon_hash=f0e9465e0ecf2fdc7a2761de795f2038f71c713042f070fc2051dde86f562174 ;;
        *) return 1 ;;
    esac
    PKG=tailscale_1.106.6_$1
    BIN=$R/$PKG
    TS=$BIN/tailscale
    TD=$BIN/tailscaled
}
lr_platform() {
    case "$1:$2:$3" in
        BZ.6.7.35:mips:UAP-AC-LR|BZ.6.8.2:mips:UAP-AC-LR) return 0 ;;
        *) return 1 ;;
    esac
}
select_lr() {
    lr=yes
    PKG=tailscale-1.106.6-ac-lr-router
    BIN=$R TS=$R/tailscale TD=$R/tailscaled
    size=9082625
    HASH=ad9ec535c726604d07fce7142d0d01e7c29fd4c361852aa5d15d943d10973d64
    daemon_hash=d762bb25e6146e4d6bd548c94f399020fb8c9bc630b59f38f661e0c32ca4abc7
    cli_hash=$daemon_hash
    export GOMEMLIMIT=14MiB GOMAXPROCS=1 GOGC=40
}
detect_package() {
    machine=$(uname -m) || die "Cannot detect CPU"
    elf=$(hexdump -n 6 -e '6/1 "%02x"' /bin/busybox) || die "Cannot read ELF header"
    arch=$(architecture "$machine" "$elf") || die "Unsupported CPU or ELF format: $machine $elf"
    select_package "$arch" || die "Unsupported release"
    if lr_platform "$(cat /etc/version)" "$arch" "$(sed -n 's/^board\.name=//p' /etc/board.info)"; then
        select_lr
    fi
    if [ "$arch" = arm64 ] && grep -qx 'board\.name=U6+' /etc/board.info; then
        compact=yes
        cli_hash=450e461633901222454b5caecff9215f582e8f99f43269e8ecfbefbf80046c0d
        daemon_hash=c1ddc9030722c594861ac903f3338a46bd813fa8fa4094efa438c3bad85aac6c
    fi
}
startup_platform_supported() {
    lr_platform "$1" "$2" "$3" && return 0
    case "$1:$2:$3" in
        BZ.6.7.63:mipsle:U6-Lite|BZ.8.8.16:arm:U6-Enterprise|BZ.8.8.16:arm:U6-Mesh)
            return 0 ;;
        *) return 1 ;;
    esac
}
startup_supported() {
    startup_version=$(cat /etc/version 2>/dev/null) || return 1
    startup_board=$(sed -n 's/^board.name=//p' /etc/board.info 2>/dev/null) || return 1
    startup_platform_supported "$startup_version" "$arch" "$startup_board"
}

# One canonical decimal IPv4 address/prefix. Never advertise a default route.
network() {
    case $1 in ''|*[!0-9./]*) return 1 ;; esac
    say "$1" | awk '
    function decimal(x) { return x ~ /^(0|[1-9][0-9]?[0-9]?)$/ }
    {
        if (split($0,a,"/") != 2 || split(a[1],ip,"[.]") != 4 ||
            !decimal(a[2]) || a[2]+0 < 1 || a[2]+0 > 32) exit 1
        for (i=1; i<=4; i++) {
            if (!decimal(ip[i]) || ip[i]+0 > 255) exit 1
            bits=a[2]-8*(i-1)
            block=256
            while (bits-- > 0 && block>1) block/=2
            if (i>1) out=out "."
            octet=int(ip[i]/block)*block
            out=out octet
        }
        print out "/" a[2]
    }'
}

bridge() {
    info=$(ip -4 addr show dev br0) || return 1
    say "$info" | awk '$1=="inet" {addr=$2;n++} END {if(n!=1) exit 1; print addr}'
}

choose() {
    policy=explicit
    route=
    addr=$(bridge 2>/dev/null) || addr=
    lan=$(network "$addr") || lan=
    say "1) AP only (clear advertised routes)"
    say "2) AP and br0 LAN (${addr:-unknown} -> ${lan:-unavailable})"
    if [ "${lr:-no}" = no ]; then say "3) AP and another IPv4 subnet"; fi
    ask "Mode [1]"
    case $answer in
        ''|1) return ;;
        2) [ -n "$lan" ] || die "Need exactly one br0 IPv4 address"; route=$lan; policy=bridge ;;
        3) [ "${lr:-no}" = no ] || die "Use mode 2 for AC LR"
           ask "IPv4 network/prefix"
           route=$(network "$answer") || die "Invalid IPv4 CIDR (prefix 1-32)"
           [ "$answer" = "$route" ] || die "Use network address $route" ;;
        *) die "Unknown mode" ;;
    esac
    confirm "Advertise $route to your tailnet?" || { say Cancelled; exit 0; }
}

parse_preferences() {
    dns_arg='' routes_arg=''
    for flag do
        case "$flag" in
            --accept-dns=true|--accept-dns=false)
                [ -z "$dns_arg" ] || die "Duplicate DNS flag"
                dns_arg=${flag#*=} ;;
            --accept-routes=true|--accept-routes=false)
                [ -z "$routes_arg" ] || die "Duplicate routes flag"
                routes_arg=${flag#*=} ;;
            *) die "Expected --accept-dns=true|false or --accept-routes=true|false" ;;
        esac
    done
}

load_preferences() {
    dns=false routes=false
    if [ -f "$S/preferences" ]; then
        pair=$(cat "$S/preferences") || die "Cannot read preferences"
        case "$pair" in
            true:true|true:false|false:true|false:false)
                dns=${pair%:*} routes=${pair#*:} ;;
            *) die "Invalid saved preferences" ;;
        esac
    fi
}
save_preferences() {
    say "$dns:$routes" > "$S/preferences.tmp" || die "Cannot save preferences"
    mv "$S/preferences.tmp" "$S/preferences" || die "Cannot replace preferences"
}
prompt_preference() {
    ask "$1 [y/n, Enter keeps $2]"
    case "$answer" in
        y|Y|yes|true) value=true ;;
        n|N|no|false) value=false ;;
        '') value=$2 ;;
        *) die "Please answer y or n" ;;
    esac
}
choose_preferences() {
    load_preferences
    if [ -z "$dns_arg" ]; then
        prompt_preference "Accept DNS settings from Tailscale?" "$dns"
        dns=$value
    else dns=$dns_arg; fi
    if [ -z "$routes_arg" ]; then
        prompt_preference "Accept subnet routes advertised by other tailnet nodes?" "$routes"
        routes=$value
    else routes=$routes_arg; fi
    say "Tailscale preferences: accept-dns=$dns accept-routes=$routes"
}
read_preferences() {
    prefs=$(cli debug prefs) || return 1
    dns=$(say "$prefs" | awk '$1=="\"CorpDNS\":" {sub(/,$/,"",$2); print $2}')
    routes=$(say "$prefs" | awk '$1=="\"RouteAll\":" {sub(/,$/,"",$2); print $2}')
    case "$dns:$routes" in
        true:true|true:false|false:true|false:false) say "Tailscale preferences: accept-dns=$dns accept-routes=$routes" ;;
        *) return 1 ;;
    esac
}
set_preferences() {
    owned daemon "$TD" || die "Managed daemon offline"
    binaries || die "Invalid binaries"
    set --
    if [ -n "$dns_arg" ]; then set -- "$@" "--accept-dns=$dns_arg"; fi
    if [ -n "$routes_arg" ]; then set -- "$@" "--accept-routes=$routes_arg"; fi
    cli set "$@" || die "Cannot apply preferences"
    read_preferences || die "Cannot verify preferences"
    save_preferences
    if [ -f "$BOOT" ]; then say "Run --enable-startup again to update flash."; fi
}

exists() { [ -e "$1" ] || [ -L "$1" ]; }
check_dir() {
    exists "$1" || return 0
    [ ! -L "$1" ] && [ -d "$1" ] &&
        [ "$(stat -c '%u:%a' "$1")" = 0:700 ] &&
        [ ! -L "$1/.owner" ] && [ -f "$1/.owner" ] &&
        [ "$(cat "$1/.owner")" = "$MARK" ] || die "Unmanaged or unsafe directory $1. Preserve it separately first."
    awk -v d="$1" '$2==d || index($2,d"/")==1 {exit 1}' /proc/mounts ||
        die "Cannot safely operate on mounted directory $1"
}
make_dir() {
    mkdir "$1" || die "Cannot create $1"
    say "$MARK" > "$1/.owner" || { rm -f "$1/.owner"; rmdir "$1"; die "Cannot mark $1"; }
}

verify() {
    [ -f "$2" ] && [ ! -L "$2" ] || return 1
    result=$(sha256sum "$2") && [ "${result%% *}" = "$1" ]
}
binaries() {
    [ ! -L "$BIN" ] && [ -x "$TS" ] && [ -x "$TD" ] &&
    verify "$cli_hash" "$TS" &&
    verify "$daemon_hash" "$TD"
}
available_ram() { awk '/^MemAvailable:/ {print $2}' /proc/meminfo; }
check_space() {
    free=$(df -k /tmp | awk 'END {print $(NF-2)}')
    case $free in ''|*[!0-9]*) die "Cannot determine /tmp space" ;; esac
    required=117000
    if [ "$lr" = yes ]; then
        required=40960
        ram=$(available_ram)
        case $ram in ''|*[!0-9]*) die "Cannot determine available RAM" ;; esac
        say "AC LR MIPS. Free /tmp: $free KiB, available RAM: $ram KiB"
        [ "$ram" -ge 65536 ] || die "AC LR needs 65536 KiB available RAM"
    elif [ "$compact" = yes ]; then
        required=73728
        ram=$(available_ram)
        case $ram in ''|*[!0-9]*) die "Cannot determine available RAM" ;; esac
        [ "$ram" -ge 90112 ] || die "U6+ needs 90112 KiB available RAM, found $ram"
        say "U6+ compact ARM64 installation"
    fi
    [ "$free" -ge "$required" ] || die "Need $required KiB free in /tmp, found $free"
}
# For the pinned ARM64 ELF files keep through the last PT_LOAD byte.
# Clear e_shoff and e_shentsize/e_shnum/e_shstrndx for the omitted sections.
compact_elf() {
    head -c "$2" > "$1" && cat >/dev/null &&
    dd if=/dev/zero of="$1" bs=1 seek=40 count=8 conv=notrunc 2>/dev/null &&
    dd if=/dev/zero of="$1" bs=1 seek=58 count=6 conv=notrunc 2>/dev/null &&
    verify "$3" "$1" && chmod 700 "$1"
}
compact_download() (
    # BusyBox ash on the U6+ supports pipefail.
    # shellcheck disable=SC3040
    set -o pipefail
    trap 'rm -f "$R/first" "$R/last"' EXIT
    # Verify the complete archive before tar. Release the first 24 MiB
    # during the second pass, before writing most of the CLI.
    for part in first last; do
        case $part in
            first) range=0-25165823 limit=25165824 ;;
            last) range=25165824- limit=$((size-25165824)) ;;
        esac
        curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 \
            --max-time 240 --retry 2 --range "$range" --max-filesize "$limit" \
            -o "$R/$part" "https://pkgs.tailscale.com/stable/$PKG.tgz" || exit 1
    done
    digest=$(cat "$R/first" "$R/last" | sha256sum) || exit 1
    [ "${digest%% *}" = "$HASH" ] || die "Archive SHA-256 mismatch"
    mkdir "$BIN" || exit 1
    cat "$R/first" "$R/last" | tar -xzOf - "$PKG/tailscaled" |
        compact_elf "$TD" 28344416 "$daemon_hash" || exit 1
    (cat "$R/first" && rm "$R/first" && cat "$R/last") |
        tar -xzOf - "$PKG/tailscale" |
        compact_elf "$TS" 21964736 "$cli_hash" || exit 1
    rm "$R/last"
)
download() {
    check_space
    if [ "$lr" = yes ]; then
        say "Downloading $PKG.gz"
        curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 \
            --max-time 240 --retry 2 --max-filesize "$size" -o "$R/package.gz" \
            "https://github.com/mondychan/unifi-tailscale/releases/download/ac-lr-router-v1.106.6/$PKG.gz" ||
            die "AC LR download failed"
        verify "$HASH" "$R/package.gz" || die "AC LR archive SHA-256 mismatch"
        ram=$(available_ram)
        case $ram in ''|*[!0-9]*) die "Cannot determine available RAM" ;; esac
        [ "$ram" -ge 53248 ] || die "Insufficient RAM for extraction"
        gunzip -c "$R/package.gz" > "$TD" && verify "$daemon_hash" "$TD" &&
            rm "$R/package.gz" && chmod 700 "$TD" && ln "$TD" "$TS" ||
            die "AC LR extraction, verification or hard link failed"
        return
    fi
    say "Downloading $PKG.tgz"
    if [ "$compact" = yes ]; then
        compact_download || die "Compact download or extraction failed"
        return
    fi
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 \
        --max-time 240 --retry 2 --max-filesize "$size" \
        -o "$R/package" "https://pkgs.tailscale.com/stable/$PKG.tgz" || die "Download failed"
    verify "$HASH" "$R/package" || die "Archive SHA-256 mismatch"
    tar -xzf "$R/package" -C "$R" "$PKG/tailscale" "$PKG/tailscaled" || die "Extraction failed"
    rm -f "$R/package" || die "Cannot release archive"
}
cli() { "$TS" --socket="$SOCK" "$@"; }

# Never trust pidof, the port or a PID file alone.
identity() {
    [ "$(readlink "/proc/$2/exe" 2>/dev/null)" = "$1" ] || return 1
    args=$(tr '\000' ' ' < "/proc/$2/cmdline") || return 1
    case $1 in
        "$TD") expected="$TD --tun=userspace-networking --state=$state_dir/tailscaled.state --socket=$SOCK --config=$R/start.json"
            if [ "$lr" = yes ]; then expected="$expected --no-logs-no-support"; fi
            [ "$args" = "$expected " ] ;;
        "$DB") [ "$args" = "$DB -F -E -P $R/ssh.pid -r $KEY -p $ADDR " ] ;;
        *) return 1 ;;
    esac
}
owned() {
    [ -f "$R/$1.pid" ] || return 1
    pid=$(cat "$R/$1.pid") || return 1
    case $pid in ''|0*|1|*[!0-9]*) return 1 ;; esac
    identity "$2" "$pid"
}
listener() {
    netstat -lntp 2>/dev/null | awk -v a="$ADDR" -v p="$pid/dropbear" \
        '$4==a && $6=="LISTEN" && $7==p {ok=1} END {exit !ok}'
}
# Refuse destructive cleanup if a managed executable or listener lost its PID.
consistent() {
    for n in $(pidof tailscaled 2>/dev/null) $(pidof dropbear 2>/dev/null); do
        if [ "$(readlink "/proc/$n/exe")" = "$TD" ]; then
            owned daemon "$TD" && [ "$pid" = "$n" ] || return 1
        elif identity "$DB" "$n"; then
            owned ssh "$DB" && [ "$pid" = "$n" ] || return 1
        fi
    done
}
stop_one() {
    owned "$1" "$2" || return 0
    target=$pid
    kill -TERM "$target" || return 1
    i=0
    while identity "$2" "$target"; do
        [ "$i" -lt 20 ] || return 1
        sleep 1
        i=$((i+1))
    done
}
cleanup() {
    rc=$?
    trap - EXIT
    trap '' INT TERM HUP
    if [ "$rollback" = yes ]; then
        if { [ "$new_db" = no ] || stop_one ssh "$DB"; } &&
           { [ "$new_td" = no ] || stop_one daemon "$TD"; } && consistent; then
            if [ "$new_r" = yes ]; then rm -rf "$R" || rc=1; fi
            if [ "$new_s" = yes ]; then rm -rf "$S" || rc=1; fi
        else
            say "Check managed processes before retrying removal" >&2
            rc=1
        fi
    fi
    case ${work:-} in /tmp/uts-save.??????) rm -rf "$work" || rc=1 ;; esac
    rmdir "$L" || rc=1
    exit "$rc"
}

# On BZ.6.7.63 the existing admin schedule is generated from system.cfg.
# Keep all flash operations out of the scheduled process.
BOOT="$S/service.sh"
JOB="cron.1.job.2"
COMMAND="/bin/sh $BOOT --service"
LINE="* * * * * $COMMAND"
has_line() { awk -v line="$1" '$0==line {ok=1} END {exit !ok}' "$2"; }
service_status() {
    if [ -f "$BOOT" ]; then
        say "Startup script installed"
        if has_line "$LINE" /etc/crontabs/admin && pidof crond >/dev/null; then
            say "UniFi scheduler active"
        else
            say "Schedule inactive. Check provisioning or pending reboot."
        fi
    else
        say "Startup disabled"
    fi
}

# BusyBox changed timeout syntax between firmware releases.
run_timeout() {
    seconds=$1
    shift
    if timeout 1 true >/dev/null 2>&1; then
        timeout "$seconds" "$@"
    else
        timeout -t "$seconds" "$@"
    fi
}

# Only change our exact three records. Never overwrite a controller job.
strip_job() {
    awk -v key="$JOB." -v cmd="$COMMAND" '
        index($0,key)==1 {
            if ($0==key "cmd=" cmd) c++
            else if ($0==key "schedule=* * * * *") t++
            else if ($0==key "status=enabled") e++
            else bad=1
            next
        }
        { if (index($0,cmd)) bad=1; print }
        END { if (bad || ((c+t+e)>0 && (c!=1 || t!=1 || e!=1))) exit 1 }
    ' "$1"
}

prepare_save() {
    startup_supported ||
        die "Startup unavailable on this model or firmware"
    for util in crontab cfgmtd cmp sort mktemp cp timeout; do
        command -v "$util" >/dev/null || die "Missing $util"
    done
    work=$(mktemp -d /tmp/uts-save.XXXXXX) || die "Cannot stage config"
    mkdir "$work/orig" "$work/new" "$work/read" || die "Cannot stage archive"
    cfgmtd -r -p "$work/orig" -f "$work/orig/cfg" >/dev/null 2>&1 || die "Cannot read saved config"
    strip_job "$work/orig/cfg" > "$work/base" || die "Saved job conflict"
    strip_job /tmp/system.cfg > "$work/live" ||
        die "Schedule conflict. Preserve the existing UniFi job."
    cmp "$work/base" "$work/live" || die "Live and saved configuration differ"
    strip_job /tmp/running.cfg > "$work/running" || die "Running job conflict"
    cmp "$work/base" "$work/running" || die "Provisioning in progress"
    cp -a "$work/orig/persistent" "$work/new/" || die "Cannot copy saved data"
    stage=$work/new/persistent/tailscale
    check_dir "$stage"
    if exists "$stage"; then
        [ -f "$stage/service.sh" ] || die "Unrecognized stored data"
        rm -rf "$stage" || die "Cannot stage deletion"
    fi
    cp "$work/base" "$work/new/cfg" || die "Cannot stage configuration"
}

verify_save() {
    cfgmtd -r -p "$work/read" -f "$work/read/cfg" >/dev/null 2>&1 || return 1
    cmp "$work/new/cfg" "$work/read/cfg" || return 1
    if [ -d "$stage" ]; then
        for item in .owner service.sh tailscaled.state route policy preferences; do
            cmp "$stage/$item" "$work/read/persistent/tailscale/$item" || return 1
        done
    else
        ! exists "$work/read/persistent/tailscale"
    fi
}
sync_schedule() {
    for cfg in /tmp/system.cfg /tmp/running.cfg; do
        [ -f "$cfg" ] && [ ! -L "$cfg" ] || die "Unexpected config path"
        strip_job "$cfg" > "$work/current" || die "Schedule changed"
        cmp "$work/base" "$work/current" || die "Controller changed $cfg"
        if ! cmp -s "$cfg" "$work/new/cfg"; then
            cp -p "$cfg" "$work/updated" || die "Cannot stage $cfg"
            cat "$work/new/cfg" > "$work/updated" || die "Cannot prepare $cfg"
            mv "$work/updated" "$cfg" || die "Cannot update $cfg"
        fi
    done
}

commit_save() {
    if [ "$lr" = yes ]; then
        # The AC LR cfg partition is 256 KiB. Bound the raw staging archive as well.
        tar -cf "$work/size.tar" -C "$work/new" . || die "Cannot measure configuration"
        [ "$(stat -c %s "$work/size.tar")" -le 163840 ] || die "AC LR configuration too large"
    fi
    strip_job /tmp/system.cfg > "$work/check" || die "Live job conflict"
    cmp "$work/check" "$work/base" ||
        die "Configuration changed during save"
    trap '' HUP INT TERM
    if cfgmtd -w -p "$work/new" -f "$work/new/cfg" && verify_save; then
        sync_schedule
        say "Saved UniFi configuration and verified readback"
    else
        cfgmtd -w -p "$work/orig" -f "$work/orig/cfg" || die "Restore failed. Keep LAN access and inspect before reboot"
        die "Verification failed. Requested restoration of prior configuration"
    fi
    trap 'exit 1' HUP INT TERM
}

enable_service() {
    owned daemon "$TD" || die "Daemon offline"
    binaries || die "Run --install first"
    if [ "$lr" = yes ]; then
        say "Experimental AC LR startup. Keep LAN recovery access. Reboot recovery is unverified."
        [ -s "$R/tailscaled.state" ] || die "Missing runtime identity"
        cp "$R/tailscaled.state" "$S/identity.tmp" && mv "$S/identity.tmp" "$S/tailscaled.state" ||
            die "Cannot stage AC LR identity"
    fi
    [ -s "$S/tailscaled.state" ] || die "Missing identity"
    cli ip -4 >/dev/null || die "Connect Tailscale first"
    [ -f "$S/route" ] && [ -f "$S/policy" ] || die "Run --install to confirm routes"
    prepare_save
    for entry in cron.status=enabled cron.1.status=enabled cron.1.user=admin cron.1.job.1.status=enabled; do
        has_line "$entry" "$work/base" || die "Expected UniFi schedule missing"
    done
    make_dir "$stage"
    read_preferences || die "Cannot verify preferences"
    save_preferences
    cp "$0" "$stage/service.sh" || die "Cannot stage script"
    cp "$S/route" "$S/policy" "$S/preferences" "$S/tailscaled.state" "$stage/" ||
        die "Cannot stage startup"
    {
        say "$JOB.cmd=$COMMAND"
        say "$JOB.schedule=* * * * *"
        say "$JOB.status=enabled"
    } >> "$work/new/cfg" || die "Cannot stage job"
    sort "$work/new/cfg" > "$work/sorted" || die "Cannot sort config"
    mv "$work/sorted" "$work/new/cfg" || die "Cannot sort"
    if cmp -s "$work/orig/cfg" "$work/new/cfg" &&
       cmp -s "$stage/service.sh" "$work/orig/persistent/tailscale/service.sh" &&
       cmp -s "$stage/preferences" "$work/orig/persistent/tailscale/preferences" &&
       cmp -s "$stage/policy" "$work/orig/persistent/tailscale/policy" &&
       cmp -s "$stage/route" "$work/orig/persistent/tailscale/route" &&
       cmp -s "$stage/tailscaled.state" "$work/orig/persistent/tailscale/tailscaled.state"; then
        say "Startup already saved"
    else
        confirm "Write the approved route and node identity to UniFi configuration flash?" || return 0
        commit_save
    fi
    cp "$stage/service.sh" "$S/service.tmp" || die "Cannot copy service"
    mv "$S/service.tmp" "$BOOT" ||
        die "Saved. Reboot required to load service."
    say "Schedule takes effect on reboot"
}

run_service() {
    [ "$0" = "$BOOT" ] && [ -s "$S/tailscaled.state" ] || die "Missing startup data"
    if owned daemon "$TD" && owned ssh "$DB" && listener && [ -S "$SOCK" ]; then return 0; fi
    ip route | grep -q '^default ' || return 1
    load_preferences
    route=$(cat "$S/route") || die "Missing route"
    if [ -n "$route" ]; then
        [ "$(network "$route")" = "$route" ] || die "Invalid saved network"
        policy=$(cat "$S/policy") || die "Missing policy"
        if [ "$policy" = bridge ]; then
            [ "$(network "$(bridge)")" = "$route" ] || route=
        fi
    fi
    install
}

status() {
    service_status
    if owned ssh "$DB" && listener; then say "SSH $ADDR (PID $pid)"
    else say "Managed SSH $ADDR inactive"; fi
    if ! owned daemon "$TD"; then
        say "Managed tailscaled stopped. Live IP and advertised routes unavailable."
        return
    fi
    say "tailscaled PID $pid (userspace)"
    if [ "$mode" = --status ]; then binaries || die "Invalid binaries"; fi
    cli status || return 1
    ipv4=$(cli ip -4) || return 1
    say "Tailscale IPv4 $ipv4"
    read_preferences || return 1
    say "$prefs" | awk '
        /"AdvertiseRoutes":/ {show=1;found=1}
        show {print; if (/null|]/) exit}
        END {if(!found) exit 1}'
}

install() {
    for cmd in hexdump sha256sum curl tar df nohup netstat ip; do
        command -v "$cmd" >/dev/null || die "Missing $cmd"
    done
    [ -d /etc/persistent ] && [ ! -L /etc/persistent ] || die "Unsafe persistent storage"
    [ -x "$DB" ] && [ -s "$KEY" ] || die "Missing Dropbear or RSA host key"
    if [ "$lr" = yes ]; then
        for cmd in gunzip ln; do command -v "$cmd" >/dev/null || die "Missing $cmd"; done
        say "Experimental AC LR: DNS and incoming routes disabled. Startup requires an explicit save."
        dns=false routes=false
        if [ "$mode" != --service ]; then choose; fi
        if [ -n "$route" ]; then
            [ "$policy" = bridge ] && [ "$(network "$(bridge)")" = "$route" ] ||
                die "AC LR only supports the current br0 network"
        fi
    elif [ "$mode" != --service ]; then
        choose
        choose_preferences
    fi
    if ! owned daemon "$TD"; then
        ! pidof tailscaled >/dev/null || die "Another tailscaled is running"
    fi
    if ! owned ssh "$DB"; then
        ports=$(netstat -lnt) || die "Cannot read listeners"
        say "$ports" | awk '$4 ~ /:2222$/ {exit 1}' || die "Port 2222 already in use"
    fi
    rollback=yes
    if ! exists "$R"; then
        make_dir "$R"
        new_r=yes
        download
    fi
    binaries || die "Missing or invalid Tailscale binaries"
    "$TS" version || die "Cannot execute CLI"
    if ! exists "$S"; then
        make_dir "$S"
        new_s=yes
    fi
    if [ "$lr" = yes ] && [ ! -e "$R/tailscaled.state" ] && [ -s "$S/tailscaled.state" ]; then
        cp "$S/tailscaled.state" "$R/tailscaled.state" || die "Cannot restore AC LR identity"
    fi
    first_login=no
    [ -s "$state_dir/tailscaled.state" ] || first_login=yes
    if ! owned daemon "$TD"; then
        # Start disconnected even when a prior session advertised routes.
        say '{"version":"alpha0","locked":false,"enabled":false,"acceptDNS":false,"acceptRoutes":false,"advertiseRoutes":[]}' \
            > "$R/start.json" || die "Cannot write initial preferences"
        rm -f "$SOCK" || die "Cannot clear stale socket"
        set -- --tun=userspace-networking --state="$state_dir/tailscaled.state" --socket="$SOCK" --config="$R/start.json"
        if [ "$lr" = yes ]; then set -- "$@" --no-logs-no-support; fi
        nohup "$TD" "$@" </dev/null >/dev/null 2>&1 &
        child=$!
        new_td=yes
        if [ "$lr" = yes ]; then
            echo 900 > "/proc/$child/oom_score_adj" || say "Warning: cannot adjust OOM priority"
        fi
        say "$child" > "$R/daemon.pid" || die "Cannot save PID"
        i=0
        until owned daemon "$TD" && [ -S "$SOCK" ] && cli status --json >/dev/null 2>&1; do
            kill -0 "$child" 2>/dev/null && [ "$i" -lt 45 ] || die "Daemon failed to start"
            sleep 1
            i=$((i+1))
        done
    fi
    [ -S "$SOCK" ] || die "Missing daemon socket"
    if ! owned ssh "$DB"; then
        nohup "$DB" -F -E -P "$R/ssh.pid" -r "$KEY" -p "$ADDR" </dev/null >/dev/null 2>&1 &
        db_child=$!
        new_db=yes
        sleep 1
        owned ssh "$DB" && [ "$pid" = "$db_child" ] || die "Dropbear failed to start"
    fi
    listener || die "Loopback SSH bind failed"
    # Bare up preserves non-default preferences only for a known profile.
    if [ "$first_login" = yes ] || cli status --json | grep -q '"BackendState": *"NeedsLogin"'; then
        [ "$mode" != --service ] || die "Interactive login required"
        set -- --accept-dns="$dns" --accept-routes="$routes"
        set -- "$@" --advertise-routes="$route"
        cli up "$@" ||
            die "Tailscale login failed"
    else
        set -- --accept-dns="$dns" --accept-routes="$routes"
        set -- "$@" --advertise-routes="$route"
        cli set "$@" ||
            die "Cannot apply Tailscale preferences"
        if [ "$mode" = --service ]; then
            run_timeout 90 "$TS" --socket="$SOCK" up || die "Connection failed"
        else
            cli up || die "Tailscale connection failed"
        fi
    fi
    status || die "Could not verify Tailscale status"
    [ -n "${ipv4:-}" ] || die "No Tailscale IPv4"
    rollback=no
    [ -z "$route" ] || say "Check route approval in your Tailscale admin console."
    say "SSH via Tailscale: ssh -p 2222 admin@$ipv4"
    if [ "$mode" != --service ]; then
        save_preferences
        say "$policy" > "$S/policy" || die "Cannot save mode"
        say "$route" > "$S/route" || die "Could not record route"
        if startup_supported; then
            say "Run --enable-startup to save these settings for reboot."
        else
            say "Temporary installation. Re-run after reboot. Startup is untested on this model."
        fi
    fi
}

remove_installation() {
    if ! exists "$R" && ! exists "$S"; then say "Nothing managed to remove."; return; fi
    if [ "$yes" = no ]; then
        confirm "Delete all managed Tailscale data, including identity and received files?" ||
            { say Cancelled; return; }
    fi
    if exists "$BOOT"; then
        prepare_save
        commit_save
        if has_line "$LINE" /etc/crontabs/admin; then
            awk -v line="$LINE" '$0!=line' /etc/crontabs/admin > "$work/admin" || die "Cannot filter live schedule"
            crontab -c /etc/crontabs -u admin "$work/admin" || die "Cannot update live schedule"
        fi
        say "Saved schedule removed."
    fi
    if owned daemon "$TD"; then
        binaries || die "Invalid binaries"
        cli set --advertise-routes= || die "Cannot withdraw routes"
    elif pidof tailscaled >/dev/null; then
        die "Unmanaged daemon active. State may be in use"
    fi
    stop_one daemon "$TD" || die "Failed to stop daemon"
    stop_one ssh "$DB" || die "Failed to stop SSH listener"
    consistent || die "Process still running"
    rm -rf "$R" || die "Runtime removal failed"
    if [ "$S" != "$R" ]; then rm -rf "$S" || die "State removal failed"; fi
    if exists "$R" || exists "$S"; then die "Files remain"; fi
    say "Managed daemon and SSH listener absent. Removed runtime, binaries, socket, PIDs, state and caches."
    say "Check your tailnet device list separately."
    if [ "$yes" = yes ] || confirm "Reboot the AP now?"; then
        sync || die "Sync failed"
        case $work in /tmp/uts-save.??????) rm -rf "$work" || die "Cannot clear staging" ;; esac
        rmdir "$L" || die "Cannot release lock"
        trap - EXIT
        reboot || die "Reboot failed"
    fi
}

main() {
    yes=no work='' dns_arg='' routes_arg=''
    case ${1:-} in
        --install|--set)
            mode=$1
            shift
            if [ "$mode" = --set ] && [ "$#" -eq 0 ]; then die "Specify a preference"; fi
            parse_preferences "$@" ;;
        *)
    case $# in
        0) mode=interactive ;;
        1) case $1 in
            --help) usage; return ;;
            --version) say "unifi-tailscale 1.5.1"; return ;;
            --check|--status|--remove|--enable-startup|--service) mode=$1 ;;
            *) die "Invalid argument. See --help" ;;
           esac ;;
        2) [ "$1" = --remove ] && [ "$2" = --yes ] || die "Invalid combination"
           mode=--remove; yes=yes ;;
        *) die "Too many arguments" ;;
    esac ;;
    esac
    [ "$(id -u)" = 0 ] || die "Run as root"
    for cmd in grep stat awk readlink tr pidof cat rm sleep rmdir; do
        command -v "$cmd" >/dev/null || die "Missing $cmd"
    done
    detect_package
    if [ "$lr" = yes ]; then
        [ "$mode" != --set ] && [ "$dns_arg" != true ] && [ "$routes_arg" != true ] ||
            die "AC LR keeps DNS and incoming routes disabled"
        state_dir=$R
    else
        state_dir=$S
    fi
    if [ "$mode" = --check ]; then
        say "CPU $machine, Tailscale package $PKG"
        if startup_supported; then say "Startup supported"; else say "Startup disabled for this firmware or CPU"; fi
        check_dir "$R"
        if exists "$R"; then binaries || die "Invalid installed binaries"; say "Installed binaries verified"
        else check_space; say "Enough /tmp space for download"; fi
        return
    fi
    rollback=no new_r=no new_s=no new_td=no new_db=no
    mkdir "$L" || die "Installer lock unavailable"
    trap cleanup EXIT
    trap 'exit 1' INT TERM HUP
    [ ! -L /etc/persistent ] || die "Unsafe persistent storage"
    check_dir "$R"
    check_dir "$S"
    consistent || die "Managed PID mismatch"
    export HOME="$S" XDG_CACHE_HOME="$S/cache" TMPDIR="$R"
    case $mode in
        --remove) remove_installation ;;
        --status) status ;;
        --set) set_preferences ;;
        --enable-startup) enable_service ;;
        --service) startup_supported || die "Unsupported startup platform"; run_service >/dev/null 2>&1 ;;
        interactive) confirm "Install or update Tailscale?" || return 0; install ;;
        --install) install ;;
    esac
}

main "$@"
