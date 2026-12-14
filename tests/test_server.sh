#!/bin/bash
# bin/server (story V2, .ade/context/server.md): `ade server install` and `ade server status` on an Ubuntu VPS.
# bash tests/test_server.sh [check ...] runs only the named checks (all of them by default).
# Hermetic: AGENT_PLATFORM=linux and fakes first on PATH (sudo, apt-get, apt-cache, apt-config, dpkg-query, sshd, ufw, ss,
# systemctl, loginctl, curl, id, uname); nothing is installed, no network is reached, no real service is touched. The
# fake release files have their own sha256, given to bin/server through AGENT_SERVER_SHA_FILE (test flag only). node's
# fake tarball (story V7) holds a node that answers --version and -p, a copy of the npx fake, and an npm (V7c).
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
S="$(mktemp -d)"; S="$(cd "$S" && pwd -P)"; mkdir -p "$S/bin" "$S/home" "$S/state" "$S/apt" "$S/dl"
export HOME="$S/home" AGENT_STATE="$S/state" AGENT_PLATFORM=linux AGENT_SYSTEMD_USER_DIR="$S/units" AGENT_SSHD_ETC="$S/ssh"
export AGENT_SERVER_SHA_FILE="$S/pins" AGENT_DOCKER_ETC="$S/docker"
export PASSWORD_STORE_DIR="$S/no-pass" S
trap 'rm -rf "$S" "$(dirname "$HUB")" "$CLAUDE_HOME" "$(dirname "$AGENT_SYNC_LOG")" "$(dirname "$AGENT_SYNC_LOCK")"' EXIT
REAL_UID="$(id -u)"
# every fake logs one line to $S/calls; state lives in files under $S
cat > "$S/bin/sudo" <<'STUB'
#!/bin/bash
echo "sudo $*" >> "$S/calls"; [ -e "$S/nosudo" ] && exit 1
while [ "${1#-}" != "$1" ]; do [ "$1" = -v ] && exit 0; shift; done; exec "$@"
STUB
cat > "$S/bin/apt-get" <<'STUB'
#!/bin/bash
echo "apt-get $*" >> "$S/calls"; [ "$1" = install ] || exit 0
for p in "$@"; do case "$p" in -*|install) ;; *) echo "$p" >> "$S/installed" ;; esac; done
STUB
printf '#!/bin/bash\nfor p; do :; done; grep -qx "$p" "$S/installed" 2>/dev/null && printf "install ok installed" || exit 1\n' > "$S/bin/dpkg-query"
# apt-cache: every package is in the archive except those in $S/unpackaged (yazi by default, as on Ubuntu 24.04)
printf '#!/bin/bash\necho "apt-cache $*" >> "$S/calls"; for p; do :; done; grep -qx "$p" "$S/unpackaged" 2>/dev/null && exit 100; echo "Package: $p"\n' > "$S/bin/apt-cache"
# sshd -T: the global settings ($S/sshd.conf); -C user=root and -C user=<other> read sshd.root and sshd.user when present
cat > "$S/bin/sshd" <<'STUB'
#!/bin/bash
echo "sshd $*" >> "$S/calls"; f=sshd.conf
case "$*" in *"-C user=root,"*) [ -f "$S/sshd.root" ] && f=sshd.root ;; *-C*) [ -f "$S/sshd.user" ] && f=sshd.user ;; esac; cat "$S/$f"
STUB
printf '#!/bin/bash\necho "ufw $*" >> "$S/calls"; cat "$S/ufw.status"\n' > "$S/bin/ufw"
printf '#!/bin/bash\necho "ss $*" >> "$S/calls"; cat "$S/ss.out"\n' > "$S/bin/ss"
printf '#!/bin/bash\necho "apt-config $*" >> "$S/calls"; cat "$S/aptconf"\n' > "$S/bin/apt-config"
cat > "$S/bin/systemctl" <<'STUB'
#!/bin/bash
echo "systemctl $*" >> "$S/calls"
case " $* " in *" enable --now "*) for a; do u="$a"; done; echo "$u" >> "$S/active"; exit 0 ;; *" disable --now "*) for a; do u="$a"; done; grep -vx "$u" "$S/active" > "$S/active.t"; mv "$S/active.t" "$S/active"; exit 0 ;;
  *" is-enabled apt-daily-upgrade.timer "*) cat "$S/uu" 2>/dev/null || echo disabled; exit 0 ;;
  *" is-enabled "*) for a; do u="$a"; done; grep -qx "$u" "$S/active" 2>/dev/null && echo enabled || echo disabled; exit 0 ;; *" is-active "*) for a; do u="$a"; done; grep -qx "$u" "$S/active" 2>/dev/null; exit ;; esac
exit 0
STUB
printf '#!/bin/bash\necho "loginctl $*" >> "$S/calls"; [ "$1" = show-user ] && echo Linger=no; exit 0\n' > "$S/bin/loginctl"
# curl: never the network. The release files from $S/dl (gitleaks, bun, claude, node); a URL listed in $S/curlfail fails
cat > "$S/bin/curl" <<'STUB'
#!/bin/bash
echo "curl $*" >> "$S/calls"; o=""; u=""
while [ $# -gt 0 ]; do case "$1" in -o|--proto) [ "$1" = -o ] && o="$2"; shift 2 ;; -*) shift ;; *) u="$1"; shift ;; esac; done
grep -qxF "$u" "$S/curlfail" 2>/dev/null && exit 22
case "$u" in
  */gitleaks_*.tar.gz) cp "$S/dl/gitleaks.tar.gz" "$o" ;;
  */bun-v*/bun-linux-*.zip) cp "$S/dl/bun.zip" "$o" ;;
  */claude-code-releases/*/linux-*/claude) cp "$S/dl/claude" "$o" ;;
  https://nodejs.org/dist/v*/node-v*-linux-*.tar.gz) cp "$S/dl/node.tar.gz" "$o" ;;
  *) echo "fake curl: unexpected $u" >&2; exit 22 ;;
