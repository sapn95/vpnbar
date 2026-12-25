#!/usr/bin/env bats
#
# The command line: link, unlink, and the doctor that exists because the first
# thing to go wrong is a menu bar manager holding the icon off-screen, which
# looks exactly like a program that failed to start.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../scripts/vpnbar"
  TMP="$(mktemp -d)"
  STUB="${TMP}/bin"
  mkdir -p "${STUB}"

  export HOME="${TMP}/home"
  mkdir -p "${HOME}/.hammerspoon"

  export VPNBAR_APP_DIR="${TMP}/Applications"
  export VPNBAR_HAMMERSPOON_APP="${TMP}/Hammerspoon.app"
  mkdir -p "${VPNBAR_HAMMERSPOON_APP}"

  # `hs` answers with whatever the test puts in STUB_HS_ANSWER; `pgrep` decides
  # whether Hammerspoon counts as running and, asked about Bartender, whether
  # Bartender does; `osascript` answers for Bartender.
  export STUB_HS_CALLS="${TMP}/hs-calls"
  : >"${STUB_HS_CALLS}"
  # One answer per call when STUB_HS_ANSWER_FILE is set (a line is consumed
  # per call); otherwise the same answer every time.
  cat >"${STUB}/hs" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STUB_HS_CALLS}"
if [ -n "${STUB_HS_ANSWER_FILE:-}" ] && [ -s "${STUB_HS_ANSWER_FILE}" ]; then
  head -n 1 "${STUB_HS_ANSWER_FILE}"
  tail -n +2 "${STUB_HS_ANSWER_FILE}" >"${STUB_HS_ANSWER_FILE}.next"
  mv "${STUB_HS_ANSWER_FILE}.next" "${STUB_HS_ANSWER_FILE}"
  exit 0
fi
# With STUB_HS_RENDERS set it also does what the real one would have done: the
# script it is handed names the files it writes, so the stub creates them. That
# is what makes the icon path testable without a canvas.
if [ "${STUB_HS_RENDERS:-0}" = "1" ]; then
  for script in $(printf '%s\n' "$*" | grep -oE "dofile\('[^']+'\)" | sed "s/dofile('//;s/')\$//"); do
    [ -f "${script}" ] || continue
    folder="$(grep -oE 'saveToFile\("[^"]+/' "${script}" | head -1 | sed 's/saveToFile("//;s|/$||')"
    [ -n "${folder}" ] || continue
    for name in 16x16 16x16@2x 32x32 32x32@2x 128x128 128x128@2x 256x256 256x256@2x 512x512 512x512@2x; do
      : >"${folder}/icon_${name}.png"
    done
  done
fi
printf '%s\n' "${STUB_HS_ANSWER:-}"
EOF
# `iconutil -c icns <iconset> -o <out>`: it refuses an iconset with nothing in
# it, which is what the real one does and what the no-Hammerspoon path relies on.
cat >"${STUB}/iconutil" <<'EOF'
#!/usr/bin/env bash
iconset=""
out=""
previous=""
for argument in "$@"; do
  case "${previous}" in -o) out="${argument}" ;; esac
  case "${argument}" in *.iconset) iconset="${argument}" ;; esac
  previous="${argument}"
done
[ -n "${iconset}" ] && [ -n "${out}" ] || exit 1
ls "${iconset}"/*.png >/dev/null 2>&1 || exit 1
printf 'icns\n' >"${out}"
EOF
chmod +x "${STUB}/iconutil"
  cat >"${STUB}/pgrep" <<'EOF'
#!/usr/bin/env bash
case "$*" in *Bartender*) exit "${STUB_PGREP_BARTENDER_EXIT:-0}" ;; esac
exit "${STUB_PGREP_EXIT:-0}"
EOF
  cat >"${STUB}/osascript" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${STUB_OSASCRIPT_ANSWER:-}"
EOF
  # Nothing in these tests should wait for real: the start fallback polls
  # thirty times with a sleep between.
  printf '#!/usr/bin/env bash\nexit 0\n' >"${STUB}/sleep"
  chmod +x "${STUB}/hs" "${STUB}/pgrep" "${STUB}/osascript" "${STUB}/sleep"
  # Never let a search reach the real Hammerspoon on this machine.
  export VPNBAR_HS="${STUB}/hs"
  export PATH="${STUB}:${PATH}"
  # Everything the doctor reads about the machine, stubbed for every test:
  # one that reached the real network stack would report this laptop's own
  # faults, and pass or fail with them.
  # `ifconfig` from NET_IFCONFIG, `netstat` from NET_ROUTES (a file the route
  # stub edits, so a delete is visible to the check that follows it).
  export NET_IFCONFIG="${TMP}/ifconfig"
  export NET_ROUTES="${TMP}/routes"
  export NET_ROUTE_CALLS="${TMP}/route-calls"
  : >"${NET_ROUTE_CALLS}"
  cat >"${STUB}/ifconfig" <<'EOF'
#!/usr/bin/env bash
# NET_IFCONFIG_LATER is what every read after the first one sees: a tunnel
# that comes up while the command is running.
if [ -n "${NET_IFCONFIG_LATER:-}" ]; then
  if [ -e "${NET_IFCONFIG_LATER}.read" ]; then
    cat "${NET_IFCONFIG_LATER}"
    exit 0
  fi
  : >"${NET_IFCONFIG_LATER}.read"
fi
cat "${NET_IFCONFIG}"
EOF
  cat >"${STUB}/netstat" <<'EOF'
#!/usr/bin/env bash
family="inet"
while [ $# -gt 0 ]; do
  case "$1" in -f) family="$2"; shift ;; esac
  shift
done
printf 'Routing tables\n\nInternet:\nDestination        Gateway            Flags               Netif Expire\n'
grep -E "^${family} " "${NET_ROUTES}" 2>/dev/null | sed "s/^${family} //" || true
EOF
  cat >"${STUB}/route" <<'EOF'
#!/usr/bin/env bash
# `get` is a read. It answers from NET_ROUTE_GET, whose lines are
# `address|destination|mask|gateway|netif`. An empty gateway field prints no
# `gateway:` line at all, which is what the real command does for an interface
# route,
# and is deliberately not logged: NET_ROUTE_CALLS is the record of what was
# changed, and a dry run that asked a question has still changed nothing.
# A lookup made with `-host` is keyed `host:<address>`, because the real
# command answers it differently from the same address without it.
for argument in "$@"; do
  if [ "${argument}" = "get" ]; then
    host=""
    case " $* " in *" -host "*) host="host:" ;; esac
    shift $(($# - 1))
    want="${host}$1"
    line="$(grep -E "^${want}\|" "${NET_ROUTE_GET:-/dev/null}" 2>/dev/null | head -1)"
    [ -n "${line}" ] || exit 1
    printf '   route to: %s\n' "${want}"
    printf 'destination: %s\n' "$(printf '%s' "${line}" | cut -d'|' -f2)"
    mask="$(printf '%s' "${line}" | cut -d'|' -f3)"
    [ -z "${mask}" ] || printf '       mask: %s\n' "${mask}"
    gateway="$(printf '%s' "${line}" | cut -d'|' -f4)"
    [ -z "${gateway}" ] || printf '    gateway: %s\n' "${gateway}"
    printf '  interface: %s\n' "$(printf '%s' "${line}" | cut -d'|' -f5)"
    exit 0
  fi
done
printf '%s\n' "$*" >>"${NET_ROUTE_CALLS}"
[ "${STUB_ROUTE_EXIT:-0}" = "0" ] || exit "${STUB_ROUTE_EXIT}"
# A `-net a.b.c.d/len gateway` change shows up in what `get` answers next, the
# way the kernel's table would, unless STUB_ROUTE_NOOP pretends the call did
# nothing while exiting 0.
if [ "${STUB_ROUTE_NOOP:-0}" = "0" ]; then
  verb="" net="" last=""
  previous=""
  for argument in "$@"; do
    case "${argument}" in add | change | delete) verb="${argument}" ;; esac
    case "${previous}" in -net) net="${argument}" ;; esac
    previous="${argument}"
    last="${argument}"
  done
  case "${net}" in
    */*.* | *.*/*)
      length="${net#*/}"
      bits=$(((4294967295 << (32 - length)) & 4294967295))
      mask="$((bits >> 24 & 255)).$((bits >> 16 & 255)).$((bits >> 8 & 255)).$((bits & 255))"
      grep -v -F "${net}|" "${NET_ROUTE_GET}" >"${NET_ROUTE_GET}.next" || true
      if [ "${verb}" != delete ]; then
        printf '%s|%s|%s|%s|en0\n' "${net}" "${net%/*}" "${mask}" "${last}" | cat - "${NET_ROUTE_GET}.next" >"${NET_ROUTE_GET}.tmp"
        mv "${NET_ROUTE_GET}.tmp" "${NET_ROUTE_GET}.next"
      fi
      mv "${NET_ROUTE_GET}.next" "${NET_ROUTE_GET}"
      ;;
  esac
fi
# The destination is the argument after -host or -net.
destination=""
previous=""
for argument in "$@"; do
  case "${previous}" in -host | -net) destination="${argument}" ;; esac
  previous="${argument}"
done
[ -n "${destination}" ] || exit 0
grep -v -E "^[a-z6]+ ${destination} " "${NET_ROUTES}" >"${NET_ROUTES}.next" || true
mv "${NET_ROUTES}.next" "${NET_ROUTES}"
EOF
  # `sudo` runs the command as the test user. `sudo -n -k <helper> status` is
  # the question whether the sudoers line for the local-network helper is in
  # place, answered from STUB_SUDO_ALLOWED.
  cat >"${STUB}/sudo" <<'EOF'
#!/usr/bin/env bash
[ "$1" != "-v" ] || exit 0
asking=0
while :; do
  case "$1" in
    -n) asking=1; shift ;;
    -k) shift ;;
    *) break ;;
  esac
done
case "$1 ${2:-}" in
  *vpnbar-localroute\ status)
    if [ "${asking}" = 1 ] && [ "${STUB_SUDO_ALLOWED:-0}" != "1" ]; then
      exit 1
    fi
    ;;
esac
exec "$@"
EOF
  # The root-owned places `vpnbar local` writes, moved under the test's own
  # folder. Set for every test: a doctor that read this machine's real list
  # would report its own networks.
  export VPNBAR_LOCAL_FILE="${TMP}/etc/vpnbar/local-networks"
  export VPNBAR_LOCAL_HELPER="${TMP}/libexec/vpnbar-localroute"
  export VPNBAR_LOCAL_SUDOERS="${TMP}/sudoers.d/vpnbar"
  mkdir -p "${TMP}/sudoers.d"
  # `install` without the owner and group nobody but root may set.
  cat >"${STUB}/install" <<'EOF'
#!/usr/bin/env bash
directory=0
while [ $# -gt 0 ]; do
  case "$1" in
    -d) directory=1 ;;
    -o | -g | -m) shift ;;
    *) break ;;
  esac
  shift
done
if [ "${directory}" = 1 ]; then
  mkdir -p "$@"
else
  cp "$1" "$2"
fi
EOF
  cat >"${STUB}/visudo" <<'EOF'
#!/usr/bin/env bash
exit "${STUB_VISUDO_EXIT:-0}"
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"${STUB}/chown"
  chmod +x "${STUB}/chown"
  # `arp -n <address>` from NET_ARP, whose lines are `address mac [interface]`,
  # one output line per matching entry, en0 when no interface is given.
  export NET_ARP="${TMP}/arp"
  : >"${NET_ARP}"
  cat >"${STUB}/arp" <<'EOF'
#!/usr/bin/env bash
for argument in "$@"; do want="${argument}"; done
lines="$(awk -v want="${want}" '$1 == want { printf "? (%s) at %s on %s ifscope [ethernet]\n", $1, $2, ($3 == "" ? "en0" : $3) }' "${NET_ARP}")"
if [ -n "${lines}" ]; then
  printf '%s\n' "${lines}"
else
  printf '%s (%s) -- no entry\n' "${want}" "${want}"
fi
EOF
  chmod +x "${STUB}/install" "${STUB}/visudo" "${STUB}/arp"
  cat >"${STUB}/systemextensionsctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${STUB_EXTENSIONS:-}"
EOF
  chmod +x "${STUB}/ifconfig" "${STUB}/netstat" "${STUB}/route" "${STUB}/sudo" "${STUB}/systemextensionsctl"
  # `scutil` answers from NET_SCUTIL_SERVICES and NET_SCUTIL_SERVERS; `nc`
  # decides whether a resolver answers at all.
  export NET_SCUTIL_SERVICES="${TMP}/scutil-services"
  export NET_SCUTIL_SERVERS="${TMP}/scutil-servers"
  export NET_SCUTIL_CALLS="${TMP}/scutil-calls"
  export NET_SCUTIL_DNS="${TMP}/scutil-dns"
  export NET_ROUTE_GET="${TMP}/route-get"
  : >"${NET_SCUTIL_SERVICES}"
  : >"${NET_SCUTIL_SERVERS}"
  : >"${NET_SCUTIL_CALLS}"
  : >"${NET_SCUTIL_DNS}"
  : >"${NET_ROUTE_GET}"
  cat >"${STUB}/scutil" <<'EOF'
