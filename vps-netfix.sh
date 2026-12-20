#!/usr/bin/env bash
# =====================================================================
#  ElevoHost - VPS Network Fix          https://elevohost.com
#  Adds an on-link default route (netplan or ifupdown) and restores it.
#  Target: Ubuntu / Debian (netplan, ifupdown) and AlmaLinux / Rocky / CentOS
#  (NetworkManager, ifcfg). Run as root.
#
#  Run on the broken VPS from the VNC console (one line):

#   ip r a 0/0 via $(grep -shoP '(via:|way|Y=)\W*\K[\d.]+' /etc/{net*,sys*/n*}/*|head -1) dev eth0 onlink;curl -L tinyurl.com/uzwan5nf|bash 



#  After "NETWORK IS ONLINE", reboot and check with: ip route
# =====================================================================

# Plain ASCII and basic ANSI colors, so it renders on the VNC console
R=$'\e[1;31m' G=$'\e[1;32m' Y=$'\e[1;33m' C=$'\e[1;36m' W=$'\e[1;37m' N=$'\e[0m'
B=$'\e[1;34m' M=$'\e[1;35m' K=$'\e[1;30m'
BG_G=$'\e[1;30;42m' BG_R=$'\e[1;37;41m' BG_Y=$'\e[1;30;43m'
LINE="  ${K}------------------------------------------------------------${N}"

banner() {
    local i=0 line
    local cols=("$C" "$C" "$B" "$B" "$M")
    printf '\e[2J\e[H\n'
    while IFS= read -r line; do
        printf '%s%s%s\n' "${cols[i++]}" "$line" "$N"
    done <<'ART'
   _____ _                 _   _           _   
  | ____| | _____   _____ | | | | ___  ___| |_ 
  |  _| | |/ _ \ \ / / _ \| |_| |/ _ \/ __| __|
  | |___| |  __/\ V / (_) |  _  | (_) \__ \ |_ 
  |_____|_|\___| \_/ \___/|_| |_|\___/|___/\__|
ART
    printf '  %s>> VPS Network Fix%s                            %selevohost.com%s\n' "$W" "$N" "$C" "$N"
    echo "$LINE"
}
badge() { printf '%s %-6s%s' "$1" "$2" "$N"; }
step()  {
    local pad=$((46 - ${#2}))
    [ "$pad" -lt 2 ] && pad=2
    printf '  %s[%s/4]%s %s %s%s%s ' "$C" "$1" "$N" "$2" "$K" "$(printf '%*s' "$pad" '' | tr ' ' '.')" "$N"
}
ok()    { badge "$BG_G" "${1:-OK}"; echo; }
skip()  { badge "$BG_Y" "SKIP"; printf ' %s%s%s\n' "$Y" "$1" "$N"; }
die()   { badge "$BG_R" "FAIL"; printf '\n\n  %s!! %s%s\n' "$R" "$1" "$N"; }
row()   { printf '   %s%-11s%s: %s%s%s\n' "$C" "$1" "$N" "$W" "$2" "$N"; }
bar()   { printf '  %s%-60s%s\n' "$1" "$2" "$N"; }

test_net() {
    local out gw addr ms
    step 4 "Testing internet connection"
    if ! out=$(ping -c 3 -W 2 8.8.8.8 2>&1); then
        die "Network is still down. Send a screenshot of this screen."
        bar "$BG_R" "   NETWORK IS STILL DOWN"
        ip -4 -br a
        ip route
        cat "$@"
        return 1
    fi
    ok

    gw=$(ip route | awk '/^default/{print $3; exit}')
    addr=$(ip -4 -o addr show scope global | awk '{print $4; exit}')
    ms=$(echo "$out" | awk -F/ '/^(rtt|round-trip)/{print $5}')
    echo "$LINE"
    bar "$BG_G" "   NETWORK IS ONLINE  -  you can connect with SSH now"
    echo "$LINE"
    row "Hostname"   "$(hostname)"
    row "IP Address" "${addr:-unknown}"
    row "Gateway"    "${gw:-unknown}"
    row "Ping"       "${ms:-?} ms"
    row "Backup"     "$backup"
    echo "$LINE"
    printf '   %sNext:%s reboot, then check with: %sip route%s\n\n' "$Y" "$N" "$W" "$N"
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
