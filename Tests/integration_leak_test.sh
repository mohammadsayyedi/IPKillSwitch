#!/bin/bash
# Real-network leak test for the pf helper. Needs root because it loads pf rules.
# It always unlocks on exit (even on Ctrl-C). Expect ~1 minute without internet.
#
#   sudo bash Tests/integration_leak_test.sh
#
# Connect your VPN first to also run the VPN Lock section.
set -uo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 3; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="$ROOT/Resources/ipkillswitch-pf-helper.sh"
H() { /bin/bash "$HELPER" "$@"; }

pass=0; fail=0; skipped=0
ok()   { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
skip() { skipped=$((skipped + 1)); printf '  skip %s\n' "$1"; }

cleanup() {
  H anchor-clear blocker >/dev/null 2>&1 || true
  H unlock >/dev/null 2>&1 || pfctl -f /etc/pf.conf >/dev/null 2>&1
}
trap cleanup EXIT INT TERM

reach4() { curl -4 -s -m 5 -o /dev/null "$@" https://api4.ipify.org; }
reach6() { curl -6 -s -m 5 -o /dev/null "$@" https://api6.ipify.org; }
dns_to() { dig +time=2 +tries=1 +short "@$1" example.com A >/dev/null 2>&1 && [[ -n $(dig +time=2 +tries=1 +short "@$1" example.com A 2>/dev/null) ]]; }

# Physical uplink = the default route that is not a tunnel.
PHYS=$(netstat -rn -f inet | awk '$1=="default" && $4 !~ /^(utun|ipsec|ppp|tun|tap|wg)/ {print $4; exit}')
SVC=$(scutil <<< "show State:/Network/Global/IPv4" | awk '/PrimaryService/{print $3}')
TUNNEL=$(route -n get -inet 1.1.1.1 2>/dev/null | awk '/interface:/{print $2}')
SERVER=$(scutil <<< "show State:/Network/Service/$SVC/IPv4" | awk '/ServerAddress/{print $3}')
# Physical router (the global router is the tunnel's when a VPN is up).
PHYS_ROUTER=$(netstat -rn -f inet | awk -v i="$PHYS" '$1=="default" && $4==i {print $2; exit}')
PF_BEFORE=$(pfctl -s info 2>/dev/null | awk '/^Status:/{print $2}')

echo "physical=$PHYS router=$PHYS_ROUTER egress=$TUNNEL vpn_server=${SERVER:-none} pf_before=$PF_BEFORE"

echo "== baseline (no lock)"
if reach4; then ok "IPv4 internet reachable before lock"; else bad "no IPv4 internet before the test; aborting"; exit 1; fi
HAVE_V6=0; reach6 && HAVE_V6=1

echo "== block mode, LAN not allowed"
H lock --mode block >/dev/null || bad "lock block"
if reach4; then bad "IPv4 leaked in block mode"; else ok "IPv4 blocked"; fi
if [[ $HAVE_V6 == 1 ]]; then if reach6; then bad "IPv6 leaked in block mode"; else ok "IPv6 blocked"; fi; else skip "no IPv6 on this network"; fi
if dns_to 1.1.1.1; then bad "DNS to 1.1.1.1 leaked"; else ok "public DNS blocked"; fi
[[ $(H status | awk -F= '/^active=/{print $2}') == 1 ]] && ok "status reports active" || bad "status not active"

echo "== block mode, LAN allowed"
H lock --mode block --allow-lan >/dev/null || bad "lock block --allow-lan"
if [[ -n $PHYS_ROUTER ]]; then
  if ping -c 1 -t 2 "$PHYS_ROUTER" >/dev/null 2>&1; then ok "LAN router reachable"; else skip "router does not answer ping"; fi
  if dns_to "$PHYS_ROUTER"; then bad "DNS to LAN router leaked"; else ok "DNS to LAN router blocked (no DNS leak)"; fi
else
  skip "no physical router found"
fi
if reach4; then bad "IPv4 internet leaked with LAN allowed"; else ok "IPv4 internet still blocked"; fi

echo "== already-open connections are cut when the lock engages"
H unlock >/dev/null
OUT=$(mktemp)
curl -4 -s --limit-rate 100k -m 8 -o /dev/null -w '%{size_download}' "https://speed.cloudflare.com/__down?bytes=20000000" > "$OUT" &
CURL=$!
sleep 2
H lock --mode block >/dev/null
wait $CURL
BYTES=$(cat "$OUT"); rm -f "$OUT"
# Unblocked it would reach ~800 kB in 8 s; cut after 2 s it stays near 200 kB.
if [[ ${BYTES%.*} -lt 450000 ]]; then ok "open download stopped at ${BYTES} bytes (states flushed)"; else bad "open download continued: ${BYTES} bytes"; fi

echo "== tamper detection"
pfctl -f /etc/pf.conf >/dev/null 2>&1
[[ $(H status | awk -F= '/^active=/{print $2}') == 0 ]] && ok "external rule reload is visible as active=0" || bad "tamper not visible"

echo "== VPN Lock"
if [[ $TUNNEL =~ ^(utun|ipsec|ppp|tun|tap|wg)[0-9]+$ && -n $SERVER ]]; then
  H lock --mode vpn --allow-lan --tunnel "$TUNNEL" --endpoint "$SERVER" >/dev/null || bad "lock vpn"
  sleep 3   # let the VPN client recover its flow after the state flush
  if reach4; then ok "internet works through the tunnel"; else bad "tunnel traffic blocked"; fi
  if reach4 --interface "$PHYS"; then bad "bypass via $PHYS leaked"; else ok "direct traffic via $PHYS blocked"; fi
  if [[ $HAVE_V6 == 1 ]]; then
    if reach6 --interface "$PHYS"; then bad "IPv6 via $PHYS leaked"; else ok "IPv6 via $PHYS blocked"; fi
  fi
  if [[ -n $PHYS_ROUTER ]]; then
    if dns_to "$PHYS_ROUTER"; then bad "DNS to router leaked under VPN Lock"; else ok "DNS to router blocked under VPN Lock"; fi
  fi
else
  skip "no VPN connected (egress=$TUNNEL, server=${SERVER:-none})"
fi

echo "== feature anchors are really evaluated (3.4.3 loaded them but never referenced them)"
H unlock >/dev/null
printf 'table <ipks_service_blocked> persist { 1.1.1.1 }\nblock drop out quick to <ipks_service_blocked>\n' | H anchor-set blocker >/dev/null || bad "anchor-set"
if curl -4 -s -m 5 -o /dev/null https://1.1.1.1; then bad "blocked address still reachable"; else ok "service blocker anchor blocks 1.1.1.1"; fi
if reach4; then ok "other traffic unaffected"; else bad "anchor blocked everything"; fi
H lock --mode block --allow-lan >/dev/null
H unlock >/dev/null
if curl -4 -s -m 5 -o /dev/null https://1.1.1.1; then bad "anchor lost after lock/unlock"; else ok "anchor survives lock/unlock"; fi
H anchor-clear blocker >/dev/null
if curl -4 -s -m 5 -o /dev/null https://1.1.1.1; then ok "anchor-clear unblocks"; else bad "still blocked after anchor-clear"; fi

echo "== unlock restores the previous pf state"
H unlock >/dev/null || bad "unlock"
PF_AFTER=$(pfctl -s info 2>/dev/null | awk '/^Status:/{print $2}')
[[ $PF_AFTER == "$PF_BEFORE" ]] && ok "pf is $PF_AFTER again" || bad "pf was $PF_BEFORE, now $PF_AFTER"
if reach4; then ok "internet back after unlock"; else bad "internet not back after unlock"; fi

echo
echo "integration: $pass passed, $fail failed, $skipped skipped"
[[ $fail -eq 0 ]]
