#!/usr/bin/env bash
# =====================================================================
#  ElevoHost - VPS Network Fix          https://elevohost.com
#  Adds an on-link default route (netplan or ifupdown) and restores it.
#  Target: Ubuntu / Debian (netplan, ifupdown) and AlmaLinux / Rocky / CentOS
#  (NetworkManager, ifcfg). Run as root.
#
#  Run on the broken VPS from the VNC console (one line):

# ip r a 0/0 via $(grep -shoP '(via:|way|Y=)\W*\K[\d.]+' /etc/{net*/*,sys*/n*/if*}|head -1) dev eth0 onlink;curl -L github.com/tanim1823/elevohost-tools/raw/main/vps-netfix.sh|bash

#  After "NETWORK IS ONLINE", reboot and check with: ip route
# =====================================================================

# ---------------------------------------------------------------------
#  UI. Fancy mode (Unicode + 256 colors + animation) is used on SSH
#  terminals. The VNC console (TERM=linux) and logs get plain ASCII.
# ---------------------------------------------------------------------
FANCY=0 ANIM=0 C256=0
if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
    ANIM=1
    if [ "${TERM:-}" != linux ]; then
        case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) FANCY=1 ;; esac
    fi
    case "${TERM:-}${COLORTERM:-}" in *256color*|*truecolor*|*24bit*) C256=1 ;; esac
fi

N=$'\e[0m'
if [ "$C256" = 1 ]; then
    ACC=$'\e[38;5;45m' GOOD=$'\e[1;38;5;84m' WARN=$'\e[1;38;5;214m' BAD=$'\e[1;38;5;203m'
    DIM=$'\e[38;5;245m' TXT=$'\e[1;38;5;255m'
    GRAD=($'\e[38;5;51m' $'\e[38;5;45m' $'\e[38;5;39m' $'\e[38;5;75m' $'\e[38;5;141m')
else
    ACC=$'\e[1;36m' GOOD=$'\e[1;32m' WARN=$'\e[1;33m' BAD=$'\e[1;31m'
    DIM=$'\e[1;30m' TXT=$'\e[1;37m'
    GRAD=($'\e[1;36m' $'\e[1;36m' $'\e[1;34m' $'\e[1;34m' $'\e[1;35m')
fi
BG_G=$'\e[1;30;42m' BG_R=$'\e[1;37;41m' BG_Y=$'\e[1;30;43m'

if [ "$FANCY" = 1 ]; then
    S_OK='✔' S_FAIL='✖' S_SKIP='●' S_NEXT='›' DOT='·' BF='━' BE='─' BL_='' BR_=''
    FR=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    TL='╭' TR='╮' BL='╰' BR='╯' H='─' V='│' ML='├' MR='┤'