esac
STUB
# npx @playwright/mcp install-browser --with-deps chromium (story V3): a Playwright-style Chromium under ~/.cache/ms-playwright;
# the PATH it ran with in $S/npx.path (V7)
printf '#!/bin/bash\necho "npx $*" >> "$S/calls"; echo "$PATH" > "$S/npx.path"; [ -e "$S/npxfail" ] && exit 0; c="$HOME/.cache/ms-playwright/chromium-1234/chrome-linux"; mkdir -p "$c"; printf "#!/bin/bash\\n" > "$c/chrome"; chmod +x "$c/chrome"\n' > "$S/bin/npx"
# usermod, gpasswd (story V4): never run; a call is logged so a test can see it
for c in usermod gpasswd; do printf '#!/bin/bash\necho "%s $*" >> "$S/calls"\n' "$c" > "$S/bin/$c"; done
# id -nG answers from $S/groups (default: no docker group), so a runner whose user is in docker sees the same thing
printf '#!/bin/bash\n[ "${1:-}" = -u ] && [ -e "$S/root" ] && { echo 0; exit 0; }\n[ "${1:-}" = -nG ] && { if [ -e "$S/groups" ]; then cat "$S/groups"; else /usr/bin/id -un; fi; exit 0; }\nexec /usr/bin/id "$@"\n' > "$S/bin/id"
printf '#!/bin/bash\n[ "${1:-}" = -m ] && { cat "$S/arch"; exit 0; }\nexec /usr/bin/uname "$@"\n' > "$S/bin/uname"
chmod +x "$S"/bin/*
# a PATH that holds no real gitleaks, bun or claude: the fakes, then only the system tools the scripts use
mkdir -p "$S/sys"; for c in bash sh env cat grep sed awk tr cut head tail sort uniq wc mkdir rm mv cp ln chmod ls date dirname basename \
  mktemp printf python3 git tar gzip find df stat touch sleep ps pgrep tee xargs readlink id uname shasum sha256sum; do
  p="$(PATH=/usr/bin:/bin:/usr/sbin:/sbin type -P "$c")"; [ -n "$p" ] && [ ! -e "$S/sys/$c" ] && ln -s "$p" "$S/sys/$c"; done
rm -f "$S/sys/id" "$S/sys/uname"; export PATH="$S/bin:$S/sys"
# the fake releases: gitleaks's tarball, bun's zip, Claude Code's binary (which installs itself with `install <version>`)
sha() { python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"; }
mkdir -p "$S/g"; printf '#!/bin/bash\necho 8.30.1\n' > "$S/g/gitleaks"; chmod +x "$S/g/gitleaks"
tar -czf "$S/dl/gitleaks.tar.gz" -C "$S/g" gitleaks
python3 -c 'import sys, zipfile; z = zipfile.ZipFile(sys.argv[1], "w"); z.writestr("bun-linux-x64-baseline/bun", "#!/bin/bash\necho 1.3.9\n"); z.close()' "$S/dl/bun.zip"
printf '#!/bin/bash\n[ "$1" = install ] || exit 1\nmkdir -p "$HOME/.local/bin"; printf "#!/bin/bash\\necho $2\\n" > "$HOME/.local/bin/claude"; chmod +x "$HOME/.local/bin/claude"\n' > "$S/dl/claude"
# fake_node <dir> <version>: <dir>/bin/node answering --version with v<version> and -p with its major, <dir>/bin/npx
# (the npx fake) and <dir>/bin/npm (V7c); node_tar <version>: nodejs.org's tarball layout (node-v24.22.3-linux-x64/bin/...) with that node
fake_node() { mkdir -p "$1/bin"; printf '#!/bin/bash\ncase "$1" in --version) echo v%s ;; -p) echo %s ;; esac\n' "$2" "${2%%.*}" > "$1/bin/node"
  cp "$S/bin/npx" "$1/bin/npx"; printf '#!/bin/bash\n' > "$1/bin/npm"; chmod +x "$1/bin/node" "$1/bin/npx" "$1/bin/npm"; }
node_tar() { rm -rf "$S/n"; fake_node "$S/n/node-v24.22.3-linux-x64" "$1"; tar -czf "$S/dl/node.tar.gz" -C "$S/n" node-v24.22.3-linux-x64; }
node_tar 24.22.3
pins() { printf 'gitleaks-x64 %s\nbun-x64 %s\nclaude-x64 %s\nnode-x64 %s\n' "$(sha "$S/dl/gitleaks.tar.gz")" "$(sha "$S/dl/bun.zip")" "$(sha "$S/dl/claude")" "$(sha "$S/dl/node.tar.gz")" > "$S/pins"; }

safe() { printf 'port 22\npasswordauthentication no\nkbdinteractiveauthentication no\npermitrootlogin no\n' > "$S/sshd.conf"
  rm -f "$S/sshd.root" "$S/sshd.user"; mkdir -p "$S/ssh/sshd_config.d"; printf 'Include /etc/ssh/sshd_config.d/*.conf\nPasswordAuthentication no\n' > "$S/ssh/sshd_config"; rm -f "$S/ssh/sshd_config.d"/*
  ufw_rules 'OpenSSH ALLOW IN Anywhere' 'OpenSSH (v6) ALLOW IN Anywhere (v6)'
  printf 'tcp LISTEN 0 4096 0.0.0.0:22 0.0.0.0:*\ntcp LISTEN 0 4096 [::]:22 [::]:*\ntcp LISTEN 0 4096 127.0.0.53%%lo:53 0.0.0.0:*\nudp UNCONN 0 0 127.0.0.54:53 0.0.0.0:*\nudp UNCONN 0 0 10.0.0.5%%eth0:68 0.0.0.0:*\n' > "$S/ss.out"
  echo enabled > "$S/uu"; printf 'APT::Periodic::Unattended-Upgrade "1";\n' > "$S/aptconf"; }
# ufw_rules <rule>...: an active ufw (status verbose) that denies incoming by default, with those rules
ufw_rules() { { printf 'Status: active\nLogging: on (low)\nDefault: %s (incoming), allow (outgoing), disabled (routed)\nNew profiles: skip\n\nTo Action From\n-- ------ ----\n' "${DEFAULT_IN:-deny}"; printf '%s\n' "$@"; } > "$S/ufw.status"; }
reset() { echo yazi > "$S/unpackaged"; echo x86_64 > "$S/arch"; pins; rm -rf "$S/calls" "$S/installed" "$S/root" "$S/nosudo" "$S/units" "$HOME/.local" "$HOME/.bun" "$HOME/.cache" "$HOME/Project" "$S/active" "$S/curlfail" "$S/npxfail" "$S/npx.path" "$S/bin/node" "$S/bin/npm" "$S/bin/docker" "$S/docker"
  : > "$S/calls"; rm -f hub.conf; safe; }
install() { bin/server install "$@" > "$S/out" 2> "$S/err"; rc=$?; }
# changes: every call that is not one of the known read-only ones (a new kind of call counts as a change)
changes() { grep -vE -e '^sudo -v$' -e '^sudo -n (sshd -T|ufw status verbose$|ss -Hltnu$|grep -Eil )' -e '^sshd -T( |$)' -e '^ufw status verbose$' \
  -e '^ss -Hltnu$' -e '^apt-cache show [^ ]+$' -e '^apt-config dump APT::Periodic::Unattended-Upgrade$' -e '^systemctl (--user )?(is-enabled|is-active) [^ ]+$' \
  -e '^loginctl show-user ' "$S/calls"; }

installs_missing_from_fixed_list() {   # AC1
  reset; echo git > "$S/installed"; install; assert_eq "$rc" 0 "install: $(cat "$S/err" "$S/out")"
  grep -q '^apt-get install -y -q --no-install-recommends python3 tmux gh age curl ca-certificates ufw unattended-upgrades xvfb x11vnc novnc websockify docker.io docker-compose-v2 docker-buildx bat glow poppler-utils chafa$' "$S/calls" || fail "only the missing packages, ade's tools too: $(grep apt-get "$S/calls")"
  grep -q 'yazi: not packaged for this system; skipped' "$S/out" || fail "an extra that is not packaged is skipped with a note: $(cat "$S/out")"
  [ -x "$HOME/.local/bin/gitleaks" ] || fail "gitleaks installed"
  grep -q "^curl --proto =https --tlsv1.2 -fsSL -o .* https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz$" "$S/calls" || fail "gitleaks pinned, over https only: $(grep curl "$S/calls")"
  grep -q "^curl --proto =https --tlsv1.2 -fsSL -o .* https://github.com/oven-sh/bun/releases/download/bun-v1.3.9/bun-linux-x64-baseline.zip$" "$S/calls" && [ "$("$HOME/.bun/bin/bun")" = 1.3.9 ] || fail "bun pinned: $(grep curl "$S/calls")"
  grep -q "^curl --proto =https --tlsv1.2 -fsSL -o .* https://downloads.claude.ai/claude-code-releases/2.1.330/linux-x64/claude$" "$S/calls" && [ "$("$HOME/.local/bin/claude")" = 2.1.330 ] || fail "claude pinned"
  grep -q '^npx -y @playwright/mcp@0.0.84 install-browser --with-deps chromium$' "$S/calls" || fail "Chromium from the MCP's own Playwright (V3): $(grep npx "$S/calls")"
  [ -d "$HOME/Project" ] || fail "code folder"
  [ -f "$S/units/ade-hub-monitor.timer" ] || fail "bin/schedule install ran"
  : > "$S/calls"; install; assert_eq "$rc" 0 "rerun: $(cat "$S/err")"
  assert_eq "$(changes)" "" "a rerun installs nothing"
  grep -q "all present" "$S/out" && grep -q "gitleaks: present" "$S/out" && grep -q "claude: present" "$S/out" && grep -q "chromium: present" "$S/out" || fail "rerun says so: $(cat "$S/out")"
  reset; echo 'HUB_AUTO_SYNC=0' > hub.conf; install; assert_eq "$rc" 0 "install without auto sync: $(cat "$S/err")"
  [ ! -e "$S/units/ade-hub-sync.timer" ] || fail "no sync job with HUB_AUTO_SYNC=0"
  : > "$S/calls"; install; assert_eq "$rc" 0 "rerun without auto sync"; assert_eq "$(changes)" "" "a rerun with HUB_AUTO_SYNC=0 changes nothing"
  reset; printf '#!/bin/bash\necho v20\n' > "$S/bin/node"; printf '#!/bin/bash\necho 10\n' > "$S/bin/npm"; chmod +x "$S/bin/node" "$S/bin/npm"; install; assert_eq "$rc" 0 "node already here"
  grep '^apt-get install' "$S/calls" | grep -qwE 'nodejs|npm' && fail "node and npm already on PATH are left alone: $(grep apt-get "$S/calls")"
  rm -f "$S/bin/node" "$S/bin/npm"
}
jobs_wait_for_a_person() {   # story CT2: in an agent session the install finishes without the jobs, and says who adds them
  reset; CLAUDECODE=1 install; assert_eq "$rc" 0 "install in an agent session: $(cat "$S/err" "$S/out")"
  [ ! -e "$S/units/ade-hub-monitor.timer" ] || fail "an agent session installed the jobs"
  grep -q '^scheduled jobs: not installed: run bin/schedule install yourself, in a terminal (never an agent session)$' "$S/out" || fail "says who installs them: $(cat "$S/out")"
  grep -q '^== one manual step' "$S/out" || fail "the manual step is still printed"
  reset; CLAUDECODE=1 install --dry-run; grep -q "^+ .*bin/schedule install" "$S/out" && fail "the dry run says this session would install them"
  install; assert_eq "$rc" 0 "a person's rerun: $(cat "$S/err")"; [ -f "$S/units/ade-hub-monitor.timer" ] || fail "a person's rerun installs the jobs"
}
downloads_verified() {   # AC1: every download is over https, checked against its pinned sha256, and the tool must be there after
  local t; for t in gitleaks bun claude; do
    reset; printf '%s-x64 %064d\n' "$t" 0 > "$S/pins.t"; grep -v "^$t-" "$S/pins" >> "$S/pins.t"; mv "$S/pins.t" "$S/pins"; install
    assert_eq "$rc" 1 "$t does not match its pinned sha256"; grep -q "sha256" "$S/err" || fail "says why ($t): $(cat "$S/err")"
    grep -q "Pro or Max login" "$S/out" && fail "the install said done after $t failed"
  done
  [ ! -e "$HOME/.local/bin/claude" ] || fail "an unverified claude was installed"
  reset; echo "https://github.com/oven-sh/bun/releases/download/bun-v1.3.9/bun-linux-x64-baseline.zip" > "$S/curlfail"; install
  assert_eq "$rc" 1 "a failed download fails the install"; grep -q "Pro or Max login" "$S/out" && fail "never done after a failed download"
  [ ! -e "$HOME/.bun/bin/bun" ] || fail "no bun after a failed download"
  reset; printf '#!/bin/bash\nexit 0\n' > "$S/dl/claude.t"; cp "$S/dl/claude" "$S/dl/claude.keep"; mv "$S/dl/claude.t" "$S/dl/claude"; pins; install
  assert_eq "$rc" 1 "an installer that leaves no claude"; grep -q "claude" "$S/err" || fail "names the tool"; grep -q "Pro or Max login" "$S/out" && fail "never done without claude"
  mv "$S/dl/claude.keep" "$S/dl/claude"
  reset; touch "$S/npxfail"; install; assert_eq "$rc" 1 "an install-browser that leaves no Chromium"; assert_contains "$S/err" "Chromium" "names it"
  grep -q "Pro or Max login" "$S/out" && fail "never done without Chromium"
  reset; echo riscv64 > "$S/arch"; install; assert_eq "$rc" 1 "an arch with no pinned build"; assert_contains "$S/err" "riscv64" "names the machine"
  assert_eq "$(changes)" "" "nothing changes before the arch is known to be served"
  grep -q 'bun.sh/install\|claude.ai/install.sh' bin/server && fail "no piped installer script"; true
}
refuses_root_needs_sudo() {   # AC2
  reset; touch "$S/root"; install; assert_eq "$rc" 2 "root"; assert_contains "$S/err" "never as root" "says why"
  assert_eq "$(grep -c . "$S/calls")" 0 "nothing ran as root"
  reset; touch "$S/nosudo"; install; assert_eq "$rc" 2 "no sudo"; assert_contains "$S/err" "sudo" "says why"
  assert_eq "$(changes)" "" "nothing installed without sudo"
  reset; AGENT_PLATFORM=macos bin/server install >/dev/null 2>&1; assert_eq "$?" 2 "not Linux"
}
safety_rows() {   # AC3
  reset; install; local r; for r in ssh-password ssh-root firewall upgrades listeners; do grep -q "^OK  *$r " "$S/out" || fail "row $r: $(cat "$S/out")"; done
  grep -q '^sudo -n ufw status verbose$' "$S/calls" && grep -q '^sudo -n ss -Hltnu$' "$S/calls" || fail "reads ufw verbose and the listeners: $(cat "$S/calls")"
  reset; printf 'port 22\npasswordauthentication yes\nkbdinteractiveauthentication no\npermitrootlogin prohibit-password\n' > "$S/sshd.conf"; install
  assert_eq "$rc" 1 "unsafe ssh fails the install"; grep -q '^FAIL  *ssh-password ' "$S/out" && grep -q '^FAIL  *ssh-root ' "$S/out" || fail "rows: $(cat "$S/out")"
  assert_eq "$(changes)" "" "nothing changes on an unsafe host"; grep -q -- "--accept-risk" "$S/err" || fail "names the way out"
  install --accept-risk ssh-password; assert_eq "$rc" 1 "one accepted, one still failing"
  install --accept-risk ssh-password --accept-risk ssh-root; assert_eq "$rc" 0 "both accepted: $(cat "$S/err")"
  grep -q '^ACCEPTED  *ssh-password ' "$S/out" || fail "accepted rows shown as such"
  # keyboard-interactive is password login too
  reset; printf 'port 22\npasswordauthentication no\nkbdinteractiveauthentication yes\npermitrootlogin no\n' > "$S/sshd.conf"; install
  assert_eq "$rc" 1 "kbd-interactive on"; grep -q '^FAIL  *ssh-password .*kbdinteractiveauthentication' "$S/out" || fail "names kbd-interactive: $(cat "$S/out")"
  # a Match block: what holds globally can be undone for one user or address
  reset; printf 'port 22\npasswordauthentication yes\nkbdinteractiveauthentication no\npermitrootlogin no\n' > "$S/sshd.user"; install
  assert_eq "$rc" 1 "a Match block that allows passwords for a user"; grep -q '^FAIL  *ssh-password .*Match' "$S/out" || fail "names the Match block: $(cat "$S/out")"
  grep -q "^sshd -T -C user=root,host=x,addr=203.0.113.1$" "$S/calls" && grep -q "^sshd -T -C user=$(id -un),host=x,addr=203.0.113.1$" "$S/calls" || fail "checks root and this user: $(grep sshd "$S/calls")"
  reset; printf 'port 22\npasswordauthentication no\nkbdinteractiveauthentication no\npermitrootlogin yes\n' > "$S/sshd.root"; install
  assert_eq "$rc" 1 "a Match block that lets root in"; grep -q '^FAIL  *ssh-root .*Match' "$S/out" || fail "ssh-root names the Match block: $(cat "$S/out")"
  reset; printf 'Match Address 10.0.0.0/8\n  PasswordAuthentication yes\n' > "$S/ssh/sshd_config.d/60-lan.conf"; install
  assert_eq "$rc" 1 "a Match block for another address"; grep -q '^FAIL  *ssh-password .*Match' "$S/out" && grep -q '^FAIL  *ssh-root .*Match' "$S/out" || fail "any Match block fails the SSH rows: $(cat "$S/out")"
  # the firewall: active, deny incoming by default, and only the SSH port open (ALLOW or LIMIT)
  reset; printf 'Status: inactive\n' > "$S/ufw.status"; install; assert_eq "$rc" 1 "ufw off"; grep -q '^FAIL  *firewall .*ufw allow 22/tcp' "$S/out" || fail "firewall row with the SSH port: $(cat "$S/out")"
  reset; ufw_rules '22/tcp ALLOW IN Anywhere' '80/tcp ALLOW IN Anywhere'; install
  assert_eq "$rc" 1 "a public web port"; grep -q '^FAIL  *firewall .*80/tcp' "$S/out" || fail "names the extra rule: $(cat "$S/out")"
  reset; DEFAULT_IN=allow ufw_rules '22/tcp ALLOW IN Anywhere'; install
  assert_eq "$rc" 1 "default allow incoming"; grep -q '^FAIL  *firewall .*deny incoming' "$S/out" || fail "names the default: $(cat "$S/out")"
  reset; DEFAULT_IN=reject ufw_rules '22/tcp LIMIT IN Anywhere' '22/tcp (v6) LIMIT IN Anywhere (v6)' 'Anywhere ALLOW OUT 10.0.0.0/8'; install
  assert_eq "$rc" 0 "reject by default, SSH rate-limited, an outgoing rule: $(cat "$S/out")"
  reset; ufw_rules '22/tcp ALLOW IN Anywhere' '8080/tcp LIMIT IN Anywhere'; install
  assert_eq "$rc" 1 "a LIMIT rule opens a port"; grep -q '^FAIL  *firewall .*8080/tcp' "$S/out" || fail "names the LIMIT rule: $(cat "$S/out")"
  reset; ufw_rules '22/tcp (OpenSSH) ALLOW IN Anywhere' 'Anywhere ALLOW IN 203.0.113.9'; install
  assert_eq "$rc" 1 "a rule for every port"; grep -q '^FAIL  *firewall .*Anywhere' "$S/out" || fail "names it: $(cat "$S/out")"
  # SSH on another port: that port is the allowed one, and the hint names it (no lock-out)
  reset; sed -i.b 's/^port 22$/port 2222/' "$S/sshd.conf"; ufw_rules '2222/tcp ALLOW IN Anywhere' '2222/tcp (v6) ALLOW IN Anywhere (v6)'
  sed -i.b 's/:22 /:2222 /' "$S/ss.out"; install; assert_eq "$rc" 0 "SSH on 2222: $(cat "$S/out")"
  ufw_rules 'OpenSSH ALLOW IN Anywhere' '2222/tcp ALLOW IN Anywhere'; install; assert_eq "$rc" 1 "22 open while SSH is on 2222"; grep -q '^FAIL  *firewall .*OpenSSH' "$S/out" || fail "names it: $(cat "$S/out")"
  printf 'Status: inactive\n' > "$S/ufw.status"; install; grep -q '^FAIL  *firewall .*ufw allow 2222/tcp' "$S/out" || fail "the hint keeps SSH on 2222 reachable: $(cat "$S/out")"
  grep -q 'ufw allow 22/tcp\|allow OpenSSH' "$S/out" && fail "the hint opens 22, not the SSH port: $(cat "$S/out")"
  # upgrades: APT's own value and the timer that runs them
  reset; echo disabled > "$S/uu"; install; assert_eq "$rc" 1 "upgrades timer off"; grep -q '^FAIL  *upgrades ' "$S/out" || fail "upgrades row"
  reset; printf 'APT::Periodic::Unattended-Upgrade "0";\n' > "$S/aptconf"; install; assert_eq "$rc" 1 "upgrades off in APT"; grep -q '^FAIL  *upgrades ' "$S/out" || fail "upgrades row (apt)"
  reset; install; grep -q '^apt-config dump APT::Periodic::Unattended-Upgrade$' "$S/calls" && grep -q '^systemctl is-enabled apt-daily-upgrade.timer$' "$S/calls" || fail "reads APT and the timer: $(cat "$S/calls")"
  # listeners: nothing but sshd beyond loopback
  reset; printf 'tcp LISTEN 0 511 0.0.0.0:80 0.0.0.0:*\n' >> "$S/ss.out"; install; assert_eq "$rc" 1 "a public listener"; grep -q '^FAIL  *listeners .*0.0.0.0:80' "$S/out" || fail "names it: $(cat "$S/out")"
  reset; printf 'tcp LISTEN 0 511 [::1]:3000 [::]:*\ntcp LISTEN 0 511 127.0.0.1:6080 0.0.0.0:*\n' >> "$S/ss.out"; install; assert_eq "$rc" 0 "loopback listeners are fine: $(cat "$S/out")"
  reset; printf 'udp UNCONN 0 0 0.0.0.0:5353 0.0.0.0:*\n' >> "$S/ss.out"; install; assert_eq "$rc" 1 "a public UDP port"; grep -q '^FAIL  *listeners .*5353' "$S/out" || fail "names it"
  install --accept-risk listeners; assert_eq "$rc" 0 "accepted"
  install --accept-risk nonsense; assert_eq "$rc" 2 "an unknown row"
}
manual_step_printed() {   # AC4
  reset; install; assert_eq "$rc" 0 "install"
  grep -q "claude .*Pro or Max login" "$S/out" || fail "claude login step: $(cat "$S/out")"
  grep -q "log in again first" "$S/out" || fail "says to log in again: $(cat "$S/out")"
  grep -q "bin/keys set telegram" "$S/out" || fail "telegram key step"
  grep -qi "public port" "$S/out" || fail "says nothing listens"
}
status_report() {   # AC5
  reset; install >/dev/null; printf 'pl-SECRET-%s\n' "$RANDOM" | bin/secret --set telegram-bot-token 2>/dev/null || fail "store a secret"
  mkdir -p "$AGENT_STATE/logs"; echo synced > "$AGENT_STATE/logs/sync.log"; echo ran > "$AGENT_STATE/logs/monitor.log"
  echo ade-hub-monitor.timer > "$S/active"; : > "$S/calls"   # only monitor running
  bin/server status > "$S/out" 2>&1; assert_eq "$?" 0 "status: $(cat "$S/out")"
  grep -q 'loaded  ade-hub-monitor.timer' "$S/out" && grep -q 'absent  ade-hub-sync.timer' "$S/out" || fail "services: $(cat "$S/out")"
  grep -q 'last sync  *20[0-9-]* [0-9:]* UTC' "$S/out" && grep -q 'last monitor  *20' "$S/out" || fail "last runs: $(cat "$S/out")"
  grep -q 'disk  *[0-9.]* GB free' "$S/out" || fail "disk: $(cat "$S/out")"
  grep -q 'pl-SECRET' "$S/out" && fail "status printed a secret"
  rm -f "$AGENT_STATE/logs/sync.log"; bin/server status > "$S/out"; grep -q 'last sync  *never' "$S/out" || fail "never synced"
}
dry_run_changes_nothing() {   # AC6
  # with SIGPIPE ignored, as CI runners leave it: a reader that closed early would make a writer's next write fail
  reset; ( trap '' PIPE; bin/server install --dry-run ) > "$S/out" 2> "$S/err"; assert_eq "$?" 0 "dry run: $(cat "$S/err")"
  grep -q 'write error' "$S/err" && fail "a write failed in the dry run: $(cat "$S/err")"
  assert_eq "$(changes)" "" "a dry run installs nothing"; [ ! -e "$S/units" ] && [ ! -d "$HOME/Project" ] && [ ! -e "$HOME/.local" ] || fail "a dry run changed the machine"
  grep -q '^+ sudo apt-get install -y -q --no-install-recommends git python3 tmux gh .* bat glow poppler-utils chafa$' "$S/out" || fail "prints the apt command, ade's tools too: $(cat "$S/out")"
  grep -q '^+ curl --proto =https --tlsv1.2 -fsSL -o .*gitleaks_8.30.1_linux_x64.tar.gz$' "$S/out" && grep -q '^+ curl .*bun-v1.3.9/bun-linux-x64-baseline.zip$' "$S/out" && grep -q '^+ curl .*claude-code-releases/2.1.330/linux-x64/claude$' "$S/out" || fail "prints the tool downloads: $(cat "$S/out")"
  grep -q 'install 2.1.330$' "$S/out" || fail "prints the claude install: $(cat "$S/out")"
  grep -q '^+ npx -y @playwright/mcp@0.0.84 install-browser --with-deps chromium$' "$S/out" || fail "prints the Chromium install"
  grep -q "^+ mkdir -p $HOME/Project" "$S/out" && grep -q "^+ $HUB/bin/schedule install" "$S/out" || fail "prints the hub steps: $(cat "$S/out")"
  grep -q '^systemctl --user is-active ' "$S/calls" || fail "the dry run checks the jobs with bin/schedule status"
  printf 'passwordauthentication yes\npermitrootlogin no\n' > "$S/sshd.conf"; bin/server install --dry-run > "$S/out" 2>&1; assert_eq "$?" 1 "dry run on an unsafe host exits as the install would"
  grep -q '^+ sudo apt-get install' "$S/out" || fail "still prints the plan"; assert_eq "$(changes)" "" "still changes nothing"
  reset; echo riscv64 > "$S/arch"; bin/server install --dry-run > "$S/out" 2>&1; assert_eq "$?" 1 "dry run on an arch with no pinned build"
  grep -q '^+ sudo apt-get install' "$S/out" && grep -q "^+ $HUB/bin/schedule install" "$S/out" && grep -q riscv64 "$S/out" || fail "prints its plan on an unsupported arch: $(cat "$S/out")"
  assert_eq "$(changes)" "" "still changes nothing"
}
docker_engine() {   # V4 AC3: the distribution's Docker packages (optional, where the archive has them), loopback-only
  # published ports, the service enabled; the group command printed, never run
  reset; install; assert_eq "$rc" 0 "install: $(cat "$S/err")"
  local a; a="$(grep '^apt-get install' "$S/calls")"
  for p in docker.io docker-compose-v2 docker-buildx; do echo "$a" | grep -qw "$p" || fail "$p from apt: $a"; done
  assert_eq "$(cat "$S/docker/daemon.json" 2>/dev/null)" '{"ip": "127.0.0.1"}' "daemon.json publishes on loopback"
  assert_eq "$(stat -c %a "$S/docker/daemon.json" 2>/dev/null || stat -f %Lp "$S/docker/daemon.json")" 644 "daemon.json mode"
  grep -n '' "$S/calls" | grep -E 'daemon.json$|enable --now docker$' | head -2 | grep -q 'daemon.json$' || fail "daemon.json before the service starts: $(cat "$S/calls")"
  grep -q '^sudo systemctl enable --now docker$' "$S/calls" || fail "the docker service enabled: $(grep systemctl "$S/calls")"
  grep -qE '(^| )(usermod|gpasswd)( |$)' "$S/calls" && fail "never adds anyone to a group: $(grep -E 'usermod|gpasswd' "$S/calls")"
  grep -qF "sudo usermod -aG docker $(printf %q "$(id -un)")" "$S/out" || fail "prints the group command: $(cat "$S/out")"
  grep -i 'docker' "$S/out" | grep -qi 'root-equivalent' || fail "says why it is not done for you: $(cat "$S/out")"
  grep -q 'Docker publishes ports on 127.0.0.1' "$S/out" || fail "the public-port line qualifies Docker: $(cat "$S/out")"
  : > "$S/calls"; install; assert_eq "$(changes)" "" "a rerun changes nothing (docker installed and enabled)"
  # already in the docker group (id -nG): no group command
  echo "$(id -un) docker" > "$S/groups"; install; rm -f "$S/groups"
  grep -q 'usermod' "$S/out" && fail "no group command when already in docker: $(grep usermod "$S/out")"
  # an existing daemon.json is never overwritten: a note says what to set
  reset; mkdir -p "$S/docker"; echo '{"log-driver": "local"}' > "$S/docker/daemon.json"; install; assert_eq "$rc" 0 "own daemon.json"
  assert_eq "$(cat "$S/docker/daemon.json")" '{"log-driver": "local"}' "an existing daemon.json is left alone"
  grep -q '"ip": "127.0.0.1"' "$S/out" "$S/err" || fail "a note says to set ip: $(cat "$S/out" "$S/err")"
  # docker running already without a daemon.json: written, then the service restarted so it applies
  reset; echo docker.io > "$S/installed"; echo docker > "$S/active"; install; assert_eq "$rc" 0 "docker running already"
  grep -q '^sudo systemctl restart docker$' "$S/calls" || fail "restarted after writing daemon.json: $(grep systemctl "$S/calls")"
  reset; bin/server install --dry-run > "$S/out" 2>&1; grep -q '^+ sudo systemctl enable --now docker$' "$S/out" || fail "the dry run prints the service step: $(cat "$S/out")"
  grep -q '^+ sudo .*daemon.json$' "$S/out" || fail "the dry run prints the daemon.json step: $(cat "$S/out")"
  assert_eq "$(changes)" "" "the dry run changes nothing"; [ ! -e "$S/docker" ] || fail "the dry run wrote daemon.json"
  # the archive lacks one: skipped with a note, the install still succeeds
  reset; echo docker-compose-v2 >> "$S/unpackaged"; install; assert_eq "$rc" 0 "no docker-compose-v2 in the archive: $(cat "$S/err")"
  grep '^apt-get install' "$S/calls" | grep -qw docker-compose-v2 && fail "an unpackaged docker package is not asked for"
  grep -q 'docker-compose-v2: not packaged for this system; skipped' "$S/out" || fail "says so: $(cat "$S/out")"
  # a docker from elsewhere (docker-ce, snap, podman): the distribution's packages would clash; no packages, no service step
  reset; printf '#!/bin/bash\necho "docker $*" >> "$S/calls"\n' > "$S/bin/docker"; chmod +x "$S/bin/docker"; install; assert_eq "$rc" 0 "docker already here: $(cat "$S/err")"
  grep '^apt-get install' "$S/calls" | grep -qwE 'docker.io|docker-compose-v2|docker-buildx' && fail "a docker already on PATH is left alone: $(grep apt-get "$S/calls")"
  grep -qE 'systemctl (enable|restart).*docker' "$S/calls" && fail "no service step for a foreign docker: $(grep systemctl "$S/calls")"
  [ ! -e "$S/docker" ] || fail "no daemon.json for a foreign docker"
  grep -qi 'could not enable' "$S/err" && fail "no warning noise for a foreign docker: $(cat "$S/err")"
  rm -f "$S/bin/docker"
}
# story V7: node 20 or newer for the pinned Playwright MCP, from nodejs.org into ~/.local/node (as ade's A53)
server_node_pinned() {   # V7 AC1: node 24.22.3's tarball over https, its pinned sha256 printed; apt asked for neither nodejs nor npm
  local m a w; for m in x86_64:x64:061ec3e3062115705b56b51fa9cc330ab50d34b6969387d4e4b1a50c6809acc2 \
      aarch64:arm64:261af2af250dfd7e9f25cf151d1b2713a0adf8f10a9ad116c4947f68627affe8; do
    reset; echo "${m%%:*}" > "$S/arch"; w="${m##*:}"; a="${m#*:}"; a="${a%%:*}"
    AGENT_SERVER_SHA_FILE= bin/server install --dry-run > "$S/out" 2> "$S/err"; assert_eq "$?" 0 "dry run on $a: $(cat "$S/err")"
    grep -A1 "^+ curl --proto =https --tlsv1.2 -fsSL -o .* https://nodejs.org/dist/v24.22.3/node-v24.22.3-linux-$a.tar.gz$" "$S/out" | grep -qx "  (then its sha256 must be $w)" ||
      fail "node 24.22.3 for $a over https only, with its pinned sha256: $(cat "$S/out")"
    grep '^+ sudo apt-get install' "$S/out" | grep -qwE 'nodejs|npm' && fail "apt is asked for neither nodejs nor npm ($a): $(grep apt-get "$S/out")"
    assert_eq "$(changes)" "" "the dry run changes nothing ($a)"; [ ! -e "$HOME/.local/node" ] || fail "the dry run installed node"
  done
  reset; install; assert_eq "$rc" 0 "install: $(cat "$S/err")"
  grep '^apt-get install' "$S/calls" | grep -qwE 'nodejs|npm' && fail "apt installs neither nodejs nor npm: $(grep apt-get "$S/calls")"
  # another arch with only node missing: refused before anything changes, as each pinned tool is
  rm -rf "$HOME/.local/node"; echo riscv64 > "$S/arch"; : > "$S/calls"; install; assert_eq "$rc" 1 "riscv64, only node missing"
  grep -q 'riscv64' "$S/err" && grep -q 'node' "$S/err" || fail "names the machine and node: $(cat "$S/err")"
  assert_eq "$(changes)" "" "nothing changes before the arch is known to be served"
}
server_node_install() {   # V7 AC2: the verified tarball's bin/node and bin/npx in ~/.local/node; a wrong sha256 installs nothing
  reset; install; assert_eq "$rc" 0 "install: $(cat "$S/err")"
  grep -q "^curl --proto =https --tlsv1.2 -fsSL -o .* https://nodejs.org/dist/v24.22.3/node-v24.22.3-linux-x64.tar.gz$" "$S/calls" || fail "node from nodejs.org: $(grep curl "$S/calls")"
  [ -x "$HOME/.local/node/bin/node" ] && [ -x "$HOME/.local/node/bin/npx" ] || fail "node and npx in ~/.local/node: $(ls -R "$HOME/.local" 2>&1)"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "the pinned node"; grep -q '^node: present$' "$S/out" && fail "node was not present"
  reset; { grep -v '^node-' "$S/pins"; printf 'node-x64 %064d\n' 0; } > "$S/pins.t"; mv "$S/pins.t" "$S/pins"; install
  assert_eq "$rc" 1 "node does not match its pinned sha256"; grep -q 'nodejs.org.*sha256' "$S/err" || fail "says so: $(cat "$S/err")"
  [ ! -e "$HOME/.local/node" ] && [ -z "$(ls -a "$HOME/.local" 2>/dev/null | grep node)" ] || fail "an unverified node installs nothing: $(ls -a "$HOME/.local")"
  grep -q "Pro or Max login" "$S/out" && fail "never done after node failed"; true
}
server_node_present() {   # V7 AC3: a node 20 or newer with npx on PATH is left alone; a node 18, or one with no npx, is missing
  reset; fake_node "$S/n22" 22.11.0; cp "$S/n22/bin/node" "$S/bin/node"; install; assert_eq "$rc" 0 "node 22: $(cat "$S/err")"
  grep -q 'nodejs.org' "$S/calls" && fail "a node 22 with npx is present: nothing is downloaded: $(grep curl "$S/calls")"
  grep -q '^node: present$' "$S/out" && [ ! -e "$HOME/.local/node" ] || fail "node 22 is present, none installed: $(cat "$S/out")"
  reset; fake_node "$S/n18" 18.19.1; cp "$S/n18/bin/node" "$S/bin/node"; install; assert_eq "$rc" 0 "node 18: $(cat "$S/err")"
  grep -q '^curl .* https://nodejs.org/dist/v24.22.3/' "$S/calls" && [ -x "$HOME/.local/node/bin/node" ] || fail "node 18 counts as missing: $(grep curl "$S/calls")"
  reset; cp "$S/n22/bin/node" "$S/bin/node"; mv "$S/bin/npx" "$S/npx.keep"; install; mv "$S/npx.keep" "$S/bin/npx"; assert_eq "$rc" 0 "node 22, no npx: $(cat "$S/err")"
  grep -q '^curl .* https://nodejs.org/dist/v24.22.3/' "$S/calls" && [ -x "$HOME/.local/node/bin/npx" ] || fail "a node with no npx counts as missing: $(grep curl "$S/calls")"
}
server_node_swap() {   # V7 AC4: an older ~/.local/node is replaced, nothing left beside it; a bad tarball leaves it as it was
  local l n
  reset; fake_node "$HOME/.local/node" 18.19.1; echo old > "$HOME/.local/node/old"; install; assert_eq "$rc" 0 "replace node 18: $(cat "$S/err")"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "the new node in place"; [ ! -e "$HOME/.local/node/old" ] || fail "the old folder is replaced, not merged"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "nothing left beside ~/.local/node"
  # a cut-off tarball (with its own sha256, so only the unpacking fails), a node that does not answer v24.22.3, and a
  # node with no npx beside it
  for l in cut 24.0.0 nonpx; do
    if [ "$l" = cut ]; then n="$(wc -c < "$S/dl/node.tar.gz")"; head -c "$((n / 2))" "$S/dl/node.tar.gz" > "$S/dl/node.t"; mv "$S/dl/node.t" "$S/dl/node.tar.gz"
    elif [ "$l" = nonpx ]; then rm -f "$S/n/node-v24.22.3-linux-x64/bin/npx"; tar -czf "$S/dl/node.tar.gz" -C "$S/n" node-v24.22.3-linux-x64
    else node_tar "$l"; fi
    reset; fake_node "$HOME/.local/node" 18.19.1; echo old > "$HOME/.local/node/old"; install; assert_eq "$rc" 1 "$l: the install fails"
    assert_eq "$(cat "$HOME/.local/node/old" 2>/dev/null)" old "$l: the old node stays"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v18.19.1 "$l: as it was"
    assert_eq "$(ls -a "$HOME/.local" | grep node)" node "$l: nothing left beside ~/.local/node"; assert_contains "$S/err" "node" "$l: names node"
    grep -q "Pro or Max login" "$S/out" && fail "$l: never done"
    node_tar 24.22.3; done; true
}
server_npx_node_first() {   # V7 AC5: the Chromium step's npx runs with ~/.local/node/bin first on PATH
  reset; fake_node "$HOME/.local/node" 24.22.3; install; assert_eq "$rc" 0 "install: $(cat "$S/err")"
  assert_eq "$(cut -d: -f1 "$S/npx.path" 2>/dev/null)" "$HOME/.local/node/bin" "the Chromium step's npx, the hub's node present"
  reset; install; assert_eq "$(cut -d: -f1 "$S/npx.path" 2>/dev/null)" "$HOME/.local/node/bin" "the Chromium step's npx, node just installed"
}
server_contract_node() {   # V7 AC8: the contract names node's pin and the three places that change together, not apt's nodejs;
  # V7b AC6: and the links in ~/.local/bin; V7c AC7: made on a rerun too, and a link that cannot be made is a note
  local c=.ade/context/server.md k
  for k in '24.22.3' '~/.local/node' 'NODE_VERSION' 'image/versions.env' 'NODE_SHA256_LINUX_' 'A version change changes all three' \
      '`node`, `npx` and `npm` are linked into `~/.local/bin`' 'a login shell finds them' 'one already there is left alone' \
      'on a rerun too' 'a link that cannot be made is a note'; do
    grep -qF -- "$k" "$c" || fail "$c names $k"; done
  grep -nE 'nodejs([^.]|$)' "$c" && fail "$c no longer names apt's nodejs"; true
}
# story V7b: the V7 reviewer's tests of the node swap's edges (as written), then a login shell's node and two more edges
server_node_tar_fails() {   # tar unpacks the node tarball but exits 2 (a write error on its last file): nothing placed
  reset; fake_node "$HOME/.local/node" 18.19.1
  printf '#!/bin/bash\ncase "$1 $2" in "-xzf "*/node.tar.gz) "$S/sys/tar" "$@"; exit 2 ;; esac; exec "$S/sys/tar" "$@"\n' > "$S/bin/tar"; chmod +x "$S/bin/tar"
  install; rm -f "$S/bin/tar"; assert_eq "$rc" 1 "tar failed: the install fails"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v18.19.1 "tar failed: the old node stays"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "tar failed: nothing beside ~/.local/node"
}
server_node_swap_rollback() {   # the last rename fails: the old node is put back, nothing left beside it
  reset; fake_node "$HOME/.local/node" 18.19.1; echo old > "$HOME/.local/node/old"
  printf '#!/bin/bash\n[ "$1" = "$HOME/.local/node.ade-new" ] && [ "$2" = "$HOME/.local/node" ] && exit 1\nexec "$S/sys/mv" "$@"\n' > "$S/bin/mv"; chmod +x "$S/bin/mv"
  install; rm -f "$S/bin/mv"; assert_eq "$rc" 1 "the rename failed: the install fails"
  assert_eq "$(cat "$HOME/.local/node/old" 2>/dev/null)" old "the old node is put back"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "nothing beside ~/.local/node"
}
server_node_links() {   # a ~/.local/node link (dangling, or to an old node) is replaced; what it pointed to is untouched
  reset; mkdir -p "$HOME/.local"; ln -s "$S/nowhere" "$HOME/.local/node"; install; assert_eq "$rc" 0 "dangling link: $(cat "$S/err")"
  [ -d "$HOME/.local/node" ] && [ ! -L "$HOME/.local/node" ] || fail "the dangling link is replaced by the folder"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "dangling link: nothing beside"
  reset; rm -rf "$S/keep"; fake_node "$S/keep" 18.19.1; mkdir -p "$HOME/.local"; ln -s "$S/keep" "$HOME/.local/node"; install
  assert_eq "$rc" 0 "link to node 18: $(cat "$S/err")"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "link replaced"
  [ ! -L "$HOME/.local/node" ] && [ -x "$S/keep/bin/node" ] || fail "the link's target is left alone"
}
server_node_20() {   # node 20 exactly counts as present
  reset; rm -rf "$S/n20"; fake_node "$S/n20" 20.0.0; cp "$S/n20/bin/node" "$S/bin/node"; install; assert_eq "$rc" 0 "node 20: $(cat "$S/err")"
  grep -q 'nodejs.org' "$S/calls" && fail "node 20 is present"; true
}
server_node_stale() {   # a killed earlier run left node.ade-new and node.ade-old: cleared, the new node in place
  reset; fake_node "$HOME/.local/node" 18.19.1; fake_node "$HOME/.local/node.ade-new" 18.0.0; mkdir -p "$HOME/.local/node.ade-old/x"
  install; assert_eq "$rc" 0 "stale folders: $(cat "$S/err")"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "stale folders: the new node in place"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "stale folders: nothing beside ~/.local/node"
}
server_node_login_path() {   # V7b AC7: node, npx and npm linked into ~/.local/bin, so a login shell finds the hub's node ahead of
  # apt's; one already there is someone else's and left alone; a second install keeps the links; a node 22 on PATH gets none
  local b
  reset; install; assert_eq "$rc" 0 "install: $(cat "$S/err")"
  for b in node npx npm; do assert_eq "$(readlink "$HOME/.local/bin/$b")" "$HOME/.local/node/bin/$b" "~/.local/bin/$b links into ~/.local/node/bin"
    [ -x "$HOME/.local/bin/$b" ] || fail "~/.local/bin/$b runs"; done
  rm -rf "$S/apt-node"; fake_node "$S/apt-node" 18.19.1
  assert_eq "$(PATH="$HOME/.local/bin:$S/apt-node/bin:$PATH"; hash -r; node --version)" v24.22.3 "a login PATH (~/.local/bin before apt's node 18)"
  reset; mkdir -p "$HOME/.local/bin"; printf '#!/bin/bash\necho mine\n' > "$HOME/.local/bin/node"; chmod +x "$HOME/.local/bin/node"
  cp "$HOME/.local/bin/node" "$S/mine"; rm -f "$S/theirs"; ln -s "$S/theirs" "$HOME/.local/bin/npm"
  install; assert_eq "$rc" 0 "someone else's node and npm: $(cat "$S/err")"
  [ ! -L "$HOME/.local/bin/node" ] || fail "someone else's ~/.local/bin/node is not replaced by a link"
  assert_eq "$(cat "$HOME/.local/bin/node")" "$(cat "$S/mine")" "someone else's ~/.local/bin/node is left as it was"
  assert_eq "$(readlink "$HOME/.local/bin/npm")" "$S/theirs" "someone else's ~/.local/bin/npm link is left alone"
  assert_eq "$(readlink "$HOME/.local/bin/npx")" "$HOME/.local/node/bin/npx" "the missing one, npx, is linked"
  # a second install that swaps an older node out again keeps the links (they point into ~/.local/node/bin)
  reset; install; fake_node "$HOME/.local/node" 18.19.1; install; assert_eq "$rc" 0 "a second install: $(cat "$S/err")"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "the second install swapped node 18 out"
  for b in node npx npm; do assert_eq "$(readlink "$HOME/.local/bin/$b")" "$HOME/.local/node/bin/$b" "a second install keeps ~/.local/bin/$b"; done
  reset; rm -rf "$S/n22"; fake_node "$S/n22" 22.11.0; cp "$S/n22/bin/node" "$S/bin/node"; install; assert_eq "$rc" 0 "node 22: $(cat "$S/err")"
  for b in node npx npm; do [ ! -e "$HOME/.local/bin/$b" ] && [ ! -L "$HOME/.local/bin/$b" ] || fail "a node 22 on PATH is the person's own: no ~/.local/bin/$b"; done
}
server_node_move_fails() {   # V7b AC8: the move into node.ade-new stops partway (a full disk): the install fails, no
  # node.ade-new is left, ~/.local/node as it was
  reset; fake_node "$HOME/.local/node" 18.19.1; echo old > "$HOME/.local/node/old"
  printf '#!/bin/bash\n[ "$2" = "$HOME/.local/node.ade-new" ] && { mkdir -p "$2/bin"; cp "$1/bin/node" "$2/bin/node"; exit 1; }\nexec "$S/sys/mv" "$@"\n' > "$S/bin/mv"; chmod +x "$S/bin/mv"
  install; rm -f "$S/bin/mv"; assert_eq "$rc" 1 "the move failed: the install fails"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "the move failed: no node.ade-new left"
  assert_eq "$(cat "$HOME/.local/node/old" 2>/dev/null)" old "the move failed: ~/.local/node as it was"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v18.19.1 "the move failed: the old node stays"
}
server_node_dangling_old() {   # V7b AC9: ~/.local/node is a dangling link and the last rename fails: the link is put back,
  # nothing beside it
  reset; rm -rf "$S/nowhere"; mkdir -p "$HOME/.local"; ln -s "$S/nowhere" "$HOME/.local/node"
  printf '#!/bin/bash\n[ "$1" = "$HOME/.local/node.ade-new" ] && [ "$2" = "$HOME/.local/node" ] && exit 1\nexec "$S/sys/mv" "$@"\n' > "$S/bin/mv"; chmod +x "$S/bin/mv"
  install; rm -f "$S/bin/mv"; assert_eq "$rc" 1 "the rename failed: the install fails"
  assert_eq "$(readlink "$HOME/.local/node")" "$S/nowhere" "the dangling link is back at ~/.local/node"
  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "nothing beside ~/.local/node"
}
# story V7c: a link that cannot be made is a note; a rerun links a node already there; an old node left is a note.
# present_tools: gitleaks, bun and claude on PATH, so only node is installed (none of them writes to ~/.local/bin);
# absent_tools takes them away again (reset does not)
present_tools() { local c; for c in gitleaks bun claude; do printf '#!/bin/bash\necho x\n' > "$S/bin/$c"; chmod +x "$S/bin/$c"; done; }
absent_tools() { rm -f "$S/bin/gitleaks" "$S/bin/bun" "$S/bin/claude"; }
server_node_links_fail() {   # V7c AC1: ~/.local/bin takes no link, or cannot be made: node in place, the install goes on, a note says so
  local b; reset; present_tools
  mkdir -p "$HOME/.local/bin"; chmod 555 "$HOME/.local/bin"; install; chmod 755 "$HOME/.local/bin"
  assert_eq "$rc" 0 "links refused: $(cat "$S/err")"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "links refused: node in place"
  for b in node npx npm; do grep -q "could not link ~/.local/bin/$b" "$S/err" || fail "a note names ~/.local/bin/$b: $(cat "$S/err")"; done
  rm -rf "$HOME/.local"; mkdir -p "$HOME/.local"; : > "$HOME/.local/bin"; install; absent_tools
  assert_eq "$rc" 0 "no ~/.local/bin: $(cat "$S/err")"; grep -q "could not make ~/.local/bin" "$S/err" || fail "a note: $(cat "$S/err")"
  assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "no ~/.local/bin: node in place"
}
server_node_links_rerun() {   # V7c AC2: V7 placed ~/.local/node and made no links; a rerun says present, downloads nothing, links it
  local b; reset; present_tools; fake_node "$HOME/.local/node" 24.22.3; install; absent_tools
  assert_eq "$rc" 0 "rerun: $(cat "$S/err")"; grep -qx 'node: present' "$S/out" || fail "node present: $(cat "$S/out")"
  grep -q 'nodejs.org' "$S/calls" && fail "a rerun downloads node again: $(grep curl "$S/calls")"
  for b in node npx npm; do assert_eq "$(readlink "$HOME/.local/bin/$b")" "$HOME/.local/node/bin/$b" "a rerun links ~/.local/bin/$b"; done
}
server_node_old_left() {   # V7c AC5: the old node cannot be removed: the new one in place, the install goes on, a note says so
  reset; present_tools; fake_node "$HOME/.local/node" 18.19.1; chmod 555 "$HOME/.local/node/bin"; install
  chmod 755 "$HOME/.local/node.ade-old/bin" "$HOME/.local/node/bin" 2>/dev/null; absent_tools
  assert_eq "$rc" 0 "old node kept: $(cat "$S/err")"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "the new node in place"
  grep -q 'could not remove .*node.ade-old; remove it yourself' "$S/err" || fail "a note: $(cat "$S/err")"
}

ALL="installs_missing_from_fixed_list jobs_wait_for_a_person downloads_verified refuses_root_needs_sudo safety_rows manual_step_printed status_report dry_run_changes_nothing docker_engine"
ALL="$ALL server_node_pinned server_node_install server_node_present server_node_swap server_npx_node_first server_contract_node"
ALL="$ALL server_node_tar_fails server_node_swap_rollback server_node_links server_node_20 server_node_stale"
ALL="$ALL server_node_login_path server_node_move_fails server_node_dangling_old"
ALL="$ALL server_node_links_fail server_node_links_rerun server_node_old_left"
for t in ${@:-$ALL}; do "$t"; done
echo ok
