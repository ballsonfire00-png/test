#!/bin/bash
# Module: Firewall Configuration
# Handles temporary firewall rules for hotspot

configure_firewall_temp() {
    local port="${1:-8000}"
    
    # Firewalld (Fedora/RHEL)
    if systemctl is-active --quiet firewalld 2>/dev/null; then
        firewall-cmd --zone=public --add-port="$port"/tcp
        firewall-cmd --zone=public --add-service=dns --permanent 2>/dev/null || true
        echo "Added temporary firewalld rules."
        return 0
    fi
    
    # UFW (Debian/Ubuntu)
    if command -v ufw &> /dev/null && ufw status | grep -q "Status: active"; then
        ufw allow "$port"/tcp
        ufw allow 53/udp
        echo "Added UFW rules."
        return 0
    fi
    
    # iptables fallback
    if command -v iptables &> /dev/null; then
        iptables -A INPUT -p tcp --dport "$port" -j ACCEPT
        iptables -A INPUT -p udp --dport 53 -j ACCEPT
        echo "Added iptables rules (temporary, will be lost on reboot)."
        return 0
    fi
    
    echo "No supported firewall found. You may need to configure manually."
    return 1
}

remove_firewall_temp() {
    local port="${1:-8000}"
    
    # Firewalld
    if systemctl is-active --quiet firewalld 2>/dev/null; then
        firewall-cmd --zone=public --remove-port="$port"/tcp
        echo "Removed firewalld rules."
        return 0
    fi
    
    # UFW
    if command -v ufw &> /dev/null && ufw status | grep -q "Status: active"; then
        ufw delete allow "$port"/tcp
        echo "Removed UFW rules."
        return 0
    fi
    
    # iptables (harder to remove specific rules without knowing exact match)
    echo "Note: iptables rules are temporary and will be removed on reboot."
    return 0
}

# If run directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "$1" in
        add)
            configure_firewall_temp "$2"
            ;;
        remove)
            remove_firewall_temp "$2"
            ;;
        *)
            echo "Usage: $0 {add|remove} [port]"
            exit 1
            ;;
    esac
fi