else
    S_OK='+' S_FAIL='x' S_SKIP='~' S_NEXT='>' DOT='.' BF='#' BE='-' BL_='[' BR_=']'
    FR=('|' '/' '-' '\')
    TL='+' TR='+' BL='+' BR='+' H='-' V='|' ML='+' MR='+'
fi
BW=58
printf -v _r '%*s' 60 ''; LINE="  ${DIM}${_r// /$H}${N}"

rule() { printf -v _r '%*s' "$1" ''; printf '%s' "${_r// /$H}"; }

banner() {
    local i=0 line
    [ "$ANIM" = 1 ] && printf '\e[2J\e[H'
    printf '\n'
    while IFS= read -r line; do
        printf '%s%s%s\n' "${GRAD[i++]}" "$line" "$N"
        [ "$FANCY" = 1 ] && sleep 0.05
    done <<'ART'
   _____ _                 _   _           _   
  | ____| | _____   _____ | | | | ___  ___| |_ 
  |  _| | |/ _ \ \ / / _ \| |_| |/ _ \/ __| __|
  | |___| |  __/\ V / (_) |  _  | (_) \__ \ |_ 
  |_____|_|\___| \_/ \___/|_| |_|\___/|___/\__|
ART
    printf '  %s%s VPS Network Fix%s %s%*s%s\n' "$TXT" "$S_NEXT" "$N" "$ACC" 31 "elevohost.com" "$N"
    echo "$LINE"
}

mkbar() {
    local n=$1 i out=''
    for ((i = 1; i <= 4; i++)); do
        if [ "$i" -le "$n" ]; then out+="${GOOD}${BF}"; else out+="${DIM}${BE}"; fi
    done
    printf '%s%s%s%s%s' "$DIM" "$BL_" "$out" "$DIM$BR_" "$N"
}

STEP_OPEN=0 SPID='' PFX='' SN=0 T0=0 SLABEL='' SDOTS=''
EDGE=''

spin_start() {
    [ "$ANIM" = 1 ] || return 0
    printf '\e[?25l'
    (
        i=0
        while :; do
            printf '\r%s%s%s%s' "$PFX" "$ACC" "${FR[i % ${#FR[@]}]}" "$N"
            i=$((i + 1))
            sleep 0.08
        done
    ) &
    SPID=$!
}
spin_stop() {
    if [ -n "${SPID:-}" ]; then
        kill "$SPID" 2>/dev/null
        wait "$SPID" 2>/dev/null
        SPID=''
    fi
    [ "$ANIM" = 1 ] && printf '\e[?25h'
    return 0
}

step() {
    local pad=$((32 - ${#2})) d
    [ "$pad" -lt 2 ] && pad=2
    printf -v d '%*s' "$pad" ''
    d=${d// /$DOT}
    SN=$1 SLABEL=$2 SDOTS=$d
    T0=$(date +%s.%N 2>/dev/null || echo 0)
    PFX="  $(mkbar $((SN - 1))) ${DIM}${SN}/4${N} ${TXT}${2}${N} ${DIM}${d}${N} "
    STEP_OPEN=1
    printf '%s' "$PFX"
    spin_start
}

# finish ok|skip|fail "text"
finish() {
    local el sym col txt n
    spin_stop
    STEP_OPEN=0
    el=$(awk -v a="${T0:-0}" -v b="$(date +%s.%N 2>/dev/null || echo 0)" 'BEGIN{if (a>0) printf "%.1fs", b-a}')
    case $1 in
        ok)   sym=$S_OK   col=$GOOD txt="${2:-done}";  n=$SN ;;
        skip) sym=$S_SKIP col=$WARN txt="${2:-skipped}"; n=$SN ;;
        *)    sym=$S_FAIL col=$BAD  txt="${2:-failed}";  n=$((SN - 1)) ;;
    esac
    if [ "$ANIM" = 1 ]; then
        printf '\r\e[2K  %s %s%s/4%s %s%s%s %s%s%s ' "$(mkbar "$n")" "$DIM" "$SN" "$N" "$TXT" "$SLABEL" "$N" "$DIM" "$SDOTS" "$N"
    fi
    if [ "$FANCY" = 1 ]; then
        printf '%s%s %s%s %s%s%s\n' "$col" "$sym" "$txt" "$N" "$DIM" "$el" "$N"
    else
        case $1 in ok) printf '%s %-6s%s\n' "$BG_G" "OK" "$N" ;;
            skip) printf '%s %-6s%s %s%s%s\n' "$BG_Y" "SKIP" "$N" "$WARN" "$txt" "$N" ;;
            *) printf '%s %-6s%s\n' "$BG_R" "FAIL" "$N" ;; esac
    fi
}
ok()   { finish ok "${1:-}"; }
skip() { finish skip "${1:-}"; }
die()  {
    [ "${STEP_OPEN:-0}" = 1 ] && finish fail "failed"
    printf '\n  %s%s %s%s\n' "$BAD" "$S_FAIL" "$1" "$N"
}
row()  { printf '   %s%-11s%s %s%s%s\n' "$DIM" "$1" "$N" "$TXT" "$2" "$N"; }