#!/usr/bin/env bash
# `--dns` is an argument, not a command on stdin. Answered before anything is
# read, because `cat` on a terminal with no input hangs the whole suite.
if [ "${1:-}" = "--dns" ]; then
  cat "${NET_SCUTIL_DNS}"
  exit 0
fi
input="$(cat)"
printf '%s\n' "${input}" >>"${NET_SCUTIL_CALLS}"
case "${input}" in
  list) cat "${NET_SCUTIL_SERVICES}" ;;
  "show State:/Network/Global/IPv4")
    [ -n "${NET_SCUTIL_PRIMARY:-}" ] && printf '<dictionary> {\n  PrimaryService : %s\n}\n' "${NET_SCUTIL_PRIMARY}"
    ;;
  "show State:/Network/Service/"*/DNS)
    service="${input#show State:/Network/Service/}"
    service="${service%/DNS}"
    printf '<dictionary> {\n  ServerAddresses : <array> {\n'
    grep -E "^${service}\|" "${NET_SCUTIL_SERVERS}" 2>/dev/null | cut -d'|' -f2 | tr ' ' '\n' | while read -r one; do
      [ -n "${one}" ] && printf '    0 : %s\n' "${one}"
    done
    printf '  }\n}\n'
    ;;
esac
EOF
  # `dig` answers for exactly the servers named in NET_DNS_ALIVE. Matched on
  # the @server argument alone: comparing every argument would let a timeout of
  # "1" in NET_DNS_ALIVE report every resolver as alive.
  cat >"${STUB}/dig" <<'EOF'
#!/usr/bin/env bash
server=""
for argument in "$@"; do
  case "${argument}" in @*) server="${argument#@}" ;; esac
done
# No @server is a plain name lookup, which is a different question: whether
# anything resolves at all. A failure is exit 9 with the diagnostic on stdout,
# because that is what the real dig does and a check on the output alone reads
# it as an answer.
if [ -z "${server}" ]; then
  if [ -z "${NET_NAME_RESOLVES:-}" ]; then
    printf ';; connection timed out; no servers could be reached\n'
    exit 9
  fi
  printf '%s\n' "${NET_NAME_RESOLVES}"
  exit "${NET_NAME_RESOLVES_STATUS:-0}"
fi
# A resolver that answers names an address, as `+short` prints one.
for alive in ${NET_DNS_ALIVE:-}; do
  if [ "${alive}" = "${server}" ]; then
    printf '203.0.113.10\n'
    exit 0
  fi
done
exit 1
EOF
  cat >"${STUB}/ping" <<'EOF'
#!/usr/bin/env bash
target=""
for argument in "$@"; do target="${argument}"; done
for alive in ${NET_PING_ALIVE:-}; do
  [ "${alive}" = "${target}" ] && exit 0
done
exit 1
EOF
  cat >"${STUB}/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s' "${NET_UPLINK_BODY:-}"
exit "${NET_UPLINK_EXIT:-0}"
EOF
  chmod +x "${STUB}/scutil" "${STUB}/dig" "${STUB}/ping" "${STUB}/curl"
  printf '%s\n' 'en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500' >"${NET_IFCONFIG}"
  # A machine that is on a working network, which is what every test other than
  # the uplink ones assumes about the one they run on.
  printf '%s\n' 'inet default            192.168.1.1        UGScg               en0' >"${NET_ROUTES}"
  export NET_PING_ALIVE="192.168.1.1"
  export NET_UPLINK_BODY="<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
  export NET_UPLINK_EXIT=0
  export NET_NAME_RESOLVES="203.0.113.10"
  export STUB_HS_ANSWER="900 32 22"
  # Bartender 7's answer to `list menu bar item details`: one object per item,
  # key order not fixed.
  export STUB_OSASCRIPT_ANSWER='[{"state":"visible","id":"plist:status:org.hammerspoon.Hammerspoon::vpnbar","name":"Hammerspoon"}]'
}

teardown() {
  rm -rf "${TMP}"
}

loads_it() {
  printf 'local v = hs.loadSpoon("VpnBar")\n_G.vpnbar = v:start()\n' >"${HOME}/.hammerspoon/init.lua"
}

@test "no verb is a usage error" {
  run "${SCRIPT}"
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"usage:"* ]]
}

@test "link creates the symlink and prints the line to add" {
  run "${SCRIPT}" link
  [ "${status}" -eq 0 ]
  [ -L "${HOME}/.hammerspoon/Spoons/VpnBar.spoon" ]
  [[ "${output}" == *'hs.loadSpoon("VpnBar"):start()'* ]]
}

@test "link says nothing to add when the config already loads it" {
  loads_it
  run "${SCRIPT}" link
  [[ "${output}" == *"already loads it"* ]]
}

@test "link is idempotent" {
  run "${SCRIPT}" link
  run "${SCRIPT}" link
  [ "${status}" -eq 0 ]
  [ -L "${HOME}/.hammerspoon/Spoons/VpnBar.spoon" ]
}

@test "unlink removes the symlink and leaves the config alone" {
  loads_it
  "${SCRIPT}" link
  run "${SCRIPT}" unlink
  [ "${status}" -eq 0 ]
  [ ! -e "${HOME}/.hammerspoon/Spoons/VpnBar.spoon" ]
  grep -q 'loadSpoon' "${HOME}/.hammerspoon/init.lua"
}

@test "doctor is happy when everything is in place" {
  "${SCRIPT}" link
  loads_it
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Nothing to fix"* ]]
}

@test "doctor accepts a config that keeps a handle on the Spoon" {
  # The two-line form. Matching the whole suggested line would call it broken.
  "${SCRIPT}" link
  loads_it
  run "${SCRIPT}" doctor
  [[ "${output}" != *"init.lua does not load it"* ]]
}

@test "doctor says the timer is running when it is" {
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="900 32 22 ticks"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"checks the connections on its timer"* ]]
  [[ "${output}" == *"icon is on screen at x=900"* ]]
  [[ "${output}" == *"Nothing to fix"* ]]
}

@test "doctor fails on a timer that has stopped and still reads the icon" {
  # Measured on 13.12.2026: Hammerspoon had stopped the timer after an error,
  # the menu went on working, and a dropped tunnel stayed down (ADR 0053).
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="900 32 22 stopped"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"its timer has stopped"* ]]
  [[ "${output}" == *"vpnbar restart"* ]]
  [[ "${output}" == *"icon is on screen at x=900"* ]]
  [[ "${output}" == *"1 thing(s) to fix"* ]]
}

@test "doctor reads a stopped timer with the icon hidden as two things" {
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="-9224 32 22 stopped"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"its timer has stopped"* ]]
  [[ "${output}" == *"off-screen at x=-9224"* ]]
  [[ "${output}" == *"2 thing(s) to fix"* ]]
}

@test "doctor says nothing about a timer an older Spoon does not report" {
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="900 32 22"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" != *"timer"* ]]
}

@test "the Spoon is looked for where hs.loadSpoon puts it, not only in _G.vpnbar" {
  # LOAD_LINE sets no global. Asking for _G.vpnbar alone read a Spoon loaded
  # that way as not running: stop did nothing and the doctor checked nothing.
  "${SCRIPT}" link
  loads_it
  run "${SCRIPT}" doctor
  grep -q 'spoon.VpnBar' "${STUB_HS_CALLS}"
  : >"${STUB_HS_CALLS}"
  export STUB_HS_ANSWER="stopped"
  run "${SCRIPT}" stop
  [ "${status}" -eq 0 ]
  grep -q 'spoon.VpnBar' "${STUB_HS_CALLS}"
}

@test "doctor names the menu bar manager when the icon is off-screen" {
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="-9224 32 22"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"off-screen"* ]]
  [[ "${output}" == *"Bartender"* ]]
}

@test "doctor does not read a zero-height frame as on screen" {
  # An item Bartender 7 keeps in its hidden section has no window at all and
  # reports x=0, height 0. This used to be reported as "on screen at x=0".
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="0 22 0"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"no frame"* ]]
  [[ "${output}" != *"on screen"* ]]
  [[ "${output}" != *"off-screen"* ]]
  [[ "${output}" != *"Nothing to fix"* ]]
}

@test "an icon Bartender hides is one thing to fix, not two" {
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="0 22 0"
  export STUB_OSASCRIPT_ANSWER='[{"id":"plist:status:org.hammerspoon.Hammerspoon::vpnbar","state":"hidden"}]'
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"Bartender is hiding it"* ]]
  [[ "${output}" == *"1 thing(s) to fix"* ]]
}

@test "doctor reports that Bartender shows the icon" {
  "${SCRIPT}" link
  loads_it
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Bartender shows it"* ]]
}

@test "doctor fails when Bartender hides the icon and names the item to drag" {
  "${SCRIPT}" link
  loads_it
  export STUB_OSASCRIPT_ANSWER='[{"id":"plist:status:com.example.other::Item-0","state":"visible"},{"id":"plist:status:org.hammerspoon.Hammerspoon::vpnbar","name":"Hammerspoon","state":"hidden"}]'
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"Bartender is hiding it"* ]]
  [[ "${output}" == *"Menu Bar"* ]]
  [[ "${output}" == *"plist:status:org.hammerspoon.Hammerspoon::vpnbar"* ]]
}

@test "doctor notes an icon Bartender has not listed" {
  "${SCRIPT}" link
  loads_it
  export STUB_OSASCRIPT_ANSWER='[{"id":"plist:status:com.example.other::Item-0","state":"visible"}]'
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"not listed"* ]]
}

@test "doctor leaves Bartender out when it is not running" {
  "${SCRIPT}" link
  loads_it
  export STUB_PGREP_BARTENDER_EXIT=1
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Bartender"* ]]
}

@test "doctor does not fail on Bartender running but not answering" {
  "${SCRIPT}" link
  loads_it
  export STUB_OSASCRIPT_ANSWER=""
  run "${SCRIPT}" doctor
  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Bartender"* ]]
}

@test "every call to hs launches Hammerspoon without a prompt" {
  # Without -A the client, told by LaunchServices that Hammerspoon is not
  # running, opens a modal alert that no timeout covers.
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="started"
  "${SCRIPT}" start >/dev/null
  run "${SCRIPT}" doctor
  grep -q '^-A -c' "${STUB_HS_CALLS}"
  ! grep -q '^-c ' "${STUB_HS_CALLS}"
}

@test "doctor says so when the Spoon is not linked" {
  loads_it
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"vpnbar link"* ]]
}

@test "doctor says so when the config does not load it" {
  "${SCRIPT}" link
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"init.lua does not load it"* ]]
}

@test "doctor says so when Hammerspoon is not running" {
  "${SCRIPT}" link
  loads_it
  export STUB_PGREP_EXIT=1
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"not running"* ]]
}

@test "doctor says so when vpnbar is not inside Hammerspoon" {
  "${SCRIPT}" link
  loads_it
  export STUB_HS_ANSWER="none"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"not running inside Hammerspoon"* ]]
}

@test "link prefers Homebrew's stable opt path over the Cellar" {
  # brew --prefix answers with opt/, which survives an upgrade; the Cellar path
  # carries the version and would leave a dangling link behind.
  mkdir -p "${TMP}/opt/vpnbar/libexec/VpnBar.spoon"
  cat >"${STUB}/brew" <<EOF
#!/usr/bin/env bash
printf '%s\n' "${TMP}/opt/vpnbar"
EOF
  chmod +x "${STUB}/brew"
  run "${SCRIPT}" link
  [ "${status}" -eq 0 ]
  [ "$(readlink "${HOME}/.hammerspoon/Spoons/VpnBar.spoon")" = "${TMP}/opt/vpnbar/libexec/VpnBar.spoon" ]
}

@test "link falls back to the checkout when brew knows nothing" {
  cat >"${STUB}/brew" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "${STUB}/brew"
  run "${SCRIPT}" link
  [ "${status}" -eq 0 ]
  [[ "$(readlink "${HOME}/.hammerspoon/Spoons/VpnBar.spoon")" == *"/VpnBar.spoon" ]]
}

@test "doctor tells a dangling link apart from a missing one" {
  mkdir -p "${HOME}/.hammerspoon/Spoons"
  ln -sfn "${TMP}/gone/VpnBar.spoon" "${HOME}/.hammerspoon/Spoons/VpnBar.spoon"
  loads_it
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"points at nothing"* ]]
}

# ---------------------------------------------------------------- starting it

@test "start asks Hammerspoon to start the Spoon" {
  export STUB_HS_ANSWER="started"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"started"* ]]
}

@test "start says so rather than starting a second one" {
  export STUB_HS_ANSWER="already running"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"already running"* ]]
}

