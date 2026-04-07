#!/bin/bash
# Nodogsplash captive portal setup module

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

print_section "Configuring Captive Portal (Nodogsplash)"

# Backup existing config
if [ -f /etc/nodogsplash/nodogsplash.conf ]; then
    cp /etc/nodogsplash/nodogsplash.conf /etc/nodogsplash/nodogsplash.conf.bak
    print_info "Backed up existing nodogsplash configuration"
fi

# Create configuration
cat > /etc/nodogsplash/nodogsplash.conf << EOF
GatewayInterface $CONFIG_WIFI_INTERFACE
GatewayAddress $CONFIG_GATEWAY_IP
MaxClients 250
ClientIdleTimeout 120
AuthIdleTimeout 480
RedirectURL http://$CONFIG_GATEWAY_IP:8000/

FirewallRuleSet authenticated-users {
    FirewallRule allow tcp port 80
    FirewallRule allow tcp port 443
    FirewallRule allow tcp port 8000
    FirewallRule allow udp port 53
    FirewallRule allow udp port 67
}

FirewallRuleSet preauthenticated-users {
    FirewallRule allow tcp port 8000
    FirewallRule allow udp port 53
    FirewallRule allow tcp port 80
    FirewallRule allow tcp port 443
}

EmptyRuleSetPolicy passthrough
TrustedMACList /etc/nodogsplash/trusted_mac.lst
ClientForceTimeout 360
DebugLevel 2
EOF

# Create trusted MAC list
touch /etc/nodogsplash/trusted_mac.lst

# Enable and start service
systemctl enable nodogsplash
systemctl restart nodogsplash

print_status "Nodogsplash configured and running"
