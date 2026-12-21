#!/bin/bash
# =============================================================================
# IPKillSwitch privileged helper
#
# The only code in IPKillSwitch that runs as root without a password prompt.
# The app calls it via
#   sudo -n /Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper <verb> ...
# and the sudoers rule installed by `install` allows exactly this file.
#
# Design rules (see docs/TECHNICAL.md):
#   * Every argument is validated against a strict whitelist (interface names,
#     IP literals, domain names, fixed flags). The caller can never inject pf
#     syntax or shell code.
#   * Rulesets are rendered here, written to a root-owned directory, checked
#     with `pfctl -n` and only then loaded. Nothing is read from a
#     user-writable path: feature rules and domains arrive on stdin.
#   * Fail closed: every kill-switch rule is `quick`, the ruleset ends in
#     `block drop quick all`, DNS outside the tunnel is always dropped and IPv6
#     is filtered too. After loading, existing pf states are flushed so open
#     connections cannot keep flowing past the new rules.
#   * pf is enabled with a reference token (`pfctl -E`) and released with
#     `pfctl -X`, so the pf enabled/disabled state from before is restored.
#   * Feature anchors (service blocker, threat blocklist) may only contain
#     `table`, `block` and `pass` rules. While no lock is active the main
#     ruleset is /etc/pf.conf plus a reference to them (without one pf never
#     evaluates an anchor). Under a lock only their `block` rules are loaded,
#     so no feature rule can open a path around the kill switch.
#   * /etc/hosts only ever receives sinkhole entries (0.0.0.0 / ::) for
#     validated domain names, inside the app's marker block.
#
# Must stay compatible with /bin/bash 3.2 (macOS): no associative arrays,
# no mapfile, and every empty-array expansion guarded for `set -u`.
# =============================================================================
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

readonly HELPER_VERSION="3"
readonly INSTALL_PATH="/Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper"
readonly STATE_DIR="/var/db/ipkillswitch"
readonly RULES_FILE="/var/db/ipkillswitch/active.pf.conf"
readonly TOKEN_FILE="/var/db/ipkillswitch/pf.token"
readonly PERSIST_FILE="/var/db/ipkillswitch/persist.args"
readonly ANCHOR_DIR="/var/db/ipkillswitch/anchors"
readonly SUDOERS_FILE="/etc/sudoers.d/ipkillswitch"
readonly DAEMON_LABEL="com.ipkillswitch.bootguard"
readonly DAEMON_PLIST="/Library/LaunchDaemons/com.ipkillswitch.bootguard.plist"
readonly RULE_LABEL="ipkillswitch"
readonly FULL_ANCHOR="com.ipkillswitch.full"
readonly LOCKED_ANCHOR="com.ipkillswitch.locked"
readonly ANCHOR_NAMES="blocker threats"
readonly MAX_ANCHOR_BYTES=1048576
readonly MAX_ENDPOINTS=32
readonly MAX_TUNNELS=8
readonly HOSTS_FILE="${IPKS_HOSTS_FILE_FOR_TESTS:-/etc/hosts}"
readonly HOSTS_START="# >>> IPKillSwitch Service Blocker START >>>"
readonly HOSTS_END="# <<< IPKillSwitch Service Blocker END <<<"
readonly MAX_DOMAINS=20000

# Exit codes: 1 = runtime failure, 2 = invalid arguments, 3 = not root
fail() { echo "error: $1" >&2; exit "${2:-1}"; }
require_root() { [[ $EUID -eq 0 ]] || fail "must run as root" 3; }

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
readonly OCTET='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
readonly IPV4_RE="^${OCTET}\.${OCTET}\.${OCTET}\.${OCTET}$"
readonly IPV6_RE='^[0-9A-Fa-f:]{2,39}$'
readonly TUNNEL_RE='^(utun|ipsec|ppp|tun|tap|wg)[0-9]{1,3}$'
readonly USER_RE='^[A-Za-z0-9._][A-Za-z0-9._-]{0,63}$'
readonly LABEL_RE='[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?'
readonly DOMAIN_RE="^${LABEL_RE}(\\.${LABEL_RE})+$"

