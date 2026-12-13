#!/usr/bin/env bash
# vps-netfix.sh - add "on-link: true" to netplan routes whose gateway is outside the subnet.
# Target: Ubuntu with netplan. Run as root.
#
# Run on the broken VPS from the VNC console (one line):
# ip r add default via $(grep -ohP 'via: \K.*' /etc/netplan/*) dev eth0 onlink;curl -sL https://github.com/tanim1823/elevohost-tools/raw/main/vps-netfix.sh|bash
#
# The first part brings the network up so the script can be downloaded.
# The gateway is read from the netplan config automatically.
# After "OK: network is working", reboot and check with: ip route

main() {
    set -u
    local dir="${NETPLAN_DIR:-/etc/netplan}"
    local cloud="${CLOUD_DIR:-/etc/cloud/cloud.cfg.d}"
    local backup="${BACKUP_ROOT:-/root}/netplan-backup-$(date +%Y%m%d-%H%M%S)"
    local changed=0 found=0 f

    [ "${SKIP_ROOT_CHECK:-0}" = 1 ] || [ "$(id -u)" -eq 0 ] || { echo "ERROR: run as root"; return 1; }
    command -v netplan >/dev/null || { echo "ERROR: netplan not found (Ubuntu only)"; return 1; }

    mkdir -p "$backup" && cp "$dir"/*.yaml "$backup"/ || { echo "ERROR: backup failed"; return 1; }
    echo "Backup: $backup"

    for f in "$dir"/*.yaml; do
        grep -Eq '^ *(- )?via:' "$f" || continue
        found=1
        grep -q 'on-link:' "$f" && continue
        sed -i -e 's/^\( *\)via:.*/&\n\1on-link: true/' \
               -e 's/^\( *\)- via:.*/&\n\1  on-link: true/' "$f"
        changed=1
        echo "Updated: $f"
    done

    [ "$found" -eq 1 ] || { echo "ERROR: no 'via:' line found, nothing changed"; return 1; }

    if ! netplan generate; then
        cp "$backup"/*.yaml "$dir"/
        echo "ERROR: invalid config, backup restored"
        return 1
    fi

    # Stop cloud-init from overwriting the fix on reboot
    [ -d "$cloud" ] && echo 'network: {config: disabled}' > "$cloud/99-disable-network-config.cfg"

    [ "$changed" -eq 1 ] || echo "on-link already present"
    netplan apply
    sleep 3

    # netplan apply can leave the server without a default route, so add it back
    if ! ip route | grep -q '^default'; then
        local gw iface
        gw=$(awk '/via:/{print $NF; exit}' "$dir"/*.yaml)
        iface=$(ip -4 -o addr show scope global | awk '{print $2; exit}')
        ip route replace default via "$gw" dev "$iface" onlink && echo "Default route restored via $gw ($iface)"
        sleep 2
    fi

    if ping -c 3 -W 2 8.8.8.8; then
        echo "OK: network is working"
    else
        echo "FAILED: send a screenshot of the output below"
        ip -4 -br a
        ip route
        cat "$dir"/*.yaml
        return 1
    fi
}

main "$@"
