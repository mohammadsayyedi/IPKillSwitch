#!/bin/bash
# Tests for Resources/ipkillswitch-pf-helper.sh that need no root:
#   * every rendered ruleset parses with `pfctl -n` (real pf grammar)
#   * rule ordering and content guarantee the no-leak properties
#   * every malformed / injected argument is rejected with exit code 2
#   * privileged verbs refuse to run without root (exit code 3)
#
# Run: bash Tests/helper_tests.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="$ROOT/Resources/ipkillswitch-pf-helper.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/ipks-helper-tests.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }

expect_exit() {
  # expect_exit <code> <description> <args...>
  local want=$1 desc=$2; shift 2
  /bin/bash "$HELPER" "$@" >"$TMP/out" 2>"$TMP/err"
  local got=$?
  if [[ $got == "$want" ]]; then ok "$desc"; else bad "$desc (exit $got, want $want: $(head -n1 "$TMP/err"))"; fi
}

render() { /bin/bash "$HELPER" render "$@" > "$TMP/rules.conf"; }

pf_parses() {
  # pfctl -n only parses; it needs no root. Its warning about flushing is expected noise.
  /sbin/pfctl -nf "$TMP/rules.conf" >"$TMP/pf.out" 2>&1
}

line_of() { grep -n -F -- "$1" "$TMP/rules.conf" | head -n1 | cut -d: -f1; }

echo "== syntax"
if /bin/bash -n "$HELPER"; then ok "bash -n (bash 3.2 compatible parse)"; else bad "bash -n"; fi
if [[ "$(/bin/bash "$HELPER" version)" == "3" ]]; then ok "version is 3"; else bad "version"; fi

echo "== rendered rulesets parse with pfctl -n"
declare -a CASES=(
  "--mode block"
  "--mode block --allow-lan"
  "--mode block --allow-lan --persist"
  "--mode vpn --tunnel utun5 --endpoint 187.15.155.152"
  "--mode vpn --tunnel utun5 --endpoint 187.15.155.152 --allow-lan"
  "--mode vpn --tunnel utun5"
  "--mode vpn --tunnel utun5 --endpoint 187.15.155.152 --allow-lan --block-ipv6"
  "--mode block --block-ipv6 --allow-lan"
  "--mode vpn --tunnel utun3 --tunnel ppp0 --endpoint 198.51.100.7 --endpoint 2a01:4f8::1"
  "--mode vpn --tunnel wg0 --endpoint 2a01:4f8:1:2::99"
)
for c in "${CASES[@]}"; do
  # shellcheck disable=SC2086
  if render $c && pf_parses; then ok "parses: $c"; else bad "parses: $c ($(grep -i -e error -e syntax "$TMP/pf.out" | head -n1))"; fi
done

echo "== block mode: nothing but link maintenance passes"
render --mode block
if [[ $(grep -c '^pass' "$TMP/rules.conf") == 6 ]] && ! grep -q 'label "ipkillswitch-lan"' "$TMP/rules.conf"; then
  ok "block without LAN only passes DHCP/DHCPv6/NDP (6 rules)"
else
  bad "block without LAN has unexpected pass rules"
fi
if grep -q '^pass.*\(tunnel\|endpoint\)' "$TMP/rules.conf"; then bad "block mode must not pass tunnel/endpoint"; else ok "block mode has no tunnel/endpoint pass"; fi

echo "== final rule drops everything (IPv4 and IPv6)"
for c in "--mode block" "--mode vpn --tunnel utun5 --endpoint 1.2.3.4 --allow-lan"; do
  # shellcheck disable=SC2086
  render $c
  last_filter=$(grep -E '^(pass|block)' "$TMP/rules.conf" | tail -n1)
  if [[ $last_filter == 'block drop quick all label "ipkillswitch"' ]]; then ok "last filter rule is block-all: $c"; else bad "last filter rule: $last_filter"; fi
  if grep -E '^pass' "$TMP/rules.conf" | grep -vq 'quick'; then bad "every pass rule must be quick"; else ok "every pass rule is quick: $c"; fi
  if grep -E '^pass' "$TMP/rules.conf" | grep -q 'from any to any'; then bad "no pass rule may be to any"; else ok "no pass rule allows 'to any': $c"; fi
done