@test "start fails loudly when the Spoon will not load" {
  export STUB_HS_ANSWER="FAIL could not load the Spoon: nope"
  run "${SCRIPT}" start
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"could not load the Spoon"* ]]
  [[ "${output}" != *"FAIL "* ]]
}

@test "start opens Hammerspoon when it is not running" {
  export STUB_PGREP_EXIT=1
  export OPENED="${TMP}/opened"
  # Silent, so "does the command line answer" is a no and the process has to be
  # started. A talking stub would mean Hammerspoon was already up.
  export VPNBAR_HS="${TMP}/quiet-hs"
  printf '#!/usr/bin/env bash\nexit 0\n' >"${TMP}/quiet-hs"
  chmod +x "${TMP}/quiet-hs"
  cat >"${STUB}/open" <<'SH'
#!/usr/bin/env bash
echo "opened $*" >>"${OPENED}"
SH
  chmod +x "${STUB}/open"
  # pgrep never succeeds, so this gives up rather than hanging forever.
  cat >"${STUB}/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  chmod +x "${STUB}/sleep"
  run "${SCRIPT}" start
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"did not come up"* ]]
  [[ "$(cat "${OPENED}")" == *"Hammerspoon.app"* ]]
}

@test "stop says so when there is nothing to stop" {
  export STUB_HS_ANSWER="not running"
  run "${SCRIPT}" stop
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"not running"* ]]
}

@test "the doctor points at start, not at a reload" {
  export STUB_HS_ANSWER="none"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"vpnbar start"* ]]
}

# ------------------------------------------------- a copy is not a link

@test "link replaces a real directory instead of linking inside it" {
  mkdir -p "${HOME}/.hammerspoon/Spoons/VpnBar.spoon/vpnbar"
  echo stale >"${HOME}/.hammerspoon/Spoons/VpnBar.spoon/init.lua"
  run "${SCRIPT}" link
  [ "${status}" -eq 0 ]
  [ -L "${HOME}/.hammerspoon/Spoons/VpnBar.spoon" ]
  [ ! -e "${HOME}/.hammerspoon/Spoons/VpnBar.spoon/VpnBar.spoon" ]
  [[ "${output}" == *"replacing the copy"* ]]
}

@test "the doctor tells a copy apart from a link" {
  mkdir -p "${HOME}/.hammerspoon/Spoons/VpnBar.spoon"
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"a copy, not a link"* ]]
}

@test "unlink removes a copy, which -f alone could not" {
  mkdir -p "${HOME}/.hammerspoon/Spoons/VpnBar.spoon/vpnbar"
  run "${SCRIPT}" unlink
  [ "${status}" -eq 0 ]
  [ ! -e "${HOME}/.hammerspoon/Spoons/VpnBar.spoon" ]
}

# --------------------------------------------------------- something to click

@test "app writes a bundle that launches start" {
  run "${SCRIPT}" app
  [ "${status}" -eq 0 ]
  [ -x "${VPNBAR_APP_DIR}/vpnbar.app/Contents/MacOS/vpnbar" ]
  [ -f "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Info.plist" ]
  [[ "$(cat "${VPNBAR_APP_DIR}/vpnbar.app/Contents/MacOS/vpnbar")" == *" start"* ]]
}

# The Finder launches a bundle from a working directory of its own choosing, so
# a relative path is an app that works from the checkout and nowhere else.
@test "the launcher holds an absolute path" {
  cd "${BATS_TEST_DIRNAME}/.." && run ./scripts/vpnbar app
  [ "${status}" -eq 0 ]
  local launcher="${VPNBAR_APP_DIR}/vpnbar.app/Contents/MacOS/vpnbar"
  [[ "$(grep exec "${launcher}")" == *'exec "/'* ]]
  [[ "$(grep exec "${launcher}")" != *'"./'* ]]
}

@test "the bundle stays out of the Dock, being a launcher" {
  run "${SCRIPT}" app
  [[ "$(cat "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Info.plist")" == *"LSUIElement"* ]]
}

# plutil is macOS only and CI is Linux. plistlib parses the file rather than
# linting it, which is the stronger check anyway.
@test "the plist is well formed" {
  run "${SCRIPT}" app
  run python3 -c "import plistlib,sys; d=plistlib.load(open(sys.argv[1],'rb')); sys.exit(0 if d['CFBundleExecutable']=='vpnbar' else 1)" \
    "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Info.plist"
  [ "${status}" -eq 0 ]
}

# The launcher used to carry the generic application icon, because the bundle
# had no `Resources` and the plist no `CFBundleIconFile`.
@test "the launcher carries the mark when one could be drawn" {
  STUB_HS_RENDERS=1 run "${SCRIPT}" app
  [ "${status}" -eq 0 ]
  [ -f "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Resources/vpnbar.icns" ]
  run python3 -c "import plistlib,sys; d=plistlib.load(open(sys.argv[1],'rb')); sys.exit(0 if d.get('CFBundleIconFile')=='vpnbar' else 1)" \
    "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Info.plist"
  [ "${status}" -eq 0 ]
}

@test "the launcher still works when no icon could be drawn" {
  # `vpnbar app` has to work on a machine where Hammerspoon is not up yet, and
  # a plist naming an icon that is not there is worse than one naming none.
  #
  # Run after one that succeeded, so the stale icon from it is there to be
  # cleared: left behind, the bundle would carry the old mark for ever while the
  # plist said nothing about it.
  STUB_HS_RENDERS=1 "${SCRIPT}" app
  [ -f "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Resources/vpnbar.icns" ]
  export STUB_HS_ANSWER=""
  run "${SCRIPT}" app
  [ "${status}" -eq 0 ]
  [ -x "${VPNBAR_APP_DIR}/vpnbar.app/Contents/MacOS/vpnbar" ]
  [ ! -f "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Resources/vpnbar.icns" ]
  [[ "${output}" == *"No icon"* ]]
  run python3 -c "import plistlib,sys; d=plistlib.load(open(sys.argv[1],'rb')); sys.exit(1 if 'CFBundleIconFile' in d else 0)" \
    "${VPNBAR_APP_DIR}/vpnbar.app/Contents/Info.plist"
  [ "${status}" -eq 0 ]
}

@test "app is idempotent" {
  "${SCRIPT}" app
  run "${SCRIPT}" app
  [ "${status}" -eq 0 ]
  [ -x "${VPNBAR_APP_DIR}/vpnbar.app/Contents/MacOS/vpnbar" ]
}

@test "unlink takes the bundle away as well" {
  "${SCRIPT}" link
  "${SCRIPT}" app
  run "${SCRIPT}" unlink
  [ "${status}" -eq 0 ]
  [ ! -e "${VPNBAR_APP_DIR}/vpnbar.app" ]
}

@test "link points at the app command" {
  run "${SCRIPT}" link
  [[ "${output}" == *"app"* ]]
}

# ------------------------------------------- a GUI launch has almost no PATH

# The bug this guards: a double-clicked bundle gets
# PATH=/usr/bin:/bin:/usr/sbin:/sbin, so an `hs` that is only reachable through
# PATH is not reachable at all. Rather than rebuilding that PATH here — which
# decides what bash and env the test host has, and CI is not macOS — the stub is
# taken off PATH entirely. Nothing but the bundle can answer, so a lookup that
# consulted only PATH fails this.
@test "start finds hs inside the Hammerspoon bundle, not on PATH" {
  mkdir -p "${VPNBAR_HAMMERSPOON_APP}/Contents/Frameworks/hs"
  cat >"${VPNBAR_HAMMERSPOON_APP}/Contents/Frameworks/hs/hs" <<'SH'
#!/usr/bin/env bash
echo "started from the bundle"
SH
  chmod +x "${VPNBAR_HAMMERSPOON_APP}/Contents/Frameworks/hs/hs"
  rm -f "${STUB}/hs"
  unset VPNBAR_HS
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"started from the bundle"* ]]
}

@test "start fails when Hammerspoon's command line is nowhere" {
  export VPNBAR_HS="${TMP}/no-such-hs"
  run "${SCRIPT}" start
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"hs.ipc.cliInstall()"* ]]
}

@test "a FAIL answer is an error, not a success with a message" {
  export STUB_HS_ANSWER="FAIL start did not take"
  run "${SCRIPT}" start
  [ "${status}" -eq 1 ]
  [[ "${output}" != *"no answer"* ]]
}

# ------------------------------------------------ the two review findings

# /opt/homebrew/bin/vpnbar points into the Cellar at a path carrying the
# version. Following it bakes that version into the launcher, and the next
# brew upgrade removes the keg and leaves an app pointing at nothing.
@test "the launcher keeps the stable path, not the versioned one it resolves to" {
  mkdir -p "${TMP}/Cellar/vpnbar/HEAD-abc123/bin" "${TMP}/opt/bin"
  cp "${SCRIPT}" "${TMP}/Cellar/vpnbar/HEAD-abc123/bin/vpnbar"
  ln -s "${TMP}/Cellar/vpnbar/HEAD-abc123/bin/vpnbar" "${TMP}/opt/bin/vpnbar"
  run "${TMP}/opt/bin/vpnbar" app
  [ "${status}" -eq 0 ]
  local launcher="${VPNBAR_APP_DIR}/vpnbar.app/Contents/MacOS/vpnbar"
  [[ "$(cat "${launcher}")" == *"${TMP}/opt/bin/vpnbar"* ]]
  [[ "$(cat "${launcher}")" != *"Cellar"* ]]
}

# The process is in the table before ipc is listening, so waiting on pgrep
# alone returns early and the first real request comes back empty.
@test "stop says Hammerspoon did not answer when its command line fails" {
  # Under pipefail a failing hs used to end the script at the assignment, so a
  # bare `vpnbar stop` exited without a word.
  export VPNBAR_HS="${TMP}/failing-hs"
  printf '#!/usr/bin/env bash\nexit 3\n' >"${TMP}/failing-hs"
  chmod +x "${TMP}/failing-hs"
  run "${SCRIPT}" stop
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"no answer from Hammerspoon"* ]]
}

@test "start waits for the command line, not just for the process" {
  export STUB_PGREP_EXIT=0
  export VPNBAR_HS="${TMP}/quiet-hs"
  cat >"${TMP}/quiet-hs" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  chmod +x "${TMP}/quiet-hs"
  cat >"${STUB}/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  chmod +x "${STUB}/sleep"
  run "${SCRIPT}" start
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"did not come up"* ]]
  [[ "${output}" == *"cliInstall"* ]]
}

@test "start goes ahead when the command line answers straight away" {
  export STUB_HS_ANSWER="started"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"started"* ]]
  [[ "${output}" != *"starting Hammerspoon"* ]]
}

# ---------------------------------------------------------------- cycles

# An unbounded loop in a helper. Not reachable through the front door — the only
# caller passes ${BASH_SOURCE[0]}, and a cyclic path cannot be executed at all,
# because the kernel answers ELOOP before the script runs. Bounded anyway: the
# Lua half is depth-limited for exactly this reason, and a loop with no ceiling
# is not a thing to leave in a command somebody types.
#
# The function is lifted out rather than sourced: the script dispatches on its
# arguments at the bottom, so sourcing it runs that instead.
@test "a symlink cycle is given up on rather than followed forever" {
  ln -s "${TMP}/b" "${TMP}/a"
  ln -s "${TMP}/a" "${TMP}/b"
  sed -n '/^resolve_symlinks()/,/^}/p' "${SCRIPT}" >"${TMP}/fn.sh"
  echo "resolve_symlinks '${TMP}/a'" >>"${TMP}/fn.sh"
  run timeout 10 bash "${TMP}/fn.sh"
  [ "${status}" -ne 124 ]
  [[ "${output}" == *"too many symlinks"* ]]
}

# ------------------------------------------ start loads the installed code

# hs.loadSpoon returns whatever is already in spoon.VpnBar and require returns
# whatever is already in package.loaded, so a start after brew upgrade ran the
# code from before the upgrade. Every time.
@test "start drops the cached modules before loading the Spoon" {
  export STUB_HS_ANSWER="started"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  grep -qF 'package.loaded[name] = nil' "${STUB_HS_CALLS}"
  grep -qF 'spoon.VpnBar = nil' "${STUB_HS_CALLS}"
}

@test "the eviction comes before loadSpoon, and after the running check" {
  export STUB_HS_ANSWER="started"
  run "${SCRIPT}" start
  local script running evict load
  script="$(cat "${STUB_HS_CALLS}")"
  running="$(printf '%s' "${script}" | grep -n 'already running' | head -1 | cut -d: -f1)"
  evict="$(printf '%s' "${script}" | grep -n 'spoon.VpnBar = nil' | head -1 | cut -d: -f1)"
  load="$(printf '%s' "${script}" | grep -n 'hs.loadSpoon' | head -1 | cut -d: -f1)"
  [ "${running}" -lt "${evict}" ]
  [ "${evict}" -lt "${load}" ]
}