# --- boxed summary ---
box_edge() { printf '  %s%s%s%s%s\n' "$EDGE" "$1" "$(rule "$BW")" "$2" "$N"; }
box_line() {  # $1 plain text (for width)  $2 colored text
    # symbols count as one column, even if the locale counts bytes
    local t=$1 pad
    t=${t//$S_OK/.}; t=${t//$S_FAIL/.}; t=${t//$S_NEXT/.}
    pad=$((BW - 1 - ${#t}))
    [ "$pad" -lt 0 ] && pad=0
    printf '  %s%s%s %s%*s%s%s%s\n' "$EDGE" "$V" "$N" "$2" "$pad" '' "$EDGE" "$V" "$N"
}
box_row() {
    local v="${2:0:40}"
    box_line "$(printf '%-11s %s' "$1" "$v")" "${DIM}$(printf '%-11s' "$1")${N} ${TXT}${v}${N}"
}

test_net() {
    local out gw addr ms rcv bk
    step 4 "Testing internet connection"
    if ! out=$(ping -c 3 -W 2 8.8.8.8 2>&1); then
        die "Network is still down. Send a screenshot of this screen."
        EDGE=$BAD
        box_edge "$TL" "$TR"
        box_line "$S_FAIL NETWORK IS STILL DOWN" "${BAD}${S_FAIL} NETWORK IS STILL DOWN${N}"
        box_edge "$BL" "$BR"
        ip -4 -br a
        ip route
        cat "$@"
        return 1
    fi
    ok

    gw=$(ip route | awk '/^default/{print $3; exit}')
    addr=$(ip -4 -o addr show scope global | awk '{print $4; exit}')
    ms=$(echo "$out" | awk -F/ '/^(rtt|round-trip)/{print $5}')
    rcv=$(echo "$out" | awk '/packets transmitted/{print $4 "/" $1}')
    # The backup is only needed if something went wrong: remove it on success
    # (set KEEP_BACKUP=1 to keep it). On any failure it is always kept.
    bk=$backup
    if [ "${KEEP_BACKUP:-0}" != 1 ]; then
        case "$backup" in
            */netfix-backup-*) rm -rf -- "$backup" && bk="removed (not needed)" ;;
        esac
    fi
    echo
    EDGE=$GOOD
    box_edge "$TL" "$TR"
    box_line "$S_OK NETWORK IS ONLINE" "${GOOD}${S_OK} NETWORK IS ONLINE${N}"
    box_line "  you can connect with SSH now" "  ${DIM}you can connect with SSH now${N}"
    box_edge "$ML" "$MR"
    box_row "Hostname"  "$(hostname)"
    box_row "IP Address" "${addr:-unknown}"
    box_row "Gateway"   "${gw:-unknown}"
    box_row "Latency"   "${ms:-?} ms  (${rcv:-?} replies)"
    box_row "Backup"    "$bk"
    box_row "Took"      "${SECONDS}s"
    box_edge "$ML" "$MR"
    box_line "$S_NEXT reboot, then check: ip route" "${WARN}${S_NEXT}${N} ${TXT}reboot${N}${DIM}, then check:${N} ${TXT}ip route${N}"
    box_edge "$BL" "$BR"
    echo
}

# Ubuntu/Debian without netplan: /etc/network/interfaces
fix_ifupdown() {
    local file="$1" iface gw

    step 1 "Backing up network config"
    mkdir -p "$backup" && cp "$file" "$backup"/interfaces || { die "Backup failed."; return 1; }
    ok

    step 2 "Applying on-link fix"
    # first IPv4 gateway and the interface it belongs to
    read -r iface gw <<<"$(awk '$1=="iface"{i=($3=="inet")?$2:""}
        $1=="gateway" && i!="" && $2~/^[0-9.]+$/{print i, $2; exit}' "$file")"
    [ -n "${gw:-}" ] || { die "No 'gateway' line found, nothing changed."; return 1; }
    if grep -Eq "^[[:space:]]*post-up .*default via $gw .*onlink" "$file"; then
        skip "ALREADY SET"
    else
        awk -v i="$iface" -v g="$gw" '{print}
            $1=="iface"{cur=($3=="inet")?$2:""}
            !done && $1=="gateway" && cur==i && $2==g {
                print "    post-up ip route replace default via " g " dev " i " onlink || true"; done=1}' \
            "$backup"/interfaces > "$file" || { cp "$backup"/interfaces "$file"; die "Edit failed, backup restored."; return 1; }
        ok
    fi
    [ -d "$cloud" ] && echo 'network: {config: disabled}' > "$cloud/99-disable-network-config.cfg"

    # no service restart: just set the live route
    step 3 "Setting default route"
    ip route replace default via "$gw" dev "$iface" onlink || { die "Could not add default route."; return 1; }
    ok

    test_net "$file"
}

# RHEL family (AlmaLinux/Rocky/CentOS): NetworkManager or ifcfg files
find_gw() {
    local g="${GW:-}" f
    [ -n "$g" ] && { echo "$g"; return; }
    if command -v nmcli >/dev/null; then
        g=$(nmcli -t -f NAME con show 2>/dev/null | while IFS= read -r c; do
                nmcli -g ipv4.gateway con show "$c" 2>/dev/null; done | grep -E '^[0-9.]+$' | head -1)
        [ -n "$g" ] && { echo "$g"; return; }
    fi
    g=$(grep -shE '^GATEWAY=' /etc/sysconfig/network-scripts/ifcfg-* /etc/sysconfig/network 2>/dev/null | head -1 | cut -d= -f2 | tr -d "\"'")
    [ -n "$g" ] && { echo "$g"; return; }
    # NetworkManager keyfile: gateway=1.2.3.4  or  address1=ip/24,gw
    g=$(grep -shE '^gateway=' /etc/NetworkManager/system-connections/* 2>/dev/null | head -1 | cut -d= -f2)
    [ -z "$g" ] && g=$(grep -shE '^address1=' /etc/NetworkManager/system-connections/* 2>/dev/null | head -1 | awk -F, '{print $2}')
    [ -n "$g" ] && { echo "$g"; return; }
    g=$(grep -shE '^Gateway=' /etc/systemd/network/*.network 2>/dev/null | head -1 | cut -d= -f2)
    [ -n "$g" ] && { echo "$g"; return; }
    ip route 2>/dev/null | awk '/^default/{print $3; exit}'
}

fix_rhel() {
    local iface gw con
    step 1 "Backing up network config"
    mkdir -p "$backup" || { die "Backup failed."; return 1; }
    [ -d /etc/sysconfig/network-scripts ] && cp -a /etc/sysconfig/network-scripts "$backup"/ 2>/dev/null
    [ -d /etc/NetworkManager/system-connections ] && cp -a /etc/NetworkManager/system-connections "$backup"/ 2>/dev/null
    ok

    step 2 "Applying on-link fix"
    gw=$(find_gw)
    iface=$(ip -o link | awk -F': ' '$2!="lo"{sub(/@.*/,"",$2); print $2; exit}')
    [ -n "$gw" ]    || { die "Gateway not found. Run: GW=x.x.x.x bash vps-netfix.sh"; return 1; }
    [ -n "$iface" ] || { die "No network interface found."; return 1; }

    if command -v nmcli >/dev/null && systemctl is-active --quiet NetworkManager; then
        con=$(nmcli -t -f NAME,DEVICE con show | awk -F: -v i="$iface" '$2==i{print $1; exit}')
        [ -z "$con" ] && con=$(nmcli -t -f NAME,TYPE con show | awk -F: '$2~/ethernet/{print $1; exit}')
        [ -n "$con" ] || { die "No NetworkManager connection found."; return 1; }
        # host route to the gateway first, then the gateway itself
        if ! nmcli -g ipv4.routes con show "$con" | grep -q "$gw/32"; then
            nmcli con mod "$con" +ipv4.routes "$gw/32" || { die "nmcli modify failed."; return 1; }
        fi
        nmcli con mod "$con" ipv4.gateway "$gw" || { die "nmcli modify failed."; return 1; }
    elif [ -d /etc/sysconfig/network-scripts ]; then
        printf '%s dev %s\ndefault via %s dev %s onlink\n' "$gw" "$iface" "$gw" "$iface" \
            > "/etc/sysconfig/network-scripts/route-$iface"
    else
        die "Found no supported network manager (NetworkManager/ifcfg)."; return 1
    fi
    ok

    step 3 "Setting default route"
    ip route replace "$gw" dev "$iface" 2>/dev/null
    ip route replace default via "$gw" dev "$iface" onlink || { die "Could not add default route."; return 1; }
    ok

    test_net /etc/resolv.conf
}

main() {
    set -u
    SECONDS=0
    trap 'spin_stop' EXIT
    trap 'spin_stop; echo; exit 130' INT TERM
    local dir="${NETPLAN_DIR:-/etc/netplan}"
    local cloud="${CLOUD_DIR:-/etc/cloud/cloud.cfg.d}"
    local backup="${BACKUP_ROOT:-/root}/netfix-backup-$(date +%Y%m%d-%H%M%S)"
    local changed=0 found=0 f out gw iface
    local ifaces="${IFACES_FILE:-/etc/network/interfaces}"

    banner
    [ "${SKIP_ROOT_CHECK:-0}" = 1 ] || [ "$(id -u)" -eq 0 ] || { die "Please run as root."; return 1; }
    local os mode="NetworkManager / ifcfg"
    os=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")
    command -v netplan >/dev/null && mode="netplan"
    command -v netplan >/dev/null || { [ -f "$ifaces" ] && mode="ifupdown"; }
    row "System" "$os"
    row "Mode"   "$mode"
    echo "$LINE"
    if ! command -v netplan >/dev/null; then
        if [ -f "$ifaces" ]; then
            fix_ifupdown "$ifaces"
        else
            fix_rhel
        fi
        return
    fi

    step 1 "Backing up network config"
    mkdir -p "$backup" && cp "$dir"/*.yaml "$backup"/ || { die "Backup failed."; return 1; }
    ok

    step 2 "Applying on-link fix"
    for f in "$dir"/*.yaml; do
        grep -Eq '^ *(- )?via:' "$f" || continue
        found=1
        grep -q 'on-link:' "$f" && continue
        sed -i -e 's/^\( *\)via:.*/&\n\1on-link: true/' \
               -e 's/^\( *\)- via:.*/&\n\1  on-link: true/' "$f"
        changed=1
    done
    [ "$found" -eq 1 ] || { die "No 'via:' line found, nothing changed."; return 1; }
    if ! out=$(netplan generate 2>&1); then
        cp "$backup"/*.yaml "$dir"/
        die "Invalid config, backup restored."
        echo "$out"
        return 1
    fi
    # Stop cloud-init from overwriting the fix on reboot
    [ -d "$cloud" ] && echo 'network: {config: disabled}' > "$cloud/99-disable-network-config.cfg"
    if [ "$changed" -eq 1 ]; then ok; else skip "ALREADY SET"; fi

    step 3 "Restarting network"
    out=$(netplan apply 2>&1) || { die "netplan apply failed."; echo "$out"; return 1; }
    sleep 3
    # netplan apply can leave the server without a default route, so add it back
    if ! ip route | grep -q '^default'; then
        gw=$(awk '/via:/{print $NF; exit}' "$dir"/*.yaml)
        iface=$(ip -4 -o addr show scope global | awk '{print $2; exit}')
        ip route replace default via "$gw" dev "$iface" onlink || { die "Could not add default route."; return 1; }
        sleep 2
    fi
    ok

    test_net "$dir"/*.yaml
}

main "$@"
