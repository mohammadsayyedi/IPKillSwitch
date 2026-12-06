#!/bin/bash
set -euo pipefail

echo "Restoring macOS pf firewall to default /etc/pf.conf..."
sudo /sbin/pfctl -f /etc/pf.conf

WIFI_DEV=$(networksetup -listallhardwareports | awk '/Wi-Fi|AirPort/{getline; print $2; exit}')
if [ -n "${WIFI_DEV:-}" ]; then
  echo "Turning Wi-Fi ($WIFI_DEV) ON..."
  networksetup -setairportpower "$WIFI_DEV" on
fi

echo "Network restored!"