# Two caches, two spellings: the Spoon itself is required as "VpnBar", the
# modules under it as "vpnbar.*". Dropping only the lowercase ones would keep
# the old init.lua with fresh modules underneath it, which is what the first
# version of this did.
@test "the eviction covers the Spoon's own entry as well as its modules" {
  export STUB_HS_ANSWER="started"
  run "${SCRIPT}" start
  grep -qF 'name == "VpnBar"' "${STUB_HS_CALLS}"
  grep -qF 'name == "vpnbar" or name:sub(1, 7) == "vpnbar."' "${STUB_HS_CALLS}"
}

# ------------------------------------------ when loading in place fails

# Loading in place can fail after the old modules are already gone, which leaves
# nothing running. The fallback is the proven way in: a full reload, then a
# check that vpnbar actually came back.
@test "start falls back to reloading Hammerspoon when the Spoon will not load in place" {
  printf '#!/usr/bin/env bash\nexit 0\n' >"${STUB}/sleep"; chmod +x "${STUB}/sleep"
  export STUB_HS_ANSWER_FILE="${TMP}/answers"
  printf '%s\n' \
    "up" \
    "FAIL could not load the Spoon: ipc port is no longer valid (early)" \
    "" \
    "up" \
    "true" \
    >"${STUB_HS_ANSWER_FILE}"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"would not load in place"* ]]
  [[ "${output}" == *"started, by reloading Hammerspoon"* ]]
  grep -qF 'hs.reload' "${STUB_HS_CALLS}"
}

# One wall-clock deadline for the whole fallback. With the budget set to two
# seconds and a Hammerspoon that never says vpnbar is running, this has to
# give up in about that long — not after thirty loops of bounded probes.
@test "the fallback gives up at its deadline when vpnbar does not come back" {
  printf '#!/usr/bin/env bash\nexit 0\n' >"${STUB}/sleep"; chmod +x "${STUB}/sleep"
  export VPNBAR_RELOAD_BUDGET=2
  export STUB_HS_ANSWER_FILE="${TMP}/answers"
  { printf '%s\n' "up" "FAIL could not load the Spoon: boom" ""; for _ in $(seq 1 400); do printf '%s\n' "up" "false"; done; } >"${STUB_HS_ANSWER_FILE}"
  local before after
  before=$(date +%s)
  run "${SCRIPT}" start
  after=$(date +%s)
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"did not come back within 2 seconds"* ]]
  [ $((after - before)) -le 6 ]
}

@test "the fallback bounds the reload request itself" {
  printf '#!/usr/bin/env bash\nexit 0\n' >"${STUB}/sleep"; chmod +x "${STUB}/sleep"
  export STUB_HS_ANSWER_FILE="${TMP}/answers"
  printf '%s\n' "up" "FAIL could not load the Spoon: boom" "" "up" "true" >"${STUB_HS_ANSWER_FILE}"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  # The stub records every call in order, one per line — except the start
  # script, which is many lines. So: exactly one reload, worded exactly so,
  # and after the in-place attempt.
  [ "$(grep -c 'hs.reload' "${STUB_HS_CALLS}")" -eq 1 ]
  grep -qxF -- '-A -c hs.timer.doAfter(0.5, hs.reload)' "${STUB_HS_CALLS}"
  local attempt reload
  attempt="$(grep -n 'already running' "${STUB_HS_CALLS}" | head -1 | cut -d: -f1)"
  reload="$(grep -n 'hs.reload' "${STUB_HS_CALLS}" | head -1 | cut -d: -f1)"
  [ "${attempt}" -lt "${reload}" ]
}

@test "a start that loads in place never reloads Hammerspoon" {
  export STUB_HS_ANSWER="started"
  run "${SCRIPT}" start
  [ "${status}" -eq 0 ]
  ! grep -qF 'hs.reload' "${STUB_HS_CALLS}"
}

# ----------------------------------------------- a silent Hammerspoon is a fail

# "cannot ask Hammerspoon" was a note, and the doctor went on to say "Nothing
# to fix" through a stretch in which Hammerspoon answered nothing at all.
@test "the doctor fails rather than guesses when Hammerspoon does not answer" {
  loads_it
  "${SCRIPT}" link >/dev/null
  export STUB_HS_ANSWER=""
  run "${SCRIPT}" doctor
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"did not answer"* ]]
  [[ "${output}" != *"Nothing to fix"* ]]
}

# -------------------------------------------------------------------- clean
#
# What a VPN leaves behind when it dies badly: routes pointing at an interface
# that is down. The machine looks connected and reaches nothing, and the first
# time this happened only a reboot cleared it.

# One tunnel that is down, one that is up, and a route on each.
stub_one_dead_tunnel() {
  {
    printf '%s\n' 'utun4: flags=8050<POINTOPOINT,RUNNING,MULTICAST> mtu 1380'
    printf '%s\n' 'utun1: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1380'
  } >>"${NET_IFCONFIG}"
  {
    printf '%s\n' 'inet 10                 198.51.100.225     UGSc                utun4'
    printf '%s\n' 'inet 203.0.113.29       198.51.100.225     UGHS                utun4'
    printf '%s\n' 'inet 192.168.1.0/24     link#12            UCS                 utun4'
    printf '%s\n' 'inet 172.16.0.0         10.9.9.9           UGSc                utun1'
    printf '%s\n' 'inet default            192.168.1.1        UGScg               en0'
  } >>"${NET_ROUTES}"
}

@test "clean says so when nothing was left behind" {
  run "${SCRIPT}" clean
  [ "$status" -eq 0 ]
  [[ "$output" == *"No routes point at a tunnel that is down."* ]]
}

@test "clean lists only the routes on the tunnel that is down" {
  stub_one_dead_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s)"* ]]
  [[ "$output" == *"203.0.113.29"* ]]
  # The live tunnel's route and the default route on en0 are nobody's business
  # here: a route table is the one place where a wrong delete looks exactly
  # like the cable being pulled out.
  [[ "$output" != *"172.16.0.0"* ]]
  [[ "$output" != *"192.168.1.1"* ]]
}

@test "clean counts a tunnel that ifconfig no longer lists as down" {
  # The Spoon reads it that way (routes.isDown). This read only the tunnels that
  # lacked UP, found nothing for a destroyed one, and the menu then logged the
  # routes it had offered to clean as removed.
  printf '%s\n' 'inet 10                 198.51.100.225     UGSc                utun9' >>"${NET_ROUTES}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"route -n delete -inet -net 10 198.51.100.225"* ]]
}

@test "clean counts a tunnel that is up but not running as down" {
  printf '%s\n' 'utun5: flags=8011<UP,POINTOPOINT,MULTICAST> mtu 1380' >>"${NET_IFCONFIG}"
  printf '%s\n' 'inet 10                 198.51.100.225     UGSc                utun5' >>"${NET_ROUTES}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"route -n delete -inet -net 10 198.51.100.225"* ]]
}

@test "clean takes no route for stranded when ifconfig answers nothing" {
  # With no listing every tunnel would read as down, and the next step deletes.
  stub_one_dead_tunnel
  : >"${NET_IFCONFIG}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No routes point at a tunnel that is down."* ]]
}

@test "clean keeps the routes of a tunnel that came up after the list was read" {
  stub_one_dead_tunnel
  export NET_IFCONFIG_LATER="${TMP}/ifconfig-later"
  {
    printf '%s\n' 'utun4: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1380'
    printf '%s\n' 'utun1: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1380'
  } >"${NET_IFCONFIG_LATER}"
  run "${SCRIPT}" clean --stranded --yes
  [[ "$output" == *"3 route(s) point at a tunnel that is down"* ]]
  [[ "$output" == *"its tunnel is up now"* ]]
  ! grep -q delete "${NET_ROUTE_CALLS}"
}

@test "clean keeps every route when ifconfig stops answering before the delete" {
  stub_one_dead_tunnel
  export NET_IFCONFIG_LATER="${TMP}/ifconfig-later"
  : >"${NET_IFCONFIG_LATER}"
  run "${SCRIPT}" clean --stranded --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"ifconfig gave no answer"* ]]
  [[ "$output" != *"The route table is clean."* ]]
  ! grep -q delete "${NET_ROUTE_CALLS}"
}

@test "clean --stranded stops after the routes of tunnels that are down" {
  # The menu's dialog runs this as root and asked about nothing else.
  stub_one_dead_tunnel
  run "${SCRIPT}" clean --stranded --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"route -n delete -inet -net 10 198.51.100.225"* ]]
  [[ "$output" != *"resolver"* ]]
  [[ "$output" != *"private address space"* ]]
  run "${SCRIPT}" clean --nonsense
  [ "$status" -eq 2 ]
  [[ "$output" == *"--stranded"* ]]
}

@test "clean tells a host route from a net route, and a link gateway from an address" {
  stub_one_dead_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"route -n delete -inet -net 10 198.51.100.225"* ]]
  [[ "$output" == *"route -n delete -inet -host 203.0.113.29 198.51.100.225"* ]]
  [[ "$output" == *"route -n delete -inet -net 192.168.1.0/24 -interface utun4"* ]]
}

@test "clean deletes nothing on a dry run" {
  stub_one_dead_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "clean deletes them when it is told to, and says the table is clean" {
  stub_one_dead_tunnel
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  [ "$(grep -c delete "${NET_ROUTE_CALLS}")" -eq 3 ]
  [[ "$output" == *"The route table is clean."* ]]
  # The two that were never in scope are still there.
  grep -q "172.16.0.0" "${NET_ROUTES}"
  grep -q "default" "${NET_ROUTES}"
}

@test "clean reports a route the command refused rather than claiming it went" {
  stub_one_dead_tunnel
  STUB_ROUTE_EXIT=1 run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"kept"* ]]
  [[ "$output" == *"still there"* ]]
}

# Scoped rows, flagged `I`, on the tunnel that is down, in both families: a
# `default` as every tunnel on this machine has in the IPv6 table, and
# the link-local and multicast rows beside it. They serve only what is already
# bound to the interface.
stub_scoped_rows_on_the_dead_tunnel() {
  stub_one_dead_tunnel
  {
    printf '%s\n' 'inet default            link#22            UCSIg               utun4'
    printf '%s\n' 'inet 224.0.0/4          link#22            UmCSI               utun4'
    printf '%s\n' 'inet6 default           fe80::%utun4       UGcIg               utun4'
    printf '%s\n' 'inet6 fe80::%utun4/64   fe80::1234%utun4   UcI                 utun4'
    printf '%s\n' 'inet6 ff00::/8          fe80::1234%utun4   UmCI                utun4'
    printf '%s\n' 'inet6 default           fe80::1%en0        UGcg                en0'
  } >>"${NET_ROUTES}"
}

@test "clean writes no delete for a scoped route of a tunnel that is down" {
  # A delete that names no scope cannot mean a scoped row. It is looked up by
  # destination, and for `default` that finds the route the machine is still
  # working on. So the whole of what it would run is written out here.
  stub_scoped_rows_on_the_dead_tunnel
  run "${SCRIPT}" clean --stranded --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) point at a tunnel that is down"* ]]
  local commands
  commands="$(printf '%s\n' "$output" | grep 'sudo route' | sed 's/ *$//')"
  [ "${commands}" = "$(printf '%s\n' \
    '  sudo route -n delete -inet -net 10 198.51.100.225' \
    '  sudo route -n delete -inet -host 203.0.113.29 198.51.100.225' \
    '  sudo route -n delete -inet -net 192.168.1.0/24 -interface utun4')" ]
  [[ "$output" != *"default"* ]]
  [[ "$output" != *"224.0.0/4"* ]]
  [[ "$output" != *"inet6"* ]]
}

@test "clean keeps the machine's default routes when the dead tunnel has scoped ones" {
  stub_scoped_rows_on_the_dead_tunnel
  run "${SCRIPT}" clean --stranded --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"The route table is clean."* ]]
  # Every call that changed the table, argument for argument.
  [ "$(cat "${NET_ROUTE_CALLS}")" = "$(printf '%s\n' \
    '-n delete -inet -net 10 198.51.100.225' \
    '-n delete -inet -host 203.0.113.29 198.51.100.225' \
    '-n delete -inet -net 192.168.1.0/24 -interface utun4')" ]
  # The route stub deletes by destination and asks nothing about the gateway,
  # which is what a delete without a scope does. A `default` handed to it
  # would have taken these two.
  grep -q '^inet default .* en0$' "${NET_ROUTES}"
  grep -q '^inet6 default .* en0$' "${NET_ROUTES}"
}

@test "doctor does not count a scoped route as one left behind" {
  printf '%s\n' 'utun4: flags=8050<POINTOPOINT,RUNNING,MULTICAST> mtu 1380' >>"${NET_IFCONFIG}"
  printf '%s\n' 'inet6 default           fe80::%utun4       UGcIg               utun4' >>"${NET_ROUTES}"
  run "${SCRIPT}" doctor
  [[ "$output" == *"no routes left behind by a tunnel that is down"* ]]
}

