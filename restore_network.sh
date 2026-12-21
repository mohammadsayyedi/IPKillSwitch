#!/bin/bash
# Emergency restore: removes every IPKillSwitch firewall lock and turns Wi-Fi back on.
# Works even if the app is deleted or broken. Run:  sudo ./restore_network.sh
#   --uninstall   also remove the helper, its sudoers rule and the boot guard
set -uo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

if [[ $EUID -ne 0 ]]; then
  exec sudo "$0" "$@"
fi

HELPER=/Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper

# 1. Stop the boot guard from re-applying a persisted lock.
rm -f /var/db/ipkillswitch/persist.args

# 2. Release the lock through the helper if it is installed (restores /etc/pf.conf
#    and releases the pf enable token, so pf returns to its previous on/off state).
if [[ -x $HELPER ]]; then
  "$HELPER" unlock || echo "helper unlock failed, falling back to pfctl"
fi

# 3. Belt and braces: system ruleset back in place.
echo "Restoring macOS pf firewall to /etc/pf.conf..."
pfctl -f /etc/pf.conf 2>/dev/null || true
if [[ -s /var/db/ipkillswitch/pf.token ]]; then
  pfctl -X "$(cat /var/db/ipkillswitch/pf.token)" 2>/dev/null || true
  rm -f /var/db/ipkillswitch/pf.token
fi

# 4. Wi-Fi back on.
WIFI_DEV=$(networksetup -listallhardwareports | awk '/Wi-Fi|AirPort/{getline; print $2; exit}')
if [[ -n "${WIFI_DEV:-}" ]]; then
  echo "Turning Wi-Fi ($WIFI_DEV) ON..."
  networksetup -setairportpower "$WIFI_DEV" on
fi

# 5. Tell a running app that the lock is gone: reset its saved state to disarmed.
CONSOLE_USER=$(stat -f %Su /dev/console)
STATE="/Users/$CONSOLE_USER/Library/Application Support/IPKillSwitch/protection_state.json"
if [[ -f $STATE ]]; then
  rm -f "$STATE"
  echo "Cleared saved protection state for $CONSOLE_USER (restart the app)."
fi

if [[ "${1:-}" == "--uninstall" && -x $HELPER ]]; then
  "$HELPER" uninstall
fi

echo "Network restored!"
