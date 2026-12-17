#!/bin/sh
# UniFi U6-Lite / BusyBox ash. No boot hooks or firmware writes.
set -u
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
R=/tmp/unifi-tailscale
S=/etc/persistent/tailscale
L=/tmp/unifi-tailscale-installer.lock
PKG=tailscale_1.106.6_mipsle
BIN=$R/$PKG
TS=$BIN/tailscale
TD=$BIN/tailscaled
SOCK=$R/tailscaled.sock
DB=/usr/sbin/dropbear
KEY=/var/run/dropbear_rsa_host_key
ADDR=127.0.0.1:2222
MARK=unifi-tailscale-v1
HASH=36b447847894dd056c958ed95401f1a2783221f88fee87ad94e3f26f1bebad33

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
  --status         Show managed processes, IP and advertised routes
  --remove         Delete managed state and runtime, then offer reboot
  --remove --yes   Delete without prompts and REBOOT automatically
  --version        Print installer version
  --help           Show help
Modes: 1 AP only, 2 advertise br0, 3 enter an IPv4 network.
Advertising requires confirmation. Run again after every reboot.
EOF
}

architecture() {
    case "$1:$2" in
        mips:7f454c460101|mipsel:7f454c460101|mipsle:7f454c460101) say mipsle ;;
        *) return 1 ;;
    esac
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
    route=
    addr=$(bridge 2>/dev/null) || addr=
    lan=$(network "$addr") || lan=
    say "1) AP only (clear advertised routes)"
    say "2) AP and br0 LAN (${addr:-unknown} -> ${lan:-unavailable})"
    say "3) AP and another IPv4 subnet"
    ask "Mode [1]"
    case $answer in
        ''|1) return ;;
        2) [ -n "$lan" ] || die "Need exactly one br0 IPv4 address"; route=$lan ;;
        3) ask "IPv4 network/prefix"
           route=$(network "$answer") || die "Invalid IPv4 CIDR (prefix 1-32)"
           [ "$answer" = "$route" ] || die "Use network address $route" ;;
        *) die "Unknown mode" ;;
    esac
    confirm "Advertise $route to your tailnet?" || { say Cancelled; exit 0; }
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
    verify ab9a8e195e96b4c06a94aec8af1fdc1fbb2cdba23fc5b96469ce761bfaa2eaa6 "$TS" &&
    verify 5f152c68e01ec2b2a27f1a1e22b38b618000270ffb00a4e5e6aa42f33bc8c4f1 "$TD"
}
download() {
    free=$(df -k /tmp | awk 'END {print $(NF-2)}')
    case $free in ''|*[!0-9]*) die "Cannot determine /tmp space" ;; esac
    [ "$free" -ge 117000 ] || die "Need 117000 KiB free in /tmp, found $free"
    say "Downloading $PKG.tgz"
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 \
        --max-time 240 --retry 2 --max-filesize 36721476 \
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
        "$TD") [ "$args" = "$TD --tun=userspace-networking --state=$S/tailscaled.state --socket=$SOCK --config=$R/start.json " ] ;;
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
    rmdir "$L" || rc=1
    exit "$rc"
}

status() {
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
    prefs=$(cli debug prefs) || return 1
    say "$prefs" | awk '
        /"AdvertiseRoutes":/ {show=1;found=1}
        show {print; if (/null|]/) exit}
        END {if(!found) exit 1}'
}

install() {
    for cmd in hexdump sha256sum curl tar df nohup netstat ip; do
        command -v "$cmd" >/dev/null || die "Missing $cmd"
    done
    architecture "$(uname -m)" "$(hexdump -n 6 -e '6/1 "%02x"' /bin/busybox)" >/dev/null ||
        die "Requires MIPS32 little endian"
    [ -d /etc/persistent ] && [ ! -L /etc/persistent ] || die "Unsafe persistent storage"
    [ -x "$DB" ] && [ -s "$KEY" ] || die "Missing Dropbear or RSA host key"
    choose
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
    first_login=no
    [ -s "$S/tailscaled.state" ] || first_login=yes
    if ! owned daemon "$TD"; then
        # Start disconnected even when a prior session advertised routes.
        say '{"version":"alpha0","locked":false,"enabled":false,"acceptDNS":false,"acceptRoutes":false,"advertiseRoutes":[]}' \
            > "$R/start.json" || die "Cannot write initial preferences"
        rm -f "$SOCK" || die "Cannot clear stale socket"
        nohup "$TD" --tun=userspace-networking --state="$S/tailscaled.state" \
            --socket="$SOCK" --config="$R/start.json" </dev/null >/dev/null 2>&1 &
        child=$!
        new_td=yes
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
        cli up --accept-dns=false --accept-routes=false --advertise-routes="$route" ||
            die "Tailscale login failed"
    else
        cli set --accept-dns=false --accept-routes=false --advertise-routes="$route" ||
            die "Cannot apply Tailscale preferences"
        cli up || die "Tailscale connection failed"
    fi
    status || die "Could not verify Tailscale status"
    [ -n "${ipv4:-}" ] || die "No Tailscale IPv4"
    rollback=no
    [ -z "$route" ] || say "Check route approval in your Tailscale admin console."
    say "SSH via Tailscale: ssh -p 2222 admin@$ipv4"
    say "Run the installer again after reboot."
}

remove_installation() {
    if ! exists "$R" && ! exists "$S"; then say "Nothing managed to remove."; return; fi
    if [ "$yes" = no ]; then
        confirm "Delete all managed Tailscale data, including identity and received files?" ||
            { say Cancelled; return; }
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
    rm -rf "$R" "$S" || die "Removal failed"
    if exists "$R" || exists "$S"; then die "Files remain"; fi
    say "Managed daemon and SSH listener absent. Removed runtime, binaries, socket, PIDs, state and caches."
    say "No boot hooks or cron jobs installed. Check your tailnet device list separately."
    if [ "$yes" = yes ] || confirm "Reboot the AP now?"; then
        sync || die "Sync failed"
        rmdir "$L" || die "Cannot release lock"
        trap - EXIT
        reboot || die "Reboot failed"
    fi
}

main() {
    yes=no
    case $# in
        0) mode=interactive ;;
        1) case $1 in
            --help) usage; return ;;
            --version) say "unifi-tailscale 1.0.0"; return ;;
            --install|--status|--remove) mode=$1 ;;
            *) die "Invalid argument. See --help" ;;
           esac ;;
        2) [ "$1" = --remove ] && [ "$2" = --yes ] || die "Invalid combination"
           mode=--remove; yes=yes ;;
        *) die "Too many arguments" ;;
    esac
    [ "$(id -u)" = 0 ] || die "Run as root"
    for cmd in grep stat awk readlink tr pidof cat rm sleep rmdir; do
        command -v "$cmd" >/dev/null || die "Missing $cmd"
    done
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
        interactive) confirm "Install or update Tailscale?" || return 0; install ;;
        --install) install ;;
    esac
}

main "$@"