@test "doctor fails on routes left behind and names the command" {
  stub_one_dead_tunnel
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"point at a tunnel that is down"* ]]
  [[ "$output" == *"vpnbar clean"* ]]
}

# The other way a route table stops working. The tunnel is up and the routes
# are real; what makes them wrong is that they cover the whole of private space,
# so the network the machine is physically on goes down the tunnel with it.
stub_one_greedy_tunnel() {
  {
    printf '%s\n' 'utun6: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1500'
  } >>"${NET_IFCONFIG}"
  {
    printf '%s\n' 'inet 10                 198.51.100.1       UGSc                utun6'
    printf '%s\n' 'inet 172.16/12          198.51.100.1       UGSc                utun6'
    printf '%s\n' 'inet 192.168.0/16       198.51.100.1       UGSc                utun6'
    printf '%s\n' 'inet 10.11.13.0/24      198.51.100.1       UGSc                utun6'
    printf '%s\n' 'inet 192.168.0/24       198.51.100.1       UGSc                utun6'
    printf '%s\n' 'inet default            192.168.1.1        UGScg               en0'
  } >>"${NET_ROUTES}"
}

@test "clean says so when no live tunnel has claimed the private space" {
  run "${SCRIPT}" clean
  [ "$status" -eq 0 ]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
}

@test "clean names the three aggregates and nothing narrower" {
  stub_one_greedy_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
  [[ "$output" == *"172.16/12"* ]]
  [[ "$output" == *"192.168.0/16"* ]]
  # The tunnel's own prefixes are what it is for, and a near miss on the
  # aggregate is not an aggregate.
  [[ "$output" != *"10.11.13.0/24"* ]]
  [[ "$output" != *"192.168.0/24"* ]]
}

@test "clean deletes nothing of a live tunnel's on a dry run" {
  stub_one_greedy_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"What it would run:"* ]]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "clean takes the private space back when it is told to" {
  stub_one_greedy_tunnel
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  [ "$(grep -c delete "${NET_ROUTE_CALLS}")" -eq 3 ]
  [[ "$output" == *"The private address space is local again."* ]]
  # What the tunnel is actually for stays.
  grep -q "10.11.13.0/24" "${NET_ROUTES}"
  grep -q "192.168.0/24" "${NET_ROUTES}"
  grep -q "default" "${NET_ROUTES}"
}

@test "clean reports an aggregate the route command refused" {
  stub_one_greedy_tunnel
  STUB_ROUTE_EXIT=1 run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"kept"* ]]
  [[ "$output" == *"still there"* ]]
}

@test "an aggregate on a tunnel that is down is a leftover, not a claim" {
  # The dead tunnel's fixture has `10` on it. It belongs to the other rule, and
  # counting it twice would offer the same delete from two places.
  stub_one_dead_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"point at a tunnel that is down"* ]]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
}

# An aggregate in the scoped form the route specs model, on a second tunnel
# that is up. It carries only what is bound to that tunnel.
stub_a_scoped_aggregate_on_another_tunnel() {
  printf '%s\n' 'utun9: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1500' >>"${NET_IFCONFIG}"
  printf '%s\n' 'inet 10                 10.11.12.13        UGScI               utun9' >>"${NET_ROUTES}"
}

@test "a scoped aggregate on a live tunnel is not a claim on the private space" {
  stub_a_scoped_aggregate_on_another_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
  [[ "$output" != *"route -n delete"* ]]
  # Nor is it a claim that is kept for a reach, which is the doctor's other
  # sentence about a tunnel that holds an aggregate.
  run "${SCRIPT}" doctor
  [[ "$output" == *"no live tunnel has claimed the private address space"* ]]
  [[ "$output" != *"utun9"* ]]
}

@test "clean takes the unscoped aggregates and writes no delete for a scoped one" {
  # The delete for the scoped `10` would name the same destination as the
  # first tunnel's and no scope, so it could only ever mean the first one's.
  stub_one_greedy_tunnel
  stub_a_scoped_aggregate_on_another_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
  local commands
  commands="$(printf '%s\n' "$output" | grep 'sudo route' | sed 's/ *$//')"
  [ "${commands}" = "$(printf '%s\n' \
    '  sudo route -n delete -inet -net 10 198.51.100.1' \
    '  sudo route -n delete -inet -net 172.16/12 198.51.100.1' \
    '  sudo route -n delete -inet -net 192.168.0/16 198.51.100.1')" ]
  [[ "$output" != *"utun9"* ]]
}

@test "doctor fails on the private space going into a live tunnel" {
  stub_one_greedy_tunnel
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"send the private address space into a live tunnel"* ]]
  [[ "$output" == *"vpnbar clean"* ]]
}

# A config whose GlobalProtect probe names an address behind the tunnel, as the
# menu writes it.
write_reach_config() {
  mkdir -p "${HOME}/.config/vpnbar"
  cat >"${HOME}/.config/vpnbar/profiles.json" <<'JSON'
{
  "profiles" : [
    {
      "id" : "globalprotect",
      "probe" : {
        "cidr" : "10.11.13.0\/24",
        "interface" : "utun",
        "reach" : "10.0.0.10"
      }
    }
  ]
}
JSON
}

# The greedy tunnel as GlobalProtect's: an address inside the probe's `cidr`.
give_utun6_the_probe_address() {
  printf '%s\n' '	inet 10.11.13.5 --> 10.11.13.5 netmask 0xffffffff' >>"${NET_IFCONFIG}"
}

@test "a tunnel that carries a named reach keeps its aggregates" {
  # GlobalProtect installs its routes once, at tunnel creation. Deleting its
  # `10` leaves it connected and carrying nothing until it reconnects (ADR 0049).
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  write_reach_config
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
  [ "$(grep -c delete "${NET_ROUTE_CALLS}")" -eq 0 ]
  run "${SCRIPT}" doctor
  # Not "nothing claimed it": the claim is there and kept, and the doctor
  # points at the way to keep a network at home out of it.
  [[ "$output" == *"the private address space goes into utun6, which carries a reach, so it stays"* ]]
  [[ "$output" == *"vpnbar local add"* ]]
  [[ "$output" != *"no live tunnel has claimed"* ]]
}

@test "another tunnel holding 10 is not spared by a reach it happens to carry" {
  # GlobalProtect down, an AWS session up with the aggregates: the reach leaves
  # by the AWS tunnel, whose own address is outside the probe's range.
  stub_one_greedy_tunnel
  printf '%s\n' '	inet 198.51.100.7 --> 198.51.100.7 netmask 0xffffffff' >>"${NET_IFCONFIG}"
  write_reach_config
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "a reach carried by another tunnel does not spare this one" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  write_reach_config
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.9|utun9' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "a reach that leaves by the network the machine is on spares nothing" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  write_reach_config
  printf '%s\n' '10.0.0.10|default||192.168.1.1|en0' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "a config without a reach spares nothing" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  mkdir -p "${HOME}/.config/vpnbar"
  printf '%s\n' '{"profiles":[{"id":"gp","probe":{"cidr":"10.11.13.0\/24","interface":"utun"}}]}' \
    >"${HOME}/.config/vpnbar/profiles.json"
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "a reach in a compact config with two connections is found" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  mkdir -p "${HOME}/.config/vpnbar"
  printf '%s\n' '{"profiles":[{"id":"aws"},{"id":"gp","probe":{"cidr":"10.11.13.0\/24","reach":"10.0.0.10"}}]}' \
    >"${HOME}/.config/vpnbar/profiles.json"
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
}

# The same config with the probe's range spelled another way. The Spoon reads
# all of these (`parse.inCidr`), and the menu writes the slash escaped.
write_reach_config_with() {
  mkdir -p "${HOME}/.config/vpnbar"
  printf '{"profiles":[{"id":"gp","probe":{"cidr":"%s","interface":"utun","reach":"10.0.0.10"}}]}\n' "$1" \
    >"${HOME}/.config/vpnbar/profiles.json"
}

@test "a probe range that is one address spares the tunnel that holds it" {
  # One address alone is a /32, the docs say so. Read as no range at all, the
  # named tunnel lost the aggregates GlobalProtect installs only once.
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  write_reach_config_with '10.11.13.5'
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
  [[ "$output" != *"route -n delete"* ]]
}

@test "a probe range that is one address spares no tunnel that holds another" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  write_reach_config_with '10.11.13.9'
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "blanks round the slash of a probe range change nothing" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  write_reach_config_with ' 10.11.13.0 \/ 24 '
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No live tunnel has claimed the private address space."* ]]
  # A range the tunnel is not in. The slash used to stand alone in the list,
  # as a range of its own that every address is in.
  write_reach_config_with '10.9.9.0 \/ 24'
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "a probe range that is not one spares nothing" {
  # What the Spoon refuses is no range here either: a length past 32, a
  # length that is no number, an address that is not one.
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  printf '%s\n' '10.0.0.10|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  local bad
  for bad in '10.11.13.0\/33' '10.11.13.0\/' '10.11.13\/24' '10.11 .13.0\/24'; do
    write_reach_config_with "${bad}"
    run "${SCRIPT}" clean --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
  done
}

@test "a reach that is not an address is never handed to route" {
  stub_one_greedy_tunnel
  give_utun6_the_probe_address
  mkdir -p "${HOME}/.config/vpnbar"
  printf '%s\n' '{"profiles":[{"id":"gp","probe":{"cidr":"10.11.13.0\/24","reach":"vpn.example.invalid"}}]}' \
    >"${HOME}/.config/vpnbar/profiles.json"
  printf '%s\n' 'vpn.example.invalid|10.0.0.0|255.0.0.0|198.51.100.1|utun6' >"${NET_ROUTE_GET}"
  run "${SCRIPT}" clean --dry-run
  [[ "$output" == *"3 route(s) send the private address space into a live tunnel"* ]]
}

@test "doctor is quiet when no tunnel has claimed the private space" {
  run "${SCRIPT}" doctor
  [[ "$output" == *"no live tunnel has claimed the private address space"* ]]
}

# The resolvers a client puts inside the aggregate it claimed. Deleting the
# aggregate takes the way to them with it, so every name stops resolving, which
# is worse than the fault being fixed.
#
#   10.11.12.5   reached through the `10` aggregate      -> pinned
#   192.168.0.9  reached through `192.168.0/16`          -> pinned
#   10.11.13.9   inside the tunnel's own 10.11.13.0/24   -> left alone
#   192.168.1.1  on the LAN                              -> left alone
#
# The narrow route in the fixture is a `/24` so that it covers 10.11.13.9 and
# nothing else. A `/23` there would cover the two resolvers above as well, and
# the kernel could then never answer them with the aggregate: the fixture would
# describe a routing state that cannot happen.
stub_resolvers_behind_it() {
  {
    printf '%s\n' 'resolver #1'
    printf '%s\n' '  nameserver[0] : 10.11.12.5'
    printf '%s\n' '  nameserver[1] : 192.168.0.9'
    printf '%s\n' '  nameserver[2] : 10.11.13.9'
    printf '%s\n' '  nameserver[3] : 192.168.1.1'
  } >"${NET_SCUTIL_DNS}"
  {
    printf '%s\n' '10.11.12.5|10.0.0.0|255.0.0.0|198.51.100.1|utun6'
    printf '%s\n' '192.168.0.9|192.168.0.0|255.255.0.0|198.51.100.1|utun6'
    printf '%s\n' '10.11.13.9|10.11.13.0|255.255.255.0|198.51.100.1|utun6'
    printf '%s\n' '192.168.1.1|192.168.1.0|255.255.255.0|192.168.1.1|en0'
  } >"${NET_ROUTE_GET}"
  export NET_DNS_ALIVE="10.11.12.5 192.168.0.9"
}

@test "clean names the resolvers that are reached through an aggregate" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"10.11.12.5"* ]]
  [[ "$output" == *"192.168.0.9"* ]]
  [[ "$output" == *"sudo route -n add -inet -host 10.11.12.5 198.51.100.1"* ]]
}

@test "doctor is not fooled by dig printing its failure on stdout" {
  # Measured: `dig +short` against a resolver that has stopped answering exits
  # 9 and puts `;; connection timed out` on stdout. Read as output alone, that
  # is a resolved name.
  export NET_NAME_RESOLVES=""
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"no name could be looked up"* ]]
  [[ "$output" != *"connection timed out"* ]]
}

@test "doctor does not take an answer from a lookup that failed" {
  # The policy, separate from the measured case above: a non-zero dig is not an
  # answer, whatever it printed. Nothing is claimed here about when the real
  # command does that; the rule is that the status decides.
  export NET_NAME_RESOLVES_STATUS=9
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"no name could be looked up"* ]]
}

@test "clean leaves a resolver the tunnel covers narrowly, and one on the LAN" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" != *"10.11.13.9"* ]]
  [[ "$output" != *"192.168.1.1 198.51.100.1"* ]]
}