echo "== DNS leak guard comes before LAN, after tunnel/endpoint"
render --mode vpn --tunnel utun5 --endpoint 187.15.155.152 --allow-lan
dns=$(line_of 'label "ipkillswitch-dns"')
lan=$(line_of 'label "ipkillswitch-lan"')
tun=$(line_of 'label "ipkillswitch-tunnel"')
ep=$(line_of 'label "ipkillswitch-endpoint"')
if [[ -n $dns && -n $lan && $dns -lt $lan ]]; then ok "DNS blocked before LAN pass (no DNS to the router)"; else bad "DNS/LAN order"; fi
if [[ -n $tun && $tun -lt $dns ]]; then ok "tunnel pass before DNS block (DNS inside VPN works)"; else bad "tunnel/DNS order"; fi
if [[ -n $ep && $ep -lt $dns ]]; then ok "endpoint pass before DNS block (VPN on port 53 works)"; else bad "endpoint/DNS order"; fi
anc=$(line_of 'anchor "com.ipkillswitch.locked/*"')
if [[ -n $ep && -n $anc && $ep -lt $anc ]]; then ok "VPN server pass before feature anchors (anti-tunnel ports cannot cut the VPN)"; else bad "endpoint/anchor order"; fi
if [[ -n $anc && $anc -lt $tun ]]; then ok "feature block rules apply inside the tunnel too"; else bad "anchor/tunnel order"; fi
if grep -q 'com.ipkillswitch.full' "$TMP/rules.conf"; then bad "lock must not reference full anchors (their pass rules)"; else ok "lock references only block-only anchors"; fi
if grep -q 'pass quick on utun5 all flags any keep state (if-bound)' "$TMP/rules.conf"; then ok "tunnel states are if-bound"; else bad "tunnel rule"; fi
if grep -q 'set skip on lo0' "$TMP/rules.conf"; then ok "loopback skipped"; else bad "loopback"; fi
if grep -q '^pass .*inet6 from any to { fe80::/10, fc00::/7, ff00::/8 }' "$TMP/rules.conf"; then ok "IPv6 LAN restricted to link-local/ULA/multicast"; else bad "IPv6 LAN ranges"; fi
if grep -q '100.64' "$TMP/rules.conf"; then bad "CGNAT 100.64/10 must not count as LAN"; else ok "CGNAT is not LAN"; fi

echo "== --block-ipv6 drops IPv6 before the tunnel pass"
render --mode vpn --tunnel utun5 --endpoint 187.15.155.152 --endpoint 2a01:4f8::1 --block-ipv6
b6=$(line_of 'label "ipkillswitch-ipv6"'); tun=$(line_of 'label "ipkillswitch-tunnel"'); ep6=$(line_of 'inet6 from any to { 2a01:4f8::1 }')
if [[ -n $b6 && $b6 -lt $tun && $ep6 -lt $b6 ]]; then ok "IPv6 blocked inside tunnel; IPv6 VPN server still reachable"; else bad "block-ipv6 order"; fi

echo "== VPN mode: only listed endpoints are reachable outside the tunnel"
render --mode vpn --tunnel utun5 --endpoint 187.15.155.152 --endpoint 2a01:4f8::1
if grep -q 'pass out quick inet from any to { 187.15.155.152 }' "$TMP/rules.conf" && grep -q 'pass out quick inet6 from any to { 2a01:4f8::1 }' "$TMP/rules.conf"; then
  ok "IPv4 and IPv6 endpoints in separate family rules"
else
  bad "endpoint rules"
fi

echo "== invalid arguments are rejected (exit 2)"
expect_exit 2 "no mode" render
expect_exit 2 "unknown mode" render --mode open
expect_exit 2 "block with tunnel" render --mode block --tunnel utun1
expect_exit 2 "block with endpoint" render --mode block --endpoint 1.2.3.4
expect_exit 2 "vpn without tunnel" render --mode vpn --endpoint 1.2.3.4
expect_exit 2 "missing value" render --mode vpn --endpoint
expect_exit 2 "unknown flag" render --mode block --pass-all
expect_exit 2 "tunnel not a tunnel" render --mode vpn --tunnel en0 --endpoint 1.2.3.4
expect_exit 2 "tunnel injection" render --mode vpn --tunnel 'utun1 all' --endpoint 1.2.3.4
expect_exit 2 "tunnel injection 2" render --mode vpn --tunnel 'utun1;pfctl -d' --endpoint 1.2.3.4
expect_exit 2 "endpoint injection brace" render --mode vpn --tunnel utun1 --endpoint '1.2.3.4 } pass quick all {'
expect_exit 2 "endpoint injection cmd" render --mode vpn --tunnel utun1 --endpoint '$(reboot)'
expect_exit 2 "endpoint any" render --mode vpn --tunnel utun1 --endpoint any
expect_exit 2 "endpoint CIDR" render --mode vpn --tunnel utun1 --endpoint 0.0.0.0/0
expect_exit 2 "endpoint 0.0.0.0" render --mode vpn --tunnel utun1 --endpoint 0.0.0.0
expect_exit 2 "endpoint ::" render --mode vpn --tunnel utun1 --endpoint ::
expect_exit 2 "endpoint octal" render --mode vpn --tunnel utun1 --endpoint 010.1.1.1
expect_exit 2 "endpoint 256" render --mode vpn --tunnel utun1 --endpoint 256.1.1.1
expect_exit 2 "endpoint bad v6" render --mode vpn --tunnel utun1 --endpoint 2a01:::1
expect_exit 2 "endpoint double ::" render --mode vpn --tunnel utun1 --endpoint 2a01::1::2
expect_exit 2 "endpoint hostname" render --mode vpn --tunnel utun1 --endpoint vpn.example.com
many=()
for i in $(seq 1 33); do many+=(--endpoint "198.51.100.$i"); done
expect_exit 2 "too many endpoints" render --mode vpn --tunnel utun1 "${many[@]}"
expect_exit 2 "unknown verb" frobnicate

