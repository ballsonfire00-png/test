#!/bin/bash
# Firewall configuration module

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"

print_section "Configuring Firewall"

if systemctl is-active --quiet firewalld; then
    print_info "Configuring firewalld..."
    firewall-cmd --zone=public --add-port=8000/tcp --permanent
    firewall-cmd --zone=public --add-service=http --permanent
    firewall-cmd --zone=public --add-service=https --permanent
    firewall-cmd --zone=public --add-service=dns --permanent
    firewall-cmd --reload
    print_status "firewalld configured"
fi

if command -v ufw &> /dev/null && ufw status | grep -q "Status: active"; then
    print_info "Configuring UFW..."
    ufw allow 8000/tcp
    ufw allow 80,443/tcp
    ufw allow 53/udp
    print_status "UFW configured"
fi

if ! systemctl is-active --quiet firewalld && ! (command -v ufw &> /dev/null && ufw status | grep -q "Status: active"); then
    print_warning "No active firewall detected. Manual configuration may be needed."
fi

print_status "Firewall configuration complete"