@test "clean pins every resolver before it deletes anything" {
  # The order is the whole point. A delete that lands first opens a window in
  # which no name resolves, which is what happened by hand on 16.10.2026.
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  [ "$(grep -c -- "-host" "${NET_ROUTE_CALLS}")" -eq 2 ]
  [ "$(grep -c delete "${NET_ROUTE_CALLS}")" -eq 3 ]
  local firstDelete lastAdd
  firstDelete="$(grep -n delete "${NET_ROUTE_CALLS}" | head -1 | cut -d: -f1)"
  lastAdd="$(grep -n -- "-host" "${NET_ROUTE_CALLS}" | tail -1 | cut -d: -f1)"
  [ "${lastAdd}" -lt "${firstDelete}" ]
}

# A second tunnel that claimed `10` as well, with a gateway of its own and a
# resolver behind it. Which gateway a resolver is pinned to has to come from the
# tunnel that resolver is actually using.
stub_a_second_greedy_tunnel() {
  {
    printf '%s\n' 'utun7: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1400'
  } >>"${NET_IFCONFIG}"
  printf '%s\n' 'inet 10                 203.0.113.1        UGSc                utun7' >>"${NET_ROUTES}"
  printf '%s\n' '  nameserver[4] : 10.11.12.6' >>"${NET_SCUTIL_DNS}"
  printf '%s\n' '10.11.12.6|10.0.0.0|255.0.0.0|203.0.113.1|utun7' >>"${NET_ROUTE_GET}"
  export NET_DNS_ALIVE="10.11.12.5 192.168.0.9 10.11.12.6"
}

# A narrower route on the same tunnel whose network address is the aggregate's.
# `route -n get` answers `destination: 10.0.0.0` for either of them, so the
# network alone cannot tell them apart; the mask can, and the narrower route is
# the one that would have kept this resolver.
stub_a_narrower_route_on_the_same_network() {
  printf '%s\n' 'inet 10.0.0.0/24        198.51.100.1       UGSc                utun6' >>"${NET_ROUTES}"
  printf '%s\n' '  nameserver[5] : 10.0.0.7' >>"${NET_SCUTIL_DNS}"
  printf '%s\n' '10.0.0.7|10.0.0.0|255.255.255.0|198.51.100.1|utun6' >>"${NET_ROUTE_GET}"
}

@test "clean leaves a resolver whose own route only looks like the aggregate" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  stub_a_narrower_route_on_the_same_network
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" != *"10.0.0.7"* ]]
  [[ "$output" == *"10.11.12.5"* ]]
}

# An aggregate the client installed as an interface route, which is the form
# that has no gateway at all. `route -n get` prints no `gateway:` line for an
# address it covers, and a resolver behind it used to be skipped in silence.
stub_an_interface_route_aggregate() {
  {
    printf '%s\n' 'utun8: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1300'
  } >>"${NET_IFCONFIG}"
  printf '%s\n' 'inet 172.16/12          link#22            UCS                 utun8' >>"${NET_ROUTES}"
  printf '%s\n' '  nameserver[6] : 172.16.0.9' >>"${NET_SCUTIL_DNS}"
  printf '%s\n' '172.16.0.9|172.16.0.0|255.240.0.0||utun8' >>"${NET_ROUTE_GET}"
  export NET_DNS_ALIVE="10.11.12.5 192.168.0.9 172.16.0.9"
}

@test "clean pins a resolver behind an aggregate that has no gateway" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  stub_an_interface_route_aggregate
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"sudo route -n add -inet -host 172.16.0.9 -interface utun8"* ]]
}

@test "clean adds that host route by interface and keeps going" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  stub_an_interface_route_aggregate
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  [ "$(grep -c -- "add -inet -host 172.16.0.9 -interface utun8" "${NET_ROUTE_CALLS}")" -eq 1 ]
  [[ "$output" == *"every pinned resolver still answers"* ]]
}

@test "clean pins a resolver to the tunnel it is actually using" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  stub_a_second_greedy_tunnel
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"sudo route -n add -inet -host 10.11.12.6 203.0.113.1"* ]]
  [[ "$output" == *"sudo route -n add -inet -host 10.11.12.5 198.51.100.1"* ]]
}

@test "clean says the resolvers still answer once the aggregates are gone" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"every pinned resolver still answers"* ]]
}

@test "clean fails when no resolver answers after the aggregates are gone" {
  # A host route that exists and a resolver that answers are two claims, and
  # the second is the one somebody notices.
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  export NET_DNS_ALIVE=""
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"no answer from: 10.11.12.5 192.168.0.9"* ]]
}

@test "clean names the one pinned resolver that went silent" {
  # One neighbour answering is enough for "is this service there" and not for
  # this: every pinned resolver is asked on its own.
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  export NET_DNS_ALIVE="10.11.12.5"
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"no answer from: 192.168.0.9"* ]]
  [[ "$output" != *"every pinned resolver still answers"* ]]
}

@test "clean prints the restore command each silent resolver actually needs" {
  # The two forms are not interchangeable. An aggregate installed as an
  # interface route has no gateway to pass, and a hint naming one is a command
  # that fails or picks some other next hop.
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  stub_an_interface_route_aggregate
  export NET_DNS_ALIVE=""
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"add -inet -host 172.16.0.9 -interface utun8"* ]]
  [[ "$output" == *"add -inet -host 10.11.12.5 198.51.100.1"* ]]
  [[ "$output" != *"<gateway>"* ]]
}

@test "clean deletes nothing when a resolver could not be pinned" {
  # The aggregate is that resolver's only route. Leaving the local network
  # broken is the lesser of the two faults.
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  STUB_ROUTE_EXIT=1 run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Nothing was deleted."* ]]
  [ "$(grep -c delete "${NET_ROUTE_CALLS}")" -eq 0 ]
}

@test "clean reports a host route the route command refused" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  STUB_ROUTE_EXIT=1 run "${SCRIPT}" clean --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"lost"* ]]
}

@test "doctor says how many resolvers would go with the aggregates" {
  stub_one_greedy_tunnel
  stub_resolvers_behind_it
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 resolver(s) are reaching the tunnel through them"* ]]
}

@test "every aggregate spelling has a network to compare a resolver against" {
  # The two lists are separate and a spelling added to one and not the other
  # would stop pinning resolvers without failing anything. Read out of the
  # script, because its dispatch makes it unsourceable.
  local spellings labels missing=""
  spellings="$(sed -n "s/^readonly CLAIMED_AGGREGATES='\(.*\)'$/\1/p" "${SCRIPT}")"
  [ -n "${spellings}" ]
  labels="$(sed -n '/^aggregate_route() {/,/^}/p' "${SCRIPT}" | sed 's/) echo.*//' | tr '|' '\n')"
  for spelling in ${spellings}; do
    printf '%s\n' "${labels}" | grep -qE "(^|[[:space:]])${spelling}([[:space:]]|\)|$)" || missing="${missing} ${spelling}"
  done
  [ -z "${missing}" ] || {
    echo "no network for:${missing}"
    false
  }
}

# ------------------------------------------------------------------- uplink
#
# A tethered Mac whose phone had turned its own data off: Wi-Fi joined, default
# route installed, the phone answering every packet addressed to it, nothing
# behind it. Every other check in the doctor passed.

@test "doctor says the internet answers" {
  run "${SCRIPT}" doctor
  [[ "$output" == *"the internet answers through 192.168.1.1"* ]]
}

@test "doctor fails when nothing is routed off the machine" {
  : >"${NET_ROUTES}"
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing is routed off this machine"* ]]
}

@test "doctor tells a gateway that does not answer from one that does" {
  export NET_PING_ALIVE=""
  export NET_UPLINK_EXIT=7
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing answers, the default gateway 192.168.1.1 included"* ]]
}

@test "doctor does not need ICMP to call the connection working" {
  # A gateway that forwards HTTP and drops ping. Reporting a broken first hop
  # on a working connection is the wrong answer in the worse direction.
  export NET_PING_ALIVE=""
  run "${SCRIPT}" doctor
  [[ "$output" == *"the internet answers through 192.168.1.1"* ]]
  [[ "$output" != *"does not answer"* ]]
}

@test "doctor calls a dead resolver a resolver, not a dead uplink" {
  # The lookup is asked on its own, so a resolver that has stopped answering
  # never spends the probe's whole timeout inside it and never reads as a
  # gateway with nothing behind it.
  export NET_NAME_RESOLVES=""
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"no name could be looked up"* ]]
  [[ "$output" != *"Nothing on this machine is broken."* ]]
}

@test "doctor names the hotspot with its data off" {
  export NET_UPLINK_EXIT=7
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"192.168.1.1 answers and nothing behind it does"* ]]
  [[ "$output" == *"mobile data is off"* ]]
  [[ "$output" == *"Nothing on this machine is broken."* ]]
}

@test "doctor tells a resolver fault from no uplink" {
  # curl exit 6 is "could not resolve host". The uplink is fine and the fault
  # is on this machine, which is the opposite of what offline would say.
  export NET_UPLINK_EXIT=6
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"no name could be looked up"* ]]
  [[ "$output" != *"nothing behind it does"* ]]
  [[ "$output" != *"Nothing on this machine is broken."* ]]
}

@test "doctor calls a network whose own resolver is silent offline, not a resolver fault" {
  # 30.11.2026: a Wi-Fi with no uplink stopped resolving too, because its
  # resolver forwards to the uplink it no longer had. Nothing on this machine
  # was broken, and pointing at its resolvers sent the search the wrong way.
  export NET_NAME_RESOLVES=""
  export NET_SCUTIL_PRIMARY="WIFI-SERVICE"
  printf 'WIFI-SERVICE|192.168.1.1\n' >"${NET_SCUTIL_SERVERS}"
  printf '192.168.1.1|192.168.1.1|255.255.255.255||en0\n' >"${NET_ROUTE_GET}"
  export NET_DNS_ALIVE=""
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"192.168.1.1 answers and nothing behind it does"* ]]
  [[ "$output" != *"no name could be looked up"* ]]
}

@test "doctor keeps a resolver fault when the network's own resolver answers" {
  export NET_NAME_RESOLVES=""
  export NET_SCUTIL_PRIMARY="WIFI-SERVICE"
  printf 'WIFI-SERVICE|192.168.1.1\n' >"${NET_SCUTIL_SERVERS}"
  export NET_DNS_ALIVE="192.168.1.1"
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"no name could be looked up"* ]]
  [[ "$output" != *"Nothing on this machine is broken."* ]]
}

@test "uplink says one word for a working network" {
  run "${SCRIPT}" uplink
  [ "$status" -eq 0 ]
  [ "$output" = "reachable" ]
}

@test "uplink says offline for a network with nothing behind it" {
  export NET_UPLINK_EXIT=7
  run "${SCRIPT}" uplink
  [ "$status" -eq 0 ]
  [ "$output" = "offline" ]
}

@test "uplink says portal for a captive portal" {
  export NET_UPLINK_BODY="<html><body>Please sign in to continue</body></html>"
  run "${SCRIPT}" uplink
  [ "$output" = "portal" ]
}

@test "uplink says nogateway with no default route" {
  : >"${NET_ROUTES}"
  run "${SCRIPT}" uplink
  [ "$status" -eq 0 ]
  [ "$output" = "nogateway" ]
}

@test "uplink says unresolved when only this machine cannot resolve" {
  export NET_NAME_RESOLVES=""
  export NET_SCUTIL_PRIMARY="WIFI-SERVICE"
  printf 'WIFI-SERVICE|192.168.1.1\n' >"${NET_SCUTIL_SERVERS}"
  export NET_DNS_ALIVE="192.168.1.1"
  run "${SCRIPT}" uplink
  [ "$output" = "unresolved" ]
}

@test "uplink says offline when the network's own resolver is silent too" {
  export NET_NAME_RESOLVES=""
  export NET_SCUTIL_PRIMARY="WIFI-SERVICE"
  printf 'WIFI-SERVICE|192.168.1.1\n' >"${NET_SCUTIL_SERVERS}"
  printf '192.168.1.1|192.168.1.1|255.255.255.255||en0\n' >"${NET_ROUTE_GET}"
  export NET_DNS_ALIVE=""
  run "${SCRIPT}" uplink
  [ "$output" = "offline" ]
}

@test "uplink keeps unresolved when the network's resolver is reached through a tunnel" {
  # A dead tunnel's aggregate still covers the Wi-Fi's resolver: `dig @server`
  # goes into the tunnel, so its silence says nothing about the network.
  export NET_NAME_RESOLVES=""
  export NET_SCUTIL_PRIMARY="WIFI-SERVICE"
  printf 'WIFI-SERVICE|192.0.2.53\n' >"${NET_SCUTIL_SERVERS}"
  printf '192.0.2.53|192.0.2.0|255.255.255.0|198.51.100.225|utun4\n' >"${NET_ROUTE_GET}"
  export NET_DNS_ALIVE=""
  run "${SCRIPT}" uplink
  [ "$output" = "unresolved" ]
}