echo "== feature anchors: only table/block/pass, nothing that redirects or reads files"
anchor_ok() { printf '%b' "$2" | /bin/bash "$HELPER" anchor-validate >"$TMP/out" 2>"$TMP/err" && ok "$1" || bad "$1 ($(head -n1 "$TMP/err"))"; }
anchor_bad() { printf '%b' "$2" | /bin/bash "$HELPER" anchor-validate >"$TMP/out" 2>"$TMP/err"; local c=$?; [[ $c == 2 || $c == 1 ]] && ok "$1" || bad "$1 (accepted)"; }
anchor_ok "service blocker rules accepted" 'table <ipks_service_blocked> persist { 1.2.3.0/24 }\nblock drop out quick to <ipks_service_blocked>\nblock drop in quick from <ipks_service_blocked>\n'
anchor_ok "strict guard pass rules accepted (full anchor only)" 'block drop out all\npass out quick proto udp from any port 68 to any port 67\npass out quick on utun5 all\npass out quick to 9.9.9.9\n'
if ! grep -q '^pass' "$TMP/out"; then ok "block-only copy drops every pass rule"; else bad "block-only copy kept a pass rule"; fi
anchor_bad "rdr rejected" 'rdr pass on en0 proto tcp to any port 80 -> 10.0.0.1\n'
anchor_bad "nat rejected" 'nat on en0 from any to any -> (en0)\n'
anchor_bad "route-to rejected" 'pass out quick route-to (en0 192.168.1.1) all\n'
anchor_bad "nested anchor rejected" 'anchor "evil"\n'
anchor_bad "load anchor rejected" 'load anchor "x" from "/etc/pf.anchors/com.apple"\n'
anchor_bad "table from file rejected" 'table <ipks_x> persist file "/etc/master.passwd"\n'
anchor_bad "foreign table name rejected" 'table <evil> persist { 1.2.3.4 }\n'
anchor_bad "set option rejected" 'set skip on en0\n'
anchor_bad "invalid pf syntax rejected" 'block drop out quick to 999.1.1.1\n'

echo "== /etc/hosts: only sinkhole entries inside the marker block"
printf '127.0.0.1 localhost\n255.255.255.255 broadcasthost\n::1 localhost\n\n# >>> IPKillSwitch Service Blocker START >>>\n0.0.0.0 old.example\n# <<< IPKillSwitch Service Blocker END <<<\n' > "$TMP/hosts"
printf 'Example.COM\nchatgpt.com\nexample.com\n' | IPKS_HOSTS_FILE_FOR_TESTS="$TMP/hosts" /bin/bash "$HELPER" hosts-render > "$TMP/hosts.out"
if [[ "$(head -n 3 "$TMP/hosts.out")" == "$(head -n 3 "$TMP/hosts")" ]]; then ok "lines outside the block are kept"; else bad "outside lines changed"; fi
if ! grep -q old.example "$TMP/hosts.out"; then ok "old managed block replaced"; else bad "old block kept"; fi
if [[ $(grep -c '^0\.0\.0\.0 example\.com$' "$TMP/hosts.out") == 1 ]] && grep -q '^:: chatgpt\.com$' "$TMP/hosts.out"; then ok "domains lowercased, deduplicated, sinkholed v4+v6"; else bad "sinkhole entries"; fi
if grep -vE '^(#|$|0\.0\.0\.0 |:: |127\.0\.0\.1 |255\.255\.255\.255 |::1 )' "$TMP/hosts.out" | grep -q .; then bad "unexpected hosts line"; else ok "no non-sinkhole mapping can be added"; fi
printf '' | IPKS_HOSTS_FILE_FOR_TESTS="$TMP/hosts" /bin/bash "$HELPER" hosts-render > "$TMP/hosts.empty"
if ! grep -q 'IPKillSwitch Service Blocker' "$TMP/hosts.empty"; then ok "empty list removes the block"; else bad "empty list kept block"; fi
for d in '1.2.3.4 bank.com' 'bank.com evil' '-bad.com' 'localhost' 'a..b.com' 'x.com;reboot' '$(id).com'; do
  printf '%s\n' "$d" | IPKS_HOSTS_FILE_FOR_TESTS="$TMP/hosts" /bin/bash "$HELPER" hosts-render >/dev/null 2>&1
  [[ $? == 2 ]] && ok "domain rejected: $d" || bad "domain accepted: $d"
done

echo "== privileged verbs need root (exit 3)"
if [[ $EUID -ne 0 ]]; then
  expect_exit 3 "lock as user" lock --mode block
  expect_exit 3 "unlock as user" unlock
  expect_exit 3 "status as user" status
  expect_exit 3 "install as user" install nobody
  expect_exit 3 "boot as user" boot
  expect_exit 3 "anchor-set as user" anchor-set blocker
  expect_exit 3 "hosts-set as user" hosts-set
  expect_exit 3 "flush-dns as user" flush-dns
else
  echo "  (skipped: running as root)"
fi

echo
echo "helper tests: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
