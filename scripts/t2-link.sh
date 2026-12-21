#!/usr/bin/env bash
# Keep a stable IPv6 link-local address on the T2 NCM USB interface.
# NetworkManager otherwise tries DHCP, fails, and may remove the link-local address.
#
# Usage: ./t2-link.sh <interface>
# Example: ./t2-link.sh enp4s0u1i1
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <interface>" >&2
  exit 2
fi
IFACE="$1"
CON=t2-link

if ! ip link show dev "$IFACE" >/dev/null 2>&1; then
  echo "Interface $IFACE not found. Plug the T2 in and check: ip -br link" >&2
  exit 1
fi

if ! nmcli -t -f NAME connection show | grep -qx "$CON"; then
  nmcli connection add type ethernet ifname "$IFACE" con-name "$CON" \
    ipv4.method disabled ipv6.method link-local
else
  nmcli connection modify "$CON" connection.interface-name "$IFACE"
fi

nmcli device set "$IFACE" managed yes
nmcli connection up "$CON" ifname "$IFACE"
ip -br addr show dev "$IFACE"
echo
echo "T2 SSH is on port 44; root password is the palera1n default (alpine)."
echo "Find the T2 address with: ip -6 neigh show dev $IFACE"