@test "uplink keeps unresolved when the route to the network's resolver is unknown" {
  export NET_NAME_RESOLVES=""
  export NET_SCUTIL_PRIMARY="WIFI-SERVICE"
  printf 'WIFI-SERVICE|192.168.1.1\n' >"${NET_SCUTIL_SERVERS}"
  export NET_DNS_ALIVE=""
  run "${SCRIPT}" uplink
  [ "$output" = "unresolved" ]
}

@test "uplink keeps unresolved when the network's resolver is not known" {
  # No primary service to ask: a question that could not be asked does not
  # move the fault off this machine.
  export NET_NAME_RESOLVES=""
  run "${SCRIPT}" uplink
  [ "$output" = "unresolved" ]
}

@test "doctor names a captive portal rather than calling it offline" {
  export NET_UPLINK_BODY="<html><body>Please sign in to continue</body></html>"
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"and it is not the internet"* ]]
  [[ "$output" == *"captive portal"* ]]
}

@test "doctor is not fooled by a portal page that says Success" {
  # A sign-in form that promises to say so on success. The word alone is not
  # the probe's answer; the title is.
  export NET_UPLINK_BODY="<html><body>Sign in. We will show Success when you are online.</body></html>"
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"captive portal"* ]]
  [[ "$output" != *"the internet answers"* ]]
}

@test "doctor fails on a network extension that is running but not approved" {
  # The state a VPN cannot recover from, as `systemextensionsctl list` prints
  # it: active, not enabled, waiting for somebody to approve it.
  STUB_EXTENSIONS="$(printf '\t*\tTEAMID\tcom.example.vpn.extension (1/1)\tExampleExtension\t[activated waiting for user]')" \
    run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"ExampleExtension is running but not approved"* ]]
  [[ "$output" == *"Network"* ]]
}

@test "doctor leaves an approved extension alone" {
  STUB_EXTENSIONS="$(printf '*\t*\tTEAMID\tcom.example.vpn.extension (1/1)\tExampleExtension\t[activated enabled]')" \
    run "${SCRIPT}" doctor
  [[ "$output" != *"not approved"* ]]
}

# ------------------------------------------------------------------ resolvers
#
# A VPN writes its own resolvers while it is up, and they answer through its
# tunnel and nowhere else. When the tunnel dies without the client tidying up,
# every internal name fails and every lookup that reaches them waits.

stub_stale_dns() {
  {
    printf '%s\n' '  subKey [72] = Setup:/Network/Service/gpd.pan/DNS'
    printf '%s\n' '  subKey [129] = State:/Network/Service/5A68F4BB-A7A9-4093-9A7E-14609A2CD2CC/DNS'
    printf '%s\n' '  subKey [138] = State:/Network/Service/gpd.pan/DNS'
  } >"${NET_SCUTIL_SERVICES}"
  {
    printf '%s\n' 'gpd.pan|198.51.100.29 198.51.100.30'
    printf '%s\n' '5A68F4BB-A7A9-4093-9A7E-14609A2CD2CC|192.0.2.1'
  } >"${NET_SCUTIL_SERVERS}"
}

@test "clean says so when no resolvers are left over" {
  stub_stale_dns
  NET_DNS_ALIVE="198.51.100.29" run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No resolvers are left over from a VPN that is gone."* ]]
}

@test "clean names the resolvers that answer nothing" {
  stub_stale_dns
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"gpd.pan"* ]]
  [[ "$output" == *"198.51.100.29 198.51.100.30"* ]]
}

@test "clean never touches a service macOS numbered itself" {
  # A UUID in that position is one of the machine's own network services.
  # Removing its resolvers would take it off the network it is still on.
  stub_stale_dns
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" != *"5A68F4BB"* ]]
}

@test "clean removes both keys of a dead resolver when told to" {
  stub_stale_dns
  run "${SCRIPT}" clean --yes
  [ "$status" -eq 0 ]
  grep -q "remove State:/Network/Service/gpd.pan/DNS" "${NET_SCUTIL_CALLS}"
  grep -q "remove Setup:/Network/Service/gpd.pan/DNS" "${NET_SCUTIL_CALLS}"
  [[ "$output" == *"gone  gpd.pan"* ]]
}

@test "clean removes nothing on a dry run" {
  stub_stale_dns
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  ! grep -q "^remove " "${NET_SCUTIL_CALLS}"
}

@test "doctor fails on resolvers that answer nothing and names the command" {
  stub_stale_dns
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"gpd.pan still points DNS at"* ]]
  [[ "$output" == *"vpnbar clean"* ]]
}

@test "doctor is quiet when the resolvers still answer" {
  stub_stale_dns
  NET_DNS_ALIVE="198.51.100.29" run "${SCRIPT}" doctor
  [[ "$output" != *"answers nothing"* ]]
  [[ "$output" == *"no resolvers left over"* ]]
}

@test "clean leaves a named service that is not a VPN's alone" {
  # Not being numbered by macOS says only that something installed itself.
  # Removing another program's resolvers because they happen not to answer is
  # a fault of its own.
  {
    printf '%s\n' '  subKey [99] = State:/Network/Service/something.else/DNS'
    printf '%s\n' '  subKey [138] = State:/Network/Service/gpd.pan/DNS'
  } >"${NET_SCUTIL_SERVICES}"
  {
    printf '%s\n' 'something.else|198.51.100.77'
    printf '%s\n' 'gpd.pan|198.51.100.29'
  } >"${NET_SCUTIL_SERVERS}"
  run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"gpd.pan"* ]]
  [[ "$output" != *"something.else"* ]]
}

@test "clean keeps a resolver that answers a query" {
  stub_stale_dns
  NET_DNS_ALIVE="198.51.100.30" run "${SCRIPT}" clean --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No resolvers are left over"* ]]
}

# ------------------------------------------------------------ local networks
#
# A tunnel that holds 192.168/16 and a second network at home behind the router
# at 192.168.1.1. The helper is run as the test user against stubs; as root it
# ignores the environment, which no test can reach.

HELPER="${BATS_TEST_DIRNAME}/../scripts/vpnbar-localroute"

stub_home_behind_a_tunnel() {
  printf '%s\n' 'utun4: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1380' >>"${NET_IFCONFIG}"
  printf '%s\n' 'inet 192.168.0/16       10.0.0.1           UGSc                utun4' >>"${NET_ROUTES}"
  {
    # The router, on the link: no gateway of its own.
    printf '%s\n' '192.168.1.1|192.168.1.1|||en0'
    # No route with exactly that prefix, so the masked lookup says default.
    printf '%s\n' '192.168.0.0/24|default|default|192.168.1.1|en0'
    # An address inside the network leaves by the tunnel's aggregate.
    printf '%s\n' 'host:192.168.0.0|192.168.0.0|255.255.0.0|10.0.0.1|utun4'
  } >"${NET_ROUTE_GET}"
  printf '%s\n' '192.168.1.1 a8:0:0:0:0:1' >"${NET_ARP}"
}

# The route the helper adds, as `route get` then shows it.
stub_our_route_in_place() {
  {
    printf '%s\n' '192.168.0.0/24|192.168.0.0|255.255.255.0|192.168.1.1|en0'
    printf '%s\n' 'host:192.168.0.0|192.168.0.0|255.255.255.0|192.168.1.1|en0'
    grep -v -e '^192.168.0.0/24|' -e '^host:192.168.0.0|' "${NET_ROUTE_GET}"
  } >"${NET_ROUTE_GET}.new"
  mv "${NET_ROUTE_GET}.new" "${NET_ROUTE_GET}"
}

list_home() {
  mkdir -p "$(dirname "${VPNBAR_LOCAL_FILE}")"
  printf '%s\n' "$@" >"${VPNBAR_LOCAL_FILE}"
}

@test "the helper accepts a private network and refuses everything else" {
  run "${HELPER}" validate <<'EOF'
192.168.0.0/24 192.168.1.1
10.0.0.0/8 192.168.1.1 a8:00:00:00:00:01
172.16.0.0/12 192.168.1.1 a8:0:0:0:0:1
# a comment, and a blank line

EOF
  [ "$status" -eq 0 ]
  run "${HELPER}" validate <<'EOF'
198.51.100.0/24 192.168.1.1
192.168.0.1/24 192.168.1.1
10.0.0.0/7 192.168.1.1
192.168.0.0/15 192.168.1.1
172.16.0.0/11 192.168.1.1
192.168.0.0/24 192.168.1.256
192.168.0.0/24 192.168.1.1 zz:00:00:00:00:00
192.168.0.0/24 192.168.1.1 a8:00:00:00:00:01 more
192.168.0.0/24
10.0.0.0/24 192.168.1.01
10.0.0.0/08 192.168.1.1
EOF
  [ "$status" -eq 1 ]
  [ "$(printf '%s\n' "$output" | grep -c '^line ')" -eq 11 ]
  [[ "$output" != *"base"* ]]
}

@test "the helper puts a listed network back through the router while a tunnel holds it" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1 a8:00:00:00:00:01'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"added 192.168.0.0/24 via 192.168.1.1, out of utun4"* ]]
  grep -qx -- '-n add -net 192.168.0.0/24 192.168.1.1' "${NET_ROUTE_CALLS}"
}

@test "the helper leaves a route that is already there" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "the helper adds nothing where no tunnel claims the network" {
  stub_home_behind_a_tunnel
  sed -i.bak 's/^host:192.168.0.0|.*/host:192.168.0.0|default|default|192.168.1.1|en0/' "${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "another network with the same router address is not this one" {
  # Half the home routers there are sit at 192.168.1.1. The one recorded for the
  # list answers with its own MAC; any other is somebody else's network.
  stub_home_behind_a_tunnel
  printf '%s\n' '192.168.1.1 b2:0:0:0:0:2' >"${NET_ARP}"
  list_home '192.168.0.0/24 192.168.1.1 a8:00:00:00:00:01'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "the helper takes its route away on a network the router is not on" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  # Reached through some other router now: not on the link.
  sed -i.bak 's/^192.168.1.1|.*/192.168.1.1|default|default|203.0.113.1|en0/' "${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed 192.168.0.0/24 via 192.168.1.1, not on that network"* ]]
  grep -qx -- '-n delete -net 192.168.0.0/24 192.168.1.1' "${NET_ROUTE_CALLS}"
}

@test "a router reached through a tunnel is not on the link" {
  stub_home_behind_a_tunnel
  sed -i.bak 's/^192.168.1.1|.*/192.168.1.1|192.168.0.0|255.255.0.0|10.0.0.1|utun4/' "${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "the helper says so when route refuses, and skips a bad line" {
  stub_home_behind_a_tunnel
  list_home '198.51.100.0/24 192.168.1.1' '192.168.0.0/24 192.168.1.1'
  STUB_ROUTE_EXIT=1 run "${HELPER}" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"local-networks:1: ignored"* ]]
  [[ "$output" == *"could not add 192.168.0.0/24 via 192.168.1.1"* ]]
}

@test "local add ties the network to this router, installs the helper and applies" {
  stub_home_behind_a_tunnel
  run "${SCRIPT}" local add 192.168.0.0/24
  [ "$status" -eq 0 ]
  grep -qx '192.168.0.0/24 192.168.1.1 a8:0:0:0:0:1' "${VPNBAR_LOCAL_FILE}"
  cmp -s "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  grep -qxF "$(id -un) ALL=(root) NOPASSWD: ${VPNBAR_LOCAL_HELPER} apply, ${VPNBAR_LOCAL_HELPER} status" "${VPNBAR_LOCAL_SUDOERS}"
  [[ "$output" == *"added 192.168.0.0/24 via 192.168.1.1"* ]]
}

@test "local add replaces the line for the same network rather than adding a second" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.254'
  run "${SCRIPT}" local add 192.168.0.0/24 192.168.1.1
  [ "$status" -eq 0 ]
  [ "$(grep -c '^192.168.0.0/24 ' "${VPNBAR_LOCAL_FILE}")" -eq 1 ]
  grep -q '^192.168.0.0/24 192.168.1.1' "${VPNBAR_LOCAL_FILE}"
}

@test "local add refuses a network that is not private, and writes nothing" {
  stub_home_behind_a_tunnel
  run "${SCRIPT}" local add 198.51.100.0/24
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a private network"* ]]
  [ ! -f "${VPNBAR_LOCAL_FILE}" ]
  [ ! -f "${VPNBAR_LOCAL_SUDOERS}" ]
  [ ! -f "${VPNBAR_LOCAL_HELPER}" ]
}

@test "local add installs no sudoers line that visudo rejects" {
  stub_home_behind_a_tunnel
  STUB_VISUDO_EXIT=1 run "${SCRIPT}" local add 192.168.0.0/24
  [ "$status" -ne 0 ]
  [ ! -f "${VPNBAR_LOCAL_SUDOERS}" ]
  [ ! -f "${VPNBAR_LOCAL_FILE}" ]
}