is_ipv4() { [[ $1 =~ $IPV4_RE ]] && [[ $1 != "0.0.0.0" ]]; }
is_ipv6() {
  [[ $1 =~ $IPV6_RE ]] || return 1
  [[ $1 == *:* ]] || return 1
  [[ $1 != "::" ]] || return 1
  # at most one "::" and no ":::"
  [[ $1 != *:::* ]] || return 1
  local rest=${1#*::}
  [[ $rest != *::* ]] || return 1
}

MODE=""
ALLOW_LAN=0
BLOCK_IPV6=0
PERSIST=0
TUNNELS=()
ENDPOINTS4=()
ENDPOINTS6=()
ALL_ARGS=()

parse_lock_args() {
  ALL_ARGS=("$@")
  while (($# > 0)); do
    case $1 in
      --mode)
        (($# >= 2)) || fail "missing value for --mode" 2
        MODE=$2; shift 2 ;;
      --allow-lan) ALLOW_LAN=1; shift ;;
      --block-ipv6) BLOCK_IPV6=1; shift ;;
      --persist) PERSIST=1; shift ;;
      --tunnel)
        (($# >= 2)) || fail "missing value for --tunnel" 2
        [[ $2 =~ $TUNNEL_RE ]] || fail "invalid tunnel interface: $2" 2
        TUNNELS+=("$2"); shift 2 ;;
      --endpoint)
        (($# >= 2)) || fail "missing value for --endpoint" 2
        if is_ipv4 "$2"; then ENDPOINTS4+=("$2")
        elif is_ipv6 "$2"; then ENDPOINTS6+=("$2")
        else fail "invalid endpoint address: $2" 2
        fi
        shift 2 ;;
      *) fail "unknown argument: $1" 2 ;;
    esac
  done

  local n_tunnels=${#TUNNELS[@]}
  local n_endpoints=$(( ${#ENDPOINTS4[@]} + ${#ENDPOINTS6[@]} ))
  case $MODE in
    block)
      ((n_tunnels == 0 && n_endpoints == 0)) || fail "block mode takes no --tunnel/--endpoint" 2 ;;
    vpn)
      ((n_tunnels >= 1)) || fail "vpn mode needs at least one --tunnel" 2 ;;
    *) fail "--mode must be 'block' or 'vpn'" 2 ;;
  esac
  ((n_tunnels <= MAX_TUNNELS)) || fail "too many tunnels" 2
  ((n_endpoints <= MAX_ENDPOINTS)) || fail "too many endpoints" 2
}

join_list() {
  # join_list a b c -> "a, b, c"
  local out="" item
  for item in "$@"; do
    if [[ -z $out ]]; then out=$item; else out="$out, $item"; fi
  done
  printf '%s' "$out"
}

# ---------------------------------------------------------------------------
# Rulesets
# ---------------------------------------------------------------------------
render_rules() {
  local lan4="{ 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255/32 }"
  local lan6="{ fe80::/10, fc00::/7, ff00::/8 }"
  local t

  cat <<EOF
# Generated by IPKillSwitch pf helper v$HELPER_VERSION. Do not edit.
# mode=$MODE allow_lan=$ALLOW_LAN block_ipv6=$BLOCK_IPV6
set skip on lo0
set block-policy drop
scrub-anchor "com.apple/*"
nat-anchor "com.apple/*"
rdr-anchor "com.apple/*"
dummynet-anchor "com.apple/*"
EOF

  if [[ $MODE == vpn ]]; then
    echo "# 1. Outside the tunnel only the VPN server itself is reachable. This comes"
    echo "#    before the feature anchors so their port blocks cannot cut the VPN."
    if ((${#ENDPOINTS4[@]} > 0)); then
      echo "pass out quick inet from any to { $(join_list "${ENDPOINTS4[@]}") } flags any keep state label \"$RULE_LABEL-endpoint\""
      echo "pass in quick inet from { $(join_list "${ENDPOINTS4[@]}") } to any flags any keep state label \"$RULE_LABEL-endpoint\""
    fi
    if ((${#ENDPOINTS6[@]} > 0)); then
      echo "pass out quick inet6 from any to { $(join_list "${ENDPOINTS6[@]}") } flags any keep state label \"$RULE_LABEL-endpoint\""
      echo "pass in quick inet6 from { $(join_list "${ENDPOINTS6[@]}") } to any flags any keep state label \"$RULE_LABEL-endpoint\""
    fi
  fi

  echo "# 2. Feature anchors (service blocker, threat blocklist): block rules only."
  echo "anchor \"$LOCKED_ANCHOR/*\""

  if ((BLOCK_IPV6 == 1)); then
    echo "# IPv6 blocked everywhere, inside the tunnel too (setting \"Block IPv6\")."
    echo "block drop quick inet6 all label \"$RULE_LABEL-ipv6\""
  fi

  if [[ $MODE == vpn ]]; then
    echo "# 3. Everything inside the VPN tunnel is allowed."
    for t in ${TUNNELS[@]+"${TUNNELS[@]}"}; do
      echo "pass quick on $t all flags any keep state (if-bound) label \"$RULE_LABEL-tunnel\""
    done
  fi

  cat <<EOF
# 4. DNS leak guard: no DNS / DNS-over-TLS outside the tunnel, not even to the LAN router.
block drop out quick proto { tcp, udp } from any to any port { 53, 853 } label "$RULE_LABEL-dns"
# 5. Link maintenance: DHCP, DHCPv6 and IPv6 neighbour discovery never leave the link.
pass out quick inet proto udp from any port 68 to any port 67 keep state
pass in quick inet proto udp from any port 67 to any port 68 keep state
pass out quick inet6 proto udp from any port 546 to any port 547 keep state
pass in quick inet6 proto udp from any port 547 to any port 546 keep state
pass out quick inet6 proto icmp6 from any to { fe80::/10, ff02::/16 } keep state
pass in quick inet6 proto icmp6 from fe80::/10 to any keep state
EOF

  if ((ALLOW_LAN == 1)); then
    cat <<EOF
# 6. Local network (private, link-local and multicast ranges only; not CGNAT).
pass out quick inet from any to $lan4 flags any keep state label "$RULE_LABEL-lan"
pass in quick inet from $lan4 to any flags any keep state label "$RULE_LABEL-lan"
pass out quick inet6 from any to $lan6 flags any keep state label "$RULE_LABEL-lan"
pass in quick inet6 from $lan6 to any flags any keep state label "$RULE_LABEL-lan"
EOF
  fi

  cat <<EOF
# 7. Everything else, IPv4 and IPv6, is dropped.
block drop quick all label "$RULE_LABEL"
anchor "com.apple/*"
load anchor "com.apple" from "/etc/pf.anchors/com.apple"
EOF
}

# Main ruleset while no lock is active but feature anchors are in use:
# the system ruleset, unchanged, plus a reference to the anchors.
render_base_rules() {
  echo "# Generated by IPKillSwitch pf helper v$HELPER_VERSION. Do not edit."
  echo "# mode=base"
  cat /etc/pf.conf
  echo ""
  echo "anchor \"$FULL_ANCHOR/*\""
}

# ---------------------------------------------------------------------------
# pf operations
# ---------------------------------------------------------------------------
pf_enabled() { pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; }
lock_active() { pf_enabled && pfctl -s rules 2>/dev/null | grep -q "label \"$RULE_LABEL\""; }

ensure_state_dir() {
  mkdir -p "$STATE_DIR" "$ANCHOR_DIR"
  chown root:wheel "$STATE_DIR" "$ANCHOR_DIR"
  chmod 700 "$STATE_DIR" "$ANCHOR_DIR"
}

acquire_token() {
  # Take a fresh reference first, then release the old one, so pf is never
  # disabled in between. Tokens do not survive a reboot.
  local out new old=""
  out=$(pfctl -E 2>&1) || fail "pfctl -E failed: $out"
  new=$(printf '%s\n' "$out" | sed -n 's/^Token : \([0-9][0-9]*\).*/\1/p' | head -n 1)
  [[ -n $new ]] || fail "could not read pf token"
  [[ -s $TOKEN_FILE ]] && old=$(cat "$TOKEN_FILE")
  printf '%s\n' "$new" > "$TOKEN_FILE.tmp" && mv -f "$TOKEN_FILE.tmp" "$TOKEN_FILE"
  if [[ -n $old && $old != "$new" && $old =~ ^[0-9]+$ ]]; then
    pfctl -X "$old" >/dev/null 2>&1 || true
  fi
}

release_token() {
  if [[ -s $TOKEN_FILE ]]; then
    local token; token=$(cat "$TOKEN_FILE")
    if [[ $token =~ ^[0-9]+$ ]]; then pfctl -X "$token" >/dev/null 2>&1 || true; fi
  fi
  rm -f "$TOKEN_FILE"
}

# load_validated FILE: check FILE with pfctl -n, then load it as the main ruleset.
load_validated() {
  local file=$1 err
  if ! err=$(pfctl -nf "$file" 2>&1); then
    rm -f "$file"
    fail "generated ruleset failed validation: $(printf '%s\n' "$err" | grep -v -e 'flushing' -e 'ALTQ' | head -n 5)"
  fi
  mv -f "$file" "$RULES_FILE"
  pfctl -f "$RULES_FILE" >/dev/null 2>&1 || fail "pfctl could not load the ruleset"
}

anchors_in_use() {
  local n
  for n in $ANCHOR_NAMES; do [[ -s "$ANCHOR_DIR/$n.conf" ]] && return 0; done
  return 1
}

# Main ruleset when no lock is active: the base ruleset (pf enabled, token
# held) if a feature anchor is in use, otherwise the untouched system state.
apply_unlocked_ruleset() {
  if anchors_in_use; then
    ensure_state_dir
    local tmp; tmp=$(mktemp "$STATE_DIR/rules.XXXXXX")
    render_base_rules > "$tmp"
    load_validated "$tmp"
    acquire_token
  else
    pfctl -f /etc/pf.conf >/dev/null 2>&1 || fail "could not reload /etc/pf.conf"
    release_token
    rm -f "$RULES_FILE"
  fi
}

do_lock() {
  require_root
  parse_lock_args "$@"
  ensure_state_dir

  local tmp; tmp=$(mktemp "$STATE_DIR/rules.XXXXXX")
  render_rules > "$tmp"
  load_validated "$tmp"
  acquire_token
  # Flush states created before the lock so open connections cannot continue.
  pfctl -F states >/dev/null 2>&1 || true

  lock_active || fail "ruleset loaded but lock is not active"

  if ((PERSIST == 1)); then
    printf '%s\n' "${ALL_ARGS[@]}" > "$PERSIST_FILE.tmp" && mv -f "$PERSIST_FILE.tmp" "$PERSIST_FILE"
  else
    rm -f "$PERSIST_FILE"
  fi
  echo "locked mode=$MODE"
}

do_unlock() {
  require_root
  rm -f "$PERSIST_FILE"
  apply_unlocked_ruleset
  if lock_active; then fail "lock is still active after unlock"; fi
  echo "unlocked"
}

do_status() {
  require_root
  local enabled=0 active=0 mode="none" persist=0 a list=""
  pf_enabled && enabled=1
  lock_active && active=1
  if [[ -f $RULES_FILE ]]; then
    mode=$(sed -n 's/^# mode=\([a-z]*\).*/\1/p' "$RULES_FILE" | head -n 1)
    [[ -n $mode ]] || mode="unknown"
  fi
  [[ -f $PERSIST_FILE ]] && persist=1
  for a in $ANCHOR_NAMES; do
    if [[ -s "$ANCHOR_DIR/$a.conf" ]]; then list="$list${list:+,}$a"; fi
  done
  echo "helper_version=$HELPER_VERSION"
  echo "pf_enabled=$enabled"
  echo "active=$active"
  echo "mode=$mode"
  echo "persist=$persist"
  echo "anchors=$list"
}

# ---------------------------------------------------------------------------
# Feature anchors
# ---------------------------------------------------------------------------
valid_anchor_name() { [[ " $ANCHOR_NAMES " == *" $1 "* ]]; }

# Each non-comment line must be a table, block or pass rule, and none may
# redirect, translate, route, load other anchors or read files.
validate_anchor_rules() {
  local file=$1 line lower n=0
  while IFS= read -r line || [[ -n $line ]]; do
    n=$((n + 1))
    line=${line#"${line%%[![:space:]]*}"}
    [[ -z $line || $line == \#* ]] && continue
    case $line in
      'table <ipks_'*|'block '*|'pass '*) ;;
      *) fail "anchor line $n: only table/block/pass rules are allowed" 2 ;;
    esac
    lower=$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]')
    case " $lower " in
      *' rdr '*|*' nat '*|*' binat '*|*route-to*|*reply-to*|*dup-to*|*divert*|*' anchor '*|*' load '*|*' file '*|*' set '*|*' scrub '*|*'`'*|*'$('*)
        fail "anchor line $n: forbidden keyword" 2 ;;
    esac
  done < "$file"
}

# load_anchor NAME: (re)load the full and the block-only copy into pf.
load_anchor() {
  local name=$1
  local full="$ANCHOR_DIR/$name.conf" locked="$ANCHOR_DIR/$name.locked.conf"
  if [[ -s $full ]]; then
    pfctl -a "$FULL_ANCHOR/$name" -f "$full" >/dev/null 2>&1 || fail "could not load anchor $name"
    pfctl -a "$LOCKED_ANCHOR/$name" -f "$locked" >/dev/null 2>&1 || fail "could not load locked anchor $name"
  else
    pfctl -a "$FULL_ANCHOR/$name" -F all >/dev/null 2>&1 || true
    pfctl -a "$LOCKED_ANCHOR/$name" -F all >/dev/null 2>&1 || true
  fi
}

remove_anchor_files() {
  # Paths are built from a constant directory and a whitelisted name.
  case $1 in
    blocker) rm -f /var/db/ipkillswitch/anchors/blocker.conf /var/db/ipkillswitch/anchors/blocker.locked.conf ;;
    threats) rm -f /var/db/ipkillswitch/anchors/threats.conf /var/db/ipkillswitch/anchors/threats.locked.conf ;;
  esac
}

do_anchor_set() {
  require_root
  local name=${1:-}
  valid_anchor_name "$name" || fail "anchor must be one of: $ANCHOR_NAMES" 2
  ensure_state_dir

  local tmp locked err
  tmp=$(mktemp "$ANCHOR_DIR/in.XXXXXX")
  locked=$(mktemp "$ANCHOR_DIR/in.XXXXXX")
  head -c $((MAX_ANCHOR_BYTES + 1)) > "$tmp"
  if (( $(wc -c < "$tmp") > MAX_ANCHOR_BYTES )); then rm -f "$tmp" "$locked"; fail "anchor rules too large" 2; fi
  if ! ( validate_anchor_rules "$tmp" ); then rm -f "$tmp" "$locked"; exit 2; fi
  grep -E '^[[:space:]]*(table|block)[[:space:]]' "$tmp" > "$locked" || true
  if ! err=$(pfctl -a "$FULL_ANCHOR/$name" -nf "$tmp" 2>&1); then
    rm -f "$tmp" "$locked"
    fail "anchor rules failed validation: $(printf '%s\n' "$err" | grep -v ALTQ | head -n 3)"
  fi

  if grep -qE '^[[:space:]]*(block|pass)[[:space:]]' "$tmp"; then
    mv -f "$tmp" "$ANCHOR_DIR/$name.conf"
    mv -f "$locked" "$ANCHOR_DIR/$name.locked.conf"
  else
    rm -f "$tmp" "$locked"
    remove_anchor_files "$name"
  fi
  load_anchor "$name"
  # Make sure the main ruleset references the anchors (or drops the reference).
  if ! lock_active; then apply_unlocked_ruleset; fi
  echo "anchor $name set"
}

do_anchor_validate() {
  # Unprivileged: validate anchor rules from stdin exactly as anchor-set would.
  local tmp err
  tmp=$(mktemp "${TMPDIR:-/tmp}/ipks-anchor.XXXXXX")
  head -c $((MAX_ANCHOR_BYTES + 1)) > "$tmp"
  if (( $(wc -c < "$tmp") > MAX_ANCHOR_BYTES )); then rm -f "$tmp"; fail "anchor rules too large" 2; fi
  if ! ( validate_anchor_rules "$tmp" ); then rm -f "$tmp"; exit 2; fi
  if ! err=$(pfctl -a "$FULL_ANCHOR/test" -nf "$tmp" 2>&1); then
    rm -f "$tmp"; fail "anchor rules failed validation: $(printf '%s\n' "$err" | grep -v ALTQ | head -n 1)"
  fi
  echo "block-only copy:"
  grep -E '^[[:space:]]*(table|block)[[:space:]]' "$tmp" || true
  rm -f "$tmp"
}

do_anchor_clear() {
  require_root
  local name=${1:-}
  valid_anchor_name "$name" || fail "anchor must be one of: $ANCHOR_NAMES" 2
  remove_anchor_files "$name"
  load_anchor "$name"
  if ! lock_active; then apply_unlocked_ruleset; fi
  echo "anchor $name cleared"
}

# ---------------------------------------------------------------------------
# /etc/hosts sinkhole block and DNS cache
# ---------------------------------------------------------------------------
do_flush_dns() {
  dscacheutil -flushcache >/dev/null 2>&1 || true
  killall -HUP mDNSResponder >/dev/null 2>&1 || true
}

# Reads domain names from stdin and rewrites only the app's marker block.
render_hosts() {
  local current=$1 domains=$2 n=$3 d
  awk -v s="$HOSTS_START" -v e="$HOSTS_END" '
    { t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t) }
    t == s { skip = 1; next }
    t == e { skip = 0; next }
    !skip { lines[++c] = $0 }
    END { while (c > 0 && lines[c] ~ /^[ \t]*$/) c--; for (i = 1; i <= c; i++) print lines[i] }' "$current"
  if ((n > 0)); then
    echo ""
    echo "$HOSTS_START"
    echo "# Managed automatically by IPKillSwitch. Do not edit inside this block."
    sort -u "$domains" | while IFS= read -r d; do
      printf '0.0.0.0 %s\n:: %s\n' "$d" "$d"
    done
    echo "$HOSTS_END"
  fi
}

read_domains() {
  # read_domains OUTFILE: validate stdin, one domain per line; prints the count.
  local out=$1 n=0 d
  while IFS= read -r d || [[ -n $d ]]; do
    # Trim surrounding whitespace only: a line with inner whitespace (for
    # example "1.2.3.4 bank.com") is rejected, never merged into one name.
    d=${d#"${d%%[![:space:]]*}"}
    d=${d%"${d##*[![:space:]]}"}
    [[ -z $d ]] && continue
    d=$(printf '%s' "$d" | tr '[:upper:]' '[:lower:]')
    [[ ${#d} -le 253 && $d =~ $DOMAIN_RE ]] || fail "invalid domain: $d" 2
    n=$((n + 1))
    ((n <= MAX_DOMAINS)) || fail "too many domains" 2
    printf '%s\n' "$d" >> "$out"
  done
  echo "$n"
}

do_hosts_render() {
  # Unprivileged: shows what hosts-set would write (used by the tests).
  local domains n
  domains=$(mktemp "${TMPDIR:-/tmp}/ipks-domains.XXXXXX")
  n=$(read_domains "$domains") || { rm -f "$domains"; exit 2; }
  render_hosts "$HOSTS_FILE" "$domains" "$n"
  rm -f "$domains"
}

do_hosts_set() {
  require_root
  local dir domains tmp n
  dir=$(dirname "$HOSTS_FILE")
  domains=$(mktemp "$dir/.ipks-domains.XXXXXX")
  n=$(read_domains "$domains") || { rm -f "$domains"; exit 2; }
  tmp=$(mktemp "$dir/.ipks-hosts.XXXXXX")
  render_hosts "$HOSTS_FILE" "$domains" "$n" > "$tmp"
  rm -f "$domains"
  chown root:wheel "$tmp"
  chmod 644 "$tmp"
  mv -f "$tmp" "$HOSTS_FILE"
  do_flush_dns
  echo "hosts set domains=$n"
}

# ---------------------------------------------------------------------------
# Boot, install, uninstall
# ---------------------------------------------------------------------------
do_boot() {
  require_root
  local n
  for n in $ANCHOR_NAMES; do load_anchor "$n"; done
  if [[ ! -s $PERSIST_FILE ]]; then
    if anchors_in_use; then apply_unlocked_ruleset; fi
    echo "no lock to restore"
    return 0
  fi
  local args=() line
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -n $line ]] && args+=("$line")
  done < "$PERSIST_FILE"
  ((${#args[@]} > 0)) || { echo "no lock to restore"; return 0; }
  do_lock "${args[@]}"
}

do_install() {
  require_root
  local user=${1:-}
  [[ $user =~ $USER_RE ]] || fail "invalid user name" 2
  id "$user" >/dev/null 2>&1 || fail "no such user: $user" 2

  local src=$0
  [[ -f $src ]] || fail "cannot locate helper source"

  install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
  if [[ $src != "$INSTALL_PATH" ]]; then
    install -o root -g wheel -m 755 "$src" "$INSTALL_PATH"
  fi
  ensure_state_dir

  # sudoers: the user may run exactly this root-owned helper without a password.
  # This replaces the old rule that allowed /sbin/pfctl with any argument and
  # copying /tmp/ipkillswitch.hosts.tmp over /etc/hosts.
  local tmp; tmp=$(mktemp "$STATE_DIR/sudoers.XXXXXX")
  printf '%s ALL=(root) NOPASSWD: %s\n' "$user" "$INSTALL_PATH" > "$tmp"
  visudo -cf "$tmp" >/dev/null || { rm -f "$tmp"; fail "sudoers validation failed"; }
  install -o root -g wheel -m 440 "$tmp" "$SUDOERS_FILE"
  rm -f "$tmp"

  # Boot guard: re-applies a persisted lock early at boot, before any user logs in.
  cat > "$DAEMON_PLIST.tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$DAEMON_LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$INSTALL_PATH</string>
        <string>boot</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
EOF
  chown root:wheel "$DAEMON_PLIST.tmp"
  chmod 644 "$DAEMON_PLIST.tmp"
  mv -f "$DAEMON_PLIST.tmp" "$DAEMON_PLIST"
  launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap system "$DAEMON_PLIST" >/dev/null 2>&1 || true
  echo "installed version=$HELPER_VERSION"
}

do_uninstall() {
  require_root
  local n
  for n in $ANCHOR_NAMES; do remove_anchor_files "$n"; load_anchor "$n" || true; done
  if lock_active || [[ -f $TOKEN_FILE || -f $RULES_FILE ]]; then do_unlock >/dev/null || true; fi
  printf '' | do_hosts_set >/dev/null 2>&1 || true
  launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
  rm -f "$DAEMON_PLIST" "$SUDOERS_FILE" "$INSTALL_PATH"
  rm -rf /var/db/ipkillswitch
  echo "uninstalled"
}

usage() {
  cat >&2 <<EOF
usage: $(basename "$0") <verb> [options]
  version                         print helper version
  render  --mode block|vpn [...]  print the kill-switch ruleset without loading it
  lock    --mode block|vpn [--allow-lan] [--block-ipv6] [--persist]
          [--tunnel IFACE]... [--endpoint IP]...
  unlock                          release the lock (system ruleset + anchors)
  status                          key=value status lines
  anchor-set blocker|threats      replace a feature anchor with rules from stdin
  anchor-clear blocker|threats    remove a feature anchor
  anchor-validate                 check anchor rules from stdin (no root)
  hosts-render                    print the /etc/hosts hosts-set would write
  hosts-set                       sinkhole the domains on stdin in /etc/hosts
  flush-dns                       flush the DNS caches
  boot                            re-apply anchors and a persisted lock
  install <user>                  install helper, sudoers rule and boot guard
  uninstall                       remove everything installed
EOF
  exit 2
}

main() {
  (($# >= 1)) || usage
  local verb=$1; shift
  case $verb in
    version) echo "$HELPER_VERSION" ;;
    render) parse_lock_args "$@"; render_rules ;;
    lock) do_lock "$@" ;;
    unlock) do_unlock ;;
    status) do_status ;;
    anchor-set) do_anchor_set "$@" ;;
    anchor-clear) do_anchor_clear "$@" ;;
    anchor-validate) do_anchor_validate ;;
    hosts-render) do_hosts_render ;;
    hosts-set) do_hosts_set ;;
    flush-dns) require_root; do_flush_dns; echo "flushed" ;;
    boot) do_boot ;;
    install) do_install "$@" ;;
    uninstall) do_uninstall ;;
    *) usage ;;
  esac
}

main "$@"