@test "local remove drops the line and the route it had added" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1' '10.0.0.0/24 192.168.1.1'
  run "${SCRIPT}" local remove 192.168.0.0/24
  [ "$status" -eq 0 ]
  # Counted rather than `! grep`: bats ignores a negated command that is not
  # the last one in a test.
  [ "$(grep -c '^192.168.0.0/24' "${VPNBAR_LOCAL_FILE}")" -eq 0 ]
  grep -q '^10.0.0.0/24' "${VPNBAR_LOCAL_FILE}"
  grep -qx -- '-n delete -net 192.168.0.0/24 192.168.1.1' "${NET_ROUTE_CALLS}"
}

@test "local remove of a network that is not listed says so" {
  list_home '10.0.0.0/24 192.168.1.1'
  run "${SCRIPT}" local remove 192.168.0.0/24
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not in"* ]]
}

@test "doctor fails on a listed network that goes into a tunnel" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1 a8:00:00:00:00:01'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  cp "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  STUB_SUDO_ALLOWED=1 run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"192.168.0.0/24 goes into utun4 — run: vpnbar local apply"* ]]
  [[ "$output" != *"not set up"* ]]
}

@test "doctor says a listed network stays local once its route is in" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  cp "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  STUB_SUDO_ALLOWED=1 run "${SCRIPT}" local
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok    192.168.0.0/24 stays local, through 192.168.1.1"* ]]
}

@test "doctor says the list is not set up when sudo would ask for a password" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1'
  run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"not set up, so vpnbar cannot keep them local — run: vpnbar local apply"* ]]
}

@test "doctor leaves local networks out when none were ever listed" {
  run "${SCRIPT}" doctor
  [[ "$output" != *"Local networks"* ]]
}

@test "local with an unknown verb is a usage error" {
  run "${SCRIPT}" local frobnicate
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
}

@test "the helper moves a route a tunnel pushed for exactly that network" {
  # `add` would fail with "File exists" on every run and leave it in the tunnel.
  stub_home_behind_a_tunnel
  sed -i.bak 's#^192.168.0.0/24|.*#192.168.0.0/24|192.168.0.0|255.255.255.0|10.0.0.1|utun4#' "${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"moved 192.168.0.0/24 to 192.168.1.1, away from utun4"* ]]
  grep -qx -- '-n change -net 192.168.0.0/24 192.168.1.1' "${NET_ROUTE_CALLS}"
  ! grep -q -- ' add ' "${NET_ROUTE_CALLS}"
}

@test "the helper leaves the interface route of a network the machine is on" {
  # No gateway: the route macOS keeps for its own subnet. Moving it to the
  # router would take the machine off its own network.
  stub_home_behind_a_tunnel
  sed -i.bak 's#^192.168.0.0/24|.*#192.168.0.0/24|192.168.0.0|255.255.255.0||en0#' "${NET_ROUTE_GET}"
  sed -i.bak 's#^host:192.168.0.0|.*#host:192.168.0.0|192.168.0.0|255.255.255.0||en0#' "${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "local apply asks before it replaces a helper that differs, and keeps it on no" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  printf '#!/bin/sh\nexit 0\n' >"${VPNBAR_LOCAL_HELPER}"
  run "${SCRIPT}" local apply <<<'n'
  [ "$status" -ne 0 ]
  [[ "$output" == *"The installed helper differs"* ]]
  [[ "$output" == *"kept the installed helper"* ]]
  [ "$(cksum <"${HELPER}")" != "$(cksum <"${VPNBAR_LOCAL_HELPER}")" ]
  [ ! -e "${VPNBAR_LOCAL_HELPER}.vpnbar-new" ]
}

@test "local apply replaces a helper that differs once told yes" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  printf '#!/bin/sh\nexit 0\n' >"${VPNBAR_LOCAL_HELPER}"
  run "${SCRIPT}" local apply <<<'y'
  [ "$status" -eq 0 ]
  cmp -s "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  [[ "$output" == *"added 192.168.0.0/24 via 192.168.1.1"* ]]
}

@test "a sudoers line visudo rejects leaves nothing staged behind" {
  stub_home_behind_a_tunnel
  STUB_VISUDO_EXIT=1 run "${SCRIPT}" local add 192.168.0.0/24
  [ "$status" -ne 0 ]
  [ ! -e "${VPNBAR_LOCAL_SUDOERS}" ]
  [ ! -e "${VPNBAR_LOCAL_SUDOERS}.vpnbar-new" ]
}

@test "local add refuses a router whose MAC cannot be learned" {
  # Without it, a strange network whose router has the same address would get
  # the route, and traffic meant for the tunnel would go to that router.
  stub_home_behind_a_tunnel
  : >"${NET_ARP}"
  run "${SCRIPT}" local add 192.168.0.0/24
  [ "$status" -eq 1 ]
  [[ "$output" == *"no MAC address for 192.168.1.1"* ]]
  [ ! -f "${VPNBAR_LOCAL_FILE}" ]
  [ ! -f "${VPNBAR_LOCAL_SUDOERS}" ]
}

@test "the helper does not claim a change the table does not show" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1'
  STUB_ROUTE_NOOP=1 run "${HELPER}" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not add 192.168.0.0/24 via 192.168.1.1"* ]]
  [[ "$output" != *"added"* ]]
}

@test "the helper waits for a run in progress, and leaves the list alone if it lasts" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir "$(dirname "${VPNBAR_LOCAL_FILE}")/.apply.lock"
  run "${HELPER}" apply
  [ "$status" -eq 75 ]
  [[ "$output" == *"another run holds"* ]]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "a lock left by a run that was killed is taken over after a minute" {
  stub_home_behind_a_tunnel
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir "$(dirname "${VPNBAR_LOCAL_FILE}")/.apply.lock"
  touch -t 202001010000 "$(dirname "${VPNBAR_LOCAL_FILE}")/.apply.lock"
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"added 192.168.0.0/24"* ]]
  [ ! -d "$(dirname "${VPNBAR_LOCAL_FILE}")/.apply.lock" ]
}

@test "local remove gives the lock back when the helper cannot answer" {
  # A copy of the script with no helper beside it. Under pipefail the status
  # read used to end the script with the lock still held.
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "${TMP}/lonely"
  cp "${SCRIPT}" "${TMP}/lonely/vpnbar"
  run "${TMP}/lonely/vpnbar" local remove 192.168.0.0/24
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing was changed"* ]]
  [ ! -d "$(dirname "${VPNBAR_LOCAL_FILE}")/.apply.lock" ]
  grep -q '^192.168.0.0/24' "${VPNBAR_LOCAL_FILE}"
}

@test "local remove keeps the network listed when its route cannot go" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1'
  STUB_ROUTE_EXIT=1 run "${SCRIPT}" local remove 192.168.0.0/24
  [ "$status" -eq 1 ]
  grep -q '^192.168.0.0/24' "${VPNBAR_LOCAL_FILE}"
  [ ! -d "$(dirname "${VPNBAR_LOCAL_FILE}")/.apply.lock" ]
}

@test "local uninstall removes nothing when a route cannot go" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  cp "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  : >"${VPNBAR_LOCAL_SUDOERS}"
  STUB_ROUTE_EXIT=1 run "${SCRIPT}" local uninstall
  [ "$status" -eq 1 ]
  [ -f "${VPNBAR_LOCAL_FILE}" ]
  [ -f "${VPNBAR_LOCAL_HELPER}" ]
  [ -f "${VPNBAR_LOCAL_SUDOERS}" ]
}

@test "local uninstall takes the routes, the helper, the line and the list away" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  cp "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  : >"${VPNBAR_LOCAL_SUDOERS}"
  run "${SCRIPT}" local uninstall
  [ "$status" -eq 0 ]
  grep -qx -- '-n delete -net 192.168.0.0/24 192.168.1.1' "${NET_ROUTE_CALLS}"
  [ ! -e "${VPNBAR_LOCAL_FILE}" ]
  [ ! -e "${VPNBAR_LOCAL_HELPER}" ]
  [ ! -e "${VPNBAR_LOCAL_SUDOERS}" ]
}

@test "doctor fails on a listed network that has a route of its own elsewhere" {
  stub_home_behind_a_tunnel
  sed -i.bak 's#^192.168.0.0/24|.*#192.168.0.0/24|192.168.0.0|255.255.255.0|10.0.0.1|utun4#' "${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  mkdir -p "$(dirname "${VPNBAR_LOCAL_HELPER}")"
  cp "${HELPER}" "${VPNBAR_LOCAL_HELPER}"
  STUB_SUDO_ALLOWED=1 run "${SCRIPT}" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"192.168.0.0/24 has a route of its own that is not through 192.168.1.1"* ]]
}

@test "the helper runs without a lock where the list has no folder" {
  # Nothing can be listed there, and a lock that cannot be made must not spin.
  run env VPNBAR_LOCAL_FILE="${TMP}/nowhere/local-networks" "${HELPER}" apply
  [ "$status" -eq 0 ]
}

@test "local uninstall finishes where the list has no folder" {
  run "${SCRIPT}" local uninstall
  [ "$status" -eq 0 ]
}

@test "local uninstall removes nothing when it cannot tell which routes are its own" {
  stub_home_behind_a_tunnel
  stub_our_route_in_place
  list_home '192.168.0.0/24 192.168.1.1'
  : >"${VPNBAR_LOCAL_SUDOERS}"
  chmod 000 "${VPNBAR_LOCAL_FILE}"
  run "${SCRIPT}" local uninstall
  chmod 644 "${VPNBAR_LOCAL_FILE}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing removed"* ]]
  [ -f "${VPNBAR_LOCAL_FILE}" ]
  [ -f "${VPNBAR_LOCAL_SUDOERS}" ]
  [ "$(grep -c delete "${NET_ROUTE_CALLS}")" -eq 0 ]
}

@test "local uninstall says so when the files will not go" {
  stub_home_behind_a_tunnel
  list_home '10.0.0.0/24 192.168.1.1'
  : >"${VPNBAR_LOCAL_SUDOERS}"
  chmod 555 "$(dirname "${VPNBAR_LOCAL_SUDOERS}")"
  run "${SCRIPT}" local uninstall
  chmod 755 "$(dirname "${VPNBAR_LOCAL_SUDOERS}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not remove all of"* ]]
  [[ "$output" != *"removed the helper"* ]]
}

@test "local add takes the router's MAC from the interface the router is on" {
  # Seen on 20.11.2026: the first line `arp -n` printed was another
  # interface's, and the network was tied to 2:0:0:0:0:0.
  stub_home_behind_a_tunnel
  printf '%s\n' '192.168.1.1 2:0:0:0:0:0 bridge0' '192.168.1.1 a8:0:0:0:0:1 en0' >"${NET_ARP}"
  run "${SCRIPT}" local add 192.168.0.0/24
  [ "$status" -eq 0 ]
  grep -qx '192.168.0.0/24 192.168.1.1 a8:0:0:0:0:1' "${VPNBAR_LOCAL_FILE}"
  [[ "$output" == *"added 192.168.0.0/24 via 192.168.1.1"* ]]
}

@test "the helper reads the router's MAC from the interface the router is on" {
  stub_home_behind_a_tunnel
  printf '%s\n' '192.168.1.1 2:0:0:0:0:0 bridge0' '192.168.1.1 a8:0:0:0:0:1 en0' >"${NET_ARP}"
  list_home '192.168.0.0/24 192.168.1.1 a8:00:00:00:00:01'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"added 192.168.0.0/24 via 192.168.1.1"* ]]
}

@test "local add refuses the MAC macOS shows in place of a hidden one" {
  stub_home_behind_a_tunnel
  printf '%s\n' '192.168.1.1 2:0:0:0:0:0 en0' >"${NET_ARP}"
  run "${SCRIPT}" local add 192.168.0.0/24
  [ "$status" -eq 1 ]
  [[ "$output" == *"no MAC address for 192.168.1.1"* ]]
  [ ! -f "${VPNBAR_LOCAL_FILE}" ]
}

@test "the helper does not take a hidden MAC for the router's" {
  stub_home_behind_a_tunnel
  printf '%s\n' '192.168.1.1 2:0:0:0:0:0 en0' >"${NET_ARP}"
  list_home '192.168.0.0/24 192.168.1.1 2:0:0:0:0:0'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [ ! -s "${NET_ROUTE_CALLS}" ]
}

@test "the helper asks about the network address as a host" {
  # Without `-host`, `route get` answered `default` for the listed /24's
  # network address on 20.11.2026, because an address ending in .0 reads as a
  # classful network, while its hosts went into the tunnel. Asked that way,
  # the helper saw nothing to do.
  stub_home_behind_a_tunnel
  printf '%s\n' '192.168.0.0|default|default|192.168.1.1|en0' >>"${NET_ROUTE_GET}"
  list_home '192.168.0.0/24 192.168.1.1'
  run "${HELPER}" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"added 192.168.0.0/24 via 192.168.1.1, out of utun4"* ]]
}

