#!/bin/bash
# Browser automation on the server (story V3, .ade/context/browser.md): bin/browser and its part of bin/server.
# bash tests/test_browser.sh [check ...] runs only the named checks (all of them by default).
# Hermetic: fake Chromium (a Playwright-style install under $HOME/.cache/ms-playwright), Xvfb, x11vnc, websockify and
# npx first on PATH; no browser or display is ever opened, and the only ports are the fakes' own on 127.0.0.1.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
S="$(mktemp -d)"; S="$(cd "$S" && pwd -P)"; mkdir -p "$S/bin" "$S/home" "$S/state"
export HOME="$S/home" AGENT_STATE="$S/state" S AGENT_PLATFORM=linux AGENT_COMPUTER_IMAGE="$S/no-computer"   # no ADE Computer unless a test makes one
unset PLAYWRIGHT_BROWSERS_PATH HUB_BROWSER_VIEW_PORT HUB_BROWSER_VIEW_MINUTES DISPLAY HUB_BROWSER_DESKTOP
trap 'for p in $(cat "$S"/*.pid 2>/dev/null); do kill "$p" 2>/dev/null; done; rm -rf "$S" "$(dirname "$HUB")" "$CLAUDE_HOME" "$(dirname "$AGENT_SYNC_LOG")" "$(dirname "$AGENT_SYNC_LOCK")"' EXIT
bin/new projects/acme >/dev/null; bin/new projects/beta >/dev/null; bin/new projects/ops-x >/dev/null; bin/new ops/x >/dev/null
# each fake records its argv, env and pid, then stays up until killed; $S/<name>-dies makes it exit at once.
# Xvfb writes its display to -displayfd; x11vnc reads and removes its rm: password file; x11vnc and websockify listen
# on 127.0.0.1 at the port they were given (a small python listener), as the real ones do
LISTEN='import socket, sys, time; s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(5); time.sleep(30)'
cat > "$S/bin/Xvfb" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$S/Xvfb.argv"; echo $$ > "$S/Xvfb.pid"; [ -e "$S/Xvfb-dies" ] && exit 1
fd=""; p=""; for a; do [ "$p" = -displayfd ] && fd="$a"; p="$a"; done; [ -n "$fd" ] && eval "echo 99 >&$fd"
exec sleep 30
STUB
cat > "$S/bin/x11vnc" <<STUB
#!/bin/bash
printf '%s\n' "\$@" > "\$S/x11vnc.argv"; echo \$\$ > "\$S/x11vnc.pid"; [ -e "\$S/x11vnc-dies" ] && exit 1
port=""; p=""; for a; do case "\$a" in rm:*) f="\${a#rm:}"; cat "\$f" > "\$S/x11vnc.pw"; rm -f "\$f" ;; esac; [ "\$p" = -rfbport ] && port="\$a"; p="\$a"; done
exec python3 -c '$LISTEN' "\$port"
STUB
cat > "$S/bin/websockify" <<STUB
#!/bin/bash
printf '%s\n' "\$@" > "\$S/websockify.argv"; echo \$\$ > "\$S/websockify.pid"; [ -e "\$S/websockify-dies" ] && exit 1
for a; do case "\$a" in 127.0.0.1:*) port="\${a#127.0.0.1:}"; break ;; esac; done
exec python3 -c '$LISTEN' "\$port"
STUB
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "$S/npx.argv"; printf "%%s\\n" "$PATH" > "$S/npx.path"; printf "%%s\\n" "$*" >> "$S/npx.calls"\n' > "$S/bin/npx"   # PATH: story V7
CH="$HOME/.cache/ms-playwright/chromium-1234/chrome-linux/chrome"
# Chromium: holds SingletonLock (<host>-<pid>) in its profile while up, and writes its disk cache where it is told
make_chromium() { mkdir -p "$(dirname "$CH")"; cat > "$CH" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$S/chrome.argv"; env > "$S/chrome.env"; echo $$ > "$S/chrome.pid"
for a; do case "$a" in --user-data-dir=*) u="${a#*=}" ;; --disk-cache-dir=*) mkdir -p "${a#*=}" && echo x > "${a#*=}/data" ;; esac; done
[ -n "${u:-}" ] && ln -sfn "host-$$" "$u/SingletonLock"; trap '[ -n "${u:-}" ] && rm -f "$u/SingletonLock"; exit 0' TERM EXIT
for i in $(seq 1 120); do [ -e "$S/close-browser" ] && exit 0; sleep 0.25; done
STUB
  chmod +x "$CH"; }
chmod +x "$S"/bin/*; export PATH="$S/bin:$PATH"
conf() { printf '%s\n' "$@" > hub.conf; }
mcp_args() { bin/browser mcp "$1" | python3 -c 'import json, sys; print("\n".join(json.load(sys.stdin)["args"]))'; }
arg_after() { awk -v k="$1" 'p{print; exit} $0==k{p=1}' "$2"; }
alive() { local f; for f in "$@"; do [ -f "$S/$f.pid" ] && kill -0 "$(cat "$S/$f.pid")" 2>/dev/null && return 0; done; return 1; }
free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
P_ACME="$HOME/.config/ade/browser/projects-acme"

server_installs_chromium() {   # AC1
  grep -q 'xvfb x11vnc novnc websockify' bin/server || fail "the server's package list has the view's packages"
  assert_eq "$(bash -c '. bin/lib.sh; browser_mcp_pkg')" "@playwright/mcp@0.0.84" "one pinned Playwright MCP"
  grep -q 'npx -y "$(browser_mcp_pkg)" install-browser --with-deps chromium' bin/server || fail "bin/server installs Chromium with the MCP's own Playwright"
  rm -rf "$HOME/.cache"; bin/browser status > "$S/out" 2>&1; assert_eq "$?" 1 "no Chromium yet"; assert_contains "$S/out" "missing" "status says missing"
  make_chromium; bin/browser status > "$S/out"; assert_eq "$?" 0 "Chromium found"; grep -q "^ready  chromium $CH" "$S/out" || fail "status: $(cat "$S/out")"
  AGENT_PLATFORM=linux bin/server status > "$S/out" 2>&1; grep -q 'browser  *ready' "$S/out" || fail "ade server status shows the browser: $(cat "$S/out")"
}
isolated_by_default() {   # AC2, AC6
  make_chromium; conf '# none'; mcp_args projects/acme > "$S/args"
  grep -qx -- --isolated "$S/args" || fail "isolated by default: $(cat "$S/args")"; grep -qx -- --user-data-dir "$S/args" && fail "no profile by default"
  grep -qx -- --headless "$S/args" && [ "$(arg_after --browser "$S/args")" = chromium ] || fail "headless Chromium"
  assert_eq "$(arg_after --output-dir "$S/args")" "$HUB/projects/acme/reports/browser" "screenshots and downloads in the folder"
  [ -d projects/acme/reports/browser ] || fail "output folder made"
  echo data > projects/acme/reports/browser/download.csv; git check-ignore -q projects/acme/reports/browser/download.csv || fail "browser files never sync to the hub's git"
  rm -f projects/acme/reports/browser/download.csv
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; mcp_args projects/acme > "$S/args"
  assert_eq "$(arg_after --user-data-dir "$S/args")" "$P_ACME" "profile mode per folder"; grep -qx -- --isolated "$S/args" && fail "profile mode is not isolated"
  assert_eq "$(fmode "$P_ACME")" 700 "profile 0700"
  python3 -c 'import json, sys; a = json.load(open(sys.argv[1]))["browser"]["launchOptions"]["args"]; assert "--disk-cache-dir=" + sys.argv[2] + "/cache" in a, a' "$(arg_after --config "$S/args")" "$P_ACME" ||
    fail "the MCP's Chromium keeps its disk cache in the profile"
  mcp_args projects/beta | grep -qx -- --isolated || fail "another folder stays isolated"
  HUB_BROWSER_PROFILE_PROJECTS_BETA=1 bin/browser mcp projects/beta | grep -q user-data-dir && fail "profile mode comes only from hub.conf"
  bin/browser mcp projects/nope >/dev/null 2>&1; assert_eq "$?" 2 "unknown folder"
}
out_dir_stays_in_folder() {   # AC6: no link at any step, checked before anything is made
  conf '# none'; local o; mkdir -p "$S/elsewhere"
  rm -rf projects/acme/reports; ln -s "$S/elsewhere" projects/acme/reports
  bin/browser mcp projects/acme >/dev/null 2> "$S/err"; assert_eq "$?" 1 "reports/ as a link is refused"; assert_contains "$S/err" "link" "says why"
  [ ! -e "$S/elsewhere/browser" ] || fail "nothing is made through the link"; rm -f projects/acme/reports
  mkdir -p projects/acme/reports; ln -s "$S/elsewhere" projects/acme/reports/browser
  bin/browser mcp projects/acme >/dev/null 2> "$S/err"; assert_eq "$?" 1 "reports/browser as a link is refused"; assert_contains "$S/err" "link" "says why"
  bin/browser run projects/acme >/dev/null 2>&1; assert_eq "$?" 1 "run refuses it too"; rm -f projects/acme/reports/browser
  o="$(mcp_args projects/acme | awk 'p{print; exit} $0=="--output-dir"{p=1}')"; assert_eq "$o" "$HUB/projects/acme/reports/browser" "a plain folder is fine"
}
wired_through_folder_mcp() {   # the folder's own MCP server runs bin/browser run <folder>, which execs the pinned Playwright MCP
  make_chromium; conf '# none'; local m=projects/acme/.mcp.json
  [ -f "$m" ] || fail "bin/new writes the folder's MCP override"
  python3 -c 'import json, sys; s = json.load(open(sys.argv[1]))["enabledMcpjsonServers"]; assert "playwright" in s, s' projects/acme/.claude/settings.json || fail "the folder settings turn the override on"
  # as Claude Code starts it in a session there: in the folder, $CLAUDE_PROJECT_DIR the folder (story I1: no hub path)
  effective() { rm -f "$S/npx.argv"; python3 -c 'import json, os, subprocess, sys
s = json.load(open(sys.argv[1]))["mcpServers"]["playwright"]; d = os.path.dirname(os.path.abspath(sys.argv[1]))
sys.exit(subprocess.call([s["command"]] + s["args"], cwd=d, env=dict(os.environ, CLAUDE_PROJECT_DIR=d)))' "$m" || fail "the folder's MCP command ran: $(cat "$m")"; }
  effective; printf -- '-y\n@playwright/mcp@0.0.84\n--browser\nchromium\n--headless\n--isolated\n--output-dir\n%s\n' "$HUB/projects/acme/reports/browser" > "$S/want"
  assert_eq "$(cat "$S/npx.argv")" "$(cat "$S/want")" "the folder's effective MCP command line (isolated)"
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; effective
  assert_eq "$(arg_after --user-data-dir "$S/npx.argv")" "$P_ACME" "profile mode through the override"; grep -qx -- --isolated "$S/npx.argv" && fail "not isolated in profile mode"
  assert_eq "$(arg_after --config "$S/npx.argv")" "$P_ACME/ade-mcp.json" "the disk cache config"
  echo '{"mcpServers": {}}' > "$m"; bin/new --settings projects/acme >/dev/null || fail "bin/new --settings"
  [ -f "$m.bak" ] && grep -q 'bin/browser' "$m" || fail "bin/new --settings re-renders the MCP override: $(cat "$m")"; rm -f "$m.bak"
  python3 -c 'import json, sys; a = json.load(open(sys.argv[1]))["mcpServers"]["playwright"]["args"]; assert a[-1] == "projects/acme" and "bin/browser run" in a[1], a' "$m" || fail "the override names its folder: $(cat "$m")"
  grep -qF "$HUB" "$m" && fail "the override names the hub path: $(cat "$m")"
}
hub_from_own_path() {   # bin/browser never takes another hub from $HUB outside the tests
  conf '# none'; mkdir -p "$S/other/projects/acme"; echo x > "$S/other/projects/acme/ACCESS.md"
  env -u AGENT_PLATFORM_TEST HUB="$S/other" bin/browser mcp projects/acme > "$S/out" 2>&1 || fail "mcp: $(cat "$S/out")"
  grep -q "\"$HUB/projects/acme/reports/browser\"" "$S/out" && [ ! -e "$S/other/projects/acme/reports" ] || fail "the hub comes from bin/browser's own path: $(cat "$S/out")"
  HUB="$S/other" bin/browser mcp projects/acme | grep -q "$S/other/projects/acme/reports/browser" || fail "the test flag lets a test pick the hub"
}
login_tunnelled_view() {   # AC3
  make_chromium; local wp; wp="$(free_port)"; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' "HUB_BROWSER_VIEW_PORT=$wp"; rm -f "$S"/*.argv "$S"/*.pid "$S/close-browser" "$S/x11vnc.pw"
  # the view waits for the Enter, which it reads (a read timeout is not an end of input, in Bash 3.2 too, whose read -t
  # says 1 for both): the Enter's writer finds the view still reading (else its write fails and $S/entered is missing)
  rm -f "$S/entered"; { sleep 6; echo && touch "$S/entered"; } 2>/dev/null | { bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"
    echo $? > "$S/rc"; }; assert_eq "$(cat "$S/rc")" 0 "login: $(cat "$S/err")"
  [ -e "$S/entered" ] || fail "the view closed before Enter: $(cat "$S/out")"
  grep -qx -- -displayfd "$S/Xvfb.argv" || fail "Xvfb picks its own display: $(cat "$S/Xvfb.argv")"
  grep -qx -- -nolisten "$S/Xvfb.argv" && [ "$(arg_after -nolisten "$S/Xvfb.argv")" = tcp ] || fail "Xvfb takes no TCP"
  local xa; xa="$(arg_after -auth "$S/Xvfb.argv")"; [ -n "$xa" ] || fail "Xvfb needs a cookie (-auth)"
  assert_eq "$(arg_after -auth "$S/x11vnc.argv")" "$xa" "x11vnc uses the cookie"; grep -qx "XAUTHORITY=$xa" "$S/chrome.env" && grep -qx "DISPLAY=:99" "$S/chrome.env" || fail "Chromium uses the cookie on the display"
  [ ! -e "$xa" ] || fail "the cookie is gone after the view"
  grep -qx -- -localhost "$S/x11vnc.argv" && grep -qx -- -nevershared "$S/x11vnc.argv" || fail "x11vnc on localhost, one viewer: $(cat "$S/x11vnc.argv")"
  grep -qx -- -shared "$S/x11vnc.argv" && fail "never shared"
  grep -q -- '^rm:' "$S/x11vnc.argv" || fail "one-time password file, read and removed"; [ -s "$S/x11vnc.pw" ] || fail "a password was set"
  grep -qF -- "$(cat "$S/x11vnc.pw")" "$S/x11vnc.argv" && fail "the password is in an argument"
  assert_eq "$(sed -n 3p "$S/websockify.argv")" "127.0.0.1:$wp" "noVNC on 127.0.0.1 only"
  grep -q 'HUB_BROWSER_VIEW_PORT:-6080' bin/browser || fail "the view's port is 6080 by default"
  grep -qx -- "--user-data-dir=$P_ACME" "$S/chrome.argv" && grep -qx -- "--disk-cache-dir=$P_ACME/cache" "$S/chrome.argv" && grep -qx "https://tool.example/login" "$S/chrome.argv" || fail "Chromium on the folder's profile: $(cat "$S/chrome.argv")"
  grep -q "ssh -N -L $wp:127.0.0.1:$wp " "$S/out" && grep -q "http://localhost:$wp/vnc.html" "$S/out" || fail "the tunnel to use: $(cat "$S/out")"
  sleep 0.5; alive Xvfb x11vnc websockify chrome && fail "the view is still up after Enter"
  # closing the browser ends the view
  rm -f "$S"/*.pid; ( sleep 4; touch "$S/close-browser" ) & local tp=$!; sleep 40 | bin/browser login projects/acme https://tool.example/login > "$S/out" 2>&1 &
  local lp=$! i; for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "closing the browser ends the view"; }; sleep 0.5; alive Xvfb x11vnc websockify && fail "the view is still up after the browser closed"
  wait "$tp"   # the closer has run before its file is removed (else it would close the next view)
  rm -f "$S/close-browser"
  # the deadline ends it too (HUB_BROWSER_VIEW_MINUTES, 10 by default)
  grep -q 'HUB_BROWSER_VIEW_MINUTES:-10' bin/browser || fail "a 10 minute view by default"
  rm -f "$S"/*.pid; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' "HUB_BROWSER_VIEW_PORT=$wp" 'HUB_BROWSER_VIEW_MINUTES=0.1'
  sleep 40 | bin/browser login projects/acme https://tool.example/login > "$S/out" 2>&1 & lp=$!
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "the view outlived its deadline"; }; sleep 0.5; alive Xvfb x11vnc websockify chrome && fail "a process outlived the deadline"
  grep -qi "minutes" "$S/out" || fail "says the time ran out: $(cat "$S/out")"
  conf '# none'; bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 2 "profile mode off"; assert_contains "$S/err" "HUB_BROWSER_PROFILE_PROJECTS_ACME=1" "says how"
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; bin/browser login projects/acme 'javascript:alert(1)' >/dev/null 2>&1 </dev/null; assert_eq "$?" 2 "only http(s)"
}
view_fails_closed() {   # AC3: a view that is not fully up prints no password and leaves nothing running
  make_chromium; local wp t; wp="$(free_port)"; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' "HUB_BROWSER_VIEW_PORT=$wp"
  python3 -c "$LISTEN" "$wp" & local busy=$!; sleep 0.5; rm -f "$S"/*.pid
  bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null; assert_eq "$?" 1 "the view's port is taken"
  assert_contains "$S/err" "127.0.0.1:$wp" "names the port"; grep -qi password "$S/out" && fail "no password for a view that never opened"
  alive Xvfb && fail "nothing started on a taken port"; kill "$busy" 2>/dev/null; wait "$busy" 2>/dev/null
  for t in Xvfb x11vnc websockify; do
    rm -f "$S"/*.pid; touch "$S/$t-dies"; bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null; assert_eq "$?" 1 "$t did not come up"
    grep -qi password "$S/out" && fail "no password when $t is down: $(cat "$S/out")"; sleep 0.5; alive Xvfb x11vnc websockify chrome && fail "everything stopped when $t failed"
    rm -f "$S/$t-dies"; done
  true
}
profiles_per_folder() {   # AC4
  make_chromium; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_PROFILE_PROJECTS_BETA=1'
  a="$(mcp_args projects/acme | awk 'p{print; exit} $0=="--user-data-dir"{p=1}')"; b="$(mcp_args projects/beta | awk 'p{print; exit} $0=="--user-data-dir"{p=1}')"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] || fail "each folder its own profile: [$a] [$b]"
  # projects/ops-x and ops/x: two folders, two switches, two profiles
  conf 'HUB_BROWSER_PROFILE_OPS_X=1'; mcp_args projects/ops-x | grep -qx -- --isolated || fail "ops/x's switch leaves projects/ops-x isolated"
  conf 'HUB_BROWSER_PROFILE_OPS_X=1' 'HUB_BROWSER_PROFILE_PROJECTS_OPS_X=1'
  assert_eq "$(mcp_args ops/x | awk 'p{print; exit} $0=="--user-data-dir"{p=1}')" "$HOME/.config/ade/browser/ops-x" "ops/x's profile"
  assert_eq "$(mcp_args projects/ops-x | awk 'p{print; exit} $0=="--user-data-dir"{p=1}')" "$HOME/.config/ade/browser/projects-ops-x" "projects/ops-x's profile"
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_PROFILE_PROJECTS_BETA=1'
  echo cookie > "$a/Cookies"; echo cookie > "$b/Cookies"; mkdir -p "$a/cache"; echo x > "$a/cache/data"
  # a profile Chromium has open is not deleted under it; a stale lock is no obstacle
  sleep 30 & local cp=$!; ln -s "host-$cp" "$a/SingletonLock"
  bin/browser forget projects/acme > "$S/out" 2>&1; assert_eq "$?" 1 "a profile in use is kept"; [ -f "$a/Cookies" ] || fail "the open profile survived"
  kill "$cp"; wait "$cp" 2>/dev/null
  bin/browser forget projects/acme > "$S/out" 2>&1 || fail "forget: $(cat "$S/out")"
  [ ! -e "$a" ] && [ ! -e "$a/cache" ] || fail "acme's profile and cache deleted"; [ -f "$b/Cookies" ] || fail "beta's profile kept"
  [ ! -e "$HOME/.cache/ade/browser" ] || fail "no cache copy outside the profile"
  bin/browser forget projects/acme | grep -q "no profile" || fail "forgetting twice is fine"
  rm -rf "$b"; ln -s "$S" "$b"; bin/browser forget projects/beta >/dev/null 2>&1; assert_eq "$?" 1 "a linked profile is not followed"; [ -d "$S/bin" ] || fail "the link's target survived"; rm -f "$b"
  mkdir -p "$S/real-root/projects-beta"; mv "$HOME/.config/ade/browser" "$S/old-root"; ln -s "$S/real-root" "$HOME/.config/ade/browser"
  bin/browser forget projects/beta >/dev/null 2>&1; assert_eq "$?" 1 "a linked profile root is refused"; [ -d "$S/real-root/projects-beta" ] || fail "nothing deleted through the link"
  rm -f "$HOME/.config/ade/browser"; mv "$S/old-root" "$HOME/.config/ade/browser"
}
ask_first_unchanged() {   # AC5, and the permissions that hold for every browser action and its switches
  local a f; mcp_args projects/acme > "$S/args"
  for a in --allow-unrestricted-file-access --no-sandbox --caps --allowed-origins --blocked-origins --ignore-https-errors; do grep -qx -- "$a" "$S/args" && fail "the hub changes the plugin's rules ($a)"; done
  grep -Eqi 'browser.? plugin.*ask-first' templates/hub/CLAUDE.md && grep -qi 'telegram' templates/hub/CLAUDE.md || fail "the hub rules keep the browser plugin's ask-first rules, asked over Telegram on the server"
  for f in templates/folder-settings.json .claude/settings.json projects/acme/.claude/settings.json; do
    python3 - "$f" <<'PY' || fail "$f: the browser's sign-in and forget, and hub.conf edits ask; profiles are never read (its tools: browser_acts_all_ask)"
import json, sys
p = json.load(open(sys.argv[1]))["permissions"]; ask, deny = p["ask"], p.get("deny", [])
for r in ("Bash(*bin/browser login*)", "Bash(*bin/browser forget*)", "Bash(*ade browser*)", "Bash(*hub.conf*)"):
    assert r in ask, r
assert any(r.startswith("Edit(") and r.endswith("/hub.conf)") for r in ask), "hub.conf edits"
assert "Read(~/.config/ade/browser/**)" in deny, deny
PY
  done
  grep -qi 'policy' .ade/context/browser.md && grep -qi 'same Unix user' .ade/context/browser.md || fail "the contract says folder isolation is policy, not a Unix boundary"
}
printf '#!/bin/bash\n[ ! -e "$S/no-x" ]\n' > "$S/bin/xdpyinfo"; chmod +x "$S/bin/xdpyinfo"   # the display answers, unless $S/no-x
computer() { echo 0.1.0 > "$S/computer"; rm -f "$S/no-x"; export AGENT_COMPUTER_IMAGE="$S/computer" DISPLAY=:1; }   # an ADE Computer's desktop
no_computer() { rm -f "$S/computer" "$S/no-x"; export AGENT_COMPUTER_IMAGE="$S/no-computer"; unset DISPLAY; }
no_view_tools() {   # prints PATH without Xvfb, x11vnc and websockify: the fakes and any real ones (CI runners have Xvfb)
  rm -rf "$S/path"; python3 - "$S/path" <<'PY'
import os, sys
out, keep, n = sys.argv[1], [], 0
for d in os.environ["PATH"].split(":"):
    if not os.path.isdir(d): continue
    if not any(os.path.exists(os.path.join(d, t)) for t in ("Xvfb", "x11vnc", "websockify")): keep.append(d); continue
    n += 1; f = os.path.join(out, str(n)); os.makedirs(f); keep.append(f)
    for e in os.listdir(d):
        if e not in ("Xvfb", "x11vnc", "websockify"): os.symlink(os.path.join(d, e), os.path.join(f, e))
print(":".join(keep))
PY
}
desktop_shows_browser() {   # AC1
  make_chromium; computer; local v
  for v in "on :1" "1 :1.0" "on unix:1"; do set -- $v; conf "HUB_BROWSER_DESKTOP=$1"; export DISPLAY="$2"; mcp_args projects/acme > "$S/args"
    [ -s "$S/args" ] && ! grep -qx -- --headless "$S/args" || fail "a window on the desktop ($v): $(cat "$S/args")"; done
  export DISPLAY=:1; conf 'HUB_BROWSER_DESKTOP=on'; mcp_args projects/acme > "$S/args"
  [ "$(arg_after --browser "$S/args")" = chromium ] && grep -qx -- --isolated "$S/args" || fail "Chromium, isolated by default"
  assert_eq "$(arg_after --output-dir "$S/args")" "$HUB/projects/acme/reports/browser" "files stay in the folder"
  conf 'HUB_BROWSER_DESKTOP=on' 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; mcp_args projects/acme > "$S/args"
  assert_eq "$(arg_after --user-data-dir "$S/args")" "$P_ACME" "profile mode on the desktop"; grep -qx -- --headless "$S/args" && fail "profile mode shows too"
  rm -f "$S/npx.argv"; bin/browser run projects/acme; [ -s "$S/npx.argv" ] || fail "run ran"
  grep -qx -- --headless "$S/npx.argv" && fail "run passes the same arguments"
  no_computer
}
headless_elsewhere() {   # AC2
  make_chromium; conf 'HUB_BROWSER_DESKTOP=on'; local c
  grep -q 'local m=/etc/ade-computer-image;' bin/lib.sh || fail "only the container's marker counts (the tests move it)"
  for c in "none :1" "mark -" "mark localhost:10.0" "mark host:1" "no-x :1"; do set -- $c
    rm -f "$S/computer" "$S/no-x"; [ "$1" = none ] || echo 0.1.0 > "$S/computer"; [ "$1" = no-x ] && touch "$S/no-x"
    export AGENT_COMPUTER_IMAGE="$S/computer"; if [ "$2" = - ]; then unset DISPLAY; else export DISPLAY="$2"; fi
    mcp_args projects/acme | grep -qx -- --headless || fail "headless: $c"; done
  if command -v timeout >/dev/null 2>&1; then computer; printf '#!/bin/bash\nsleep 30\n' > "$S/bin/xdpyinfo"; t0=$SECONDS
    mcp_args projects/acme | grep -qx -- --headless || fail "headless: a display that never answers"
    [ $((SECONDS - t0)) -lt 10 ] || fail "a display that never answers: mcp waited $((SECONDS - t0)) s"
    printf '#!/bin/bash\n[ ! -e "$S/no-x" ]\n' > "$S/bin/xdpyinfo"; fi
  computer; for c in '# none' 'HUB_BROWSER_DESKTOP=off' 'HUB_BROWSER_DESKTOP=0' 'HUB_BROWSER_DESKTOP=ON'; do conf "$c"
    mcp_args projects/acme 2> "$S/err" | grep -qx -- --headless || fail "headless: $c"; done
  assert_contains "$S/err" "must be on or off" "a value other than on or off (1 or 0) is refused"
  no_computer
}
desktop_from_conf_only() {   # AC3
  make_chromium; computer; conf '# none'; local o l
  o="$(HUB_BROWSER_DESKTOP=on bin/browser mcp projects/acme)" && [ -n "$o" ] || fail "mcp ran"
  grep -q -- --headless <<<"$o" || fail "the environment does not set HUB_BROWSER_DESKTOP"
  mkdir -p .local   # the forms tests/test_paste_guard.sh:179 checks for its own switch
  for l in 'HUB_BROWSER_DESKTOP=on' 'readonly HUB_BROWSER_DESKTOP=on' 'hub_policy_vars() { echo X; }; HUB_BROWSER_DESKTOP=on' 'unset() { :; }; HUB_BROWSER_DESKTOP=on' \
      'declare -rx HUB_BROWSER_DESKTOP=on' 'env() { printf on; }' '/usr/bin/env() { printf on; }' 'BROWSER_DESKTOP_SW=on'; do
    echo "$l" > .local/hub.conf; o="$(bin/browser mcp projects/acme 2>/dev/null)"
    [ -n "$o" ] && grep -q -- --headless <<<"$o" || fail ".local/hub.conf does not set it ($l)"; done
  rm -f .local/hub.conf; conf 'HUB_BROWSER_DESKTOP=on'
  # outside the tests the marker is /etc/ade-computer-image, whatever AGENT_COMPUTER_IMAGE says (skipped on an ADE Computer)
  if [ -e /etc/ade-computer-image ]; then echo "skip: desktop_from_conf_only's last check (on an ADE Computer)" >&2
  else o="$(env -u AGENT_PLATFORM_TEST bin/browser mcp projects/acme)" && grep -q -- --headless <<<"$o" ||
    fail "AGENT_COMPUTER_IMAGE counts only with the test flag"; fi
  no_computer
}
login_on_desktop() {   # AC4
  make_chromium; computer; local np t wp busy ag; wp="$(free_port)"   # the switch is off: login uses the desktop anyway
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' "HUB_BROWSER_VIEW_PORT=$wp"; rm -f "$S"/*.argv "$S"/*.env "$S"/*.pid "$S/close-browser" "$S/entered"
  python3 -c "$LISTEN" "$wp" & busy=$!; sleep 0.5   # the view's port is taken, as on an ADE Computer
  python3 -c 'import time; time.sleep(30)' --remote-debugging-pipe & ag=$!   # an agent's browser, as Playwright starts it
  np="$(no_view_tools)"   # the desktop needs none of them
  { sleep 3; echo && touch "$S/entered"; } 2>/dev/null | { PATH="$np" bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"
    echo $? > "$S/rc"; }
  kill "$busy" "$ag" 2>/dev/null; wait "$busy" "$ag" 2>/dev/null
  assert_eq "$(cat "$S/rc")" 0 "login on the desktop: $(cat "$S/err")"; [ -e "$S/entered" ] || fail "it waited for Enter"
  grep -qx "DISPLAY=:1" "$S/chrome.env" || fail "Chromium on the computer's own display"
  grep -qx -- "--user-data-dir=$P_ACME" "$S/chrome.argv" && grep -qx -- "--disk-cache-dir=$P_ACME/cache" "$S/chrome.argv" &&
    grep -qx "https://tool.example/login" "$S/chrome.argv" || fail "the folder's profile: $(cat "$S/chrome.argv")"
  grep -qx -- "--class=ade-sign-in" "$S/chrome.argv" && grep -qx -- "--window-name=ADE sign-in: projects/acme" "$S/chrome.argv" ||
    fail "login's window is marked: $(cat "$S/chrome.argv")"
  for t in Xvfb x11vnc websockify; do [ -e "$S/$t.argv" ] && fail "$t started on the desktop"; done
  grep -qi -E 'password|ssh -N|vnc\.html' "$S/out" && fail "no password, tunnel or view address: $(cat "$S/out")"
  assert_contains "$S/out" "desktop" "says where it opened"
  assert_contains "$S/out" "ADE sign-in: projects/acme" "names its window"
  assert_contains "$S/out" "agents are browsing" "warns that an agent's window can take the keyboard"
  sleep 0.5; alive chrome && fail "Enter closes Chromium"
  no_computer
}
login_desktop_ends() {   # AC5
  make_chromium; computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; rm -f "$S"/*.argv "$S"/*.env "$S"/*.pid "$S/close-browser"
  local np tp lp i t; np="$(no_view_tools)"
  # the fakes of Xvfb, x11vnc and websockify stay on PATH this time: none of them starts. Closed after 7 s (within 5 s fails)
  ( sleep 7; touch "$S/close-browser" ) & tp=$!; sleep 40 | bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1 & lp=$!
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "closing the browser ends it"; }; wait "$tp"; rm -f "$S/close-browser"
  grep -qx "DISPLAY=:1" "$S/chrome.env" || fail "it opened on the desktop: $(cat "$S/out")"
  for t in Xvfb x11vnc websockify; do [ -e "$S/$t.argv" ] && fail "$t started on the desktop (its fake was on PATH)"; done
  assert_contains "$S/out" "browser: closed;" "says it was closed"
  rm -f "$S"/*.env "$S"/*.pid; ( sleep 7; touch "$S/close-browser" ) & tp=$!   # an end of input does not close it
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1 < /dev/null & lp=$!
  sleep 3; kill -0 "$lp" 2>/dev/null || fail "an end of input closed it on the desktop: $(cat "$S/out")"
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "after an end of input, closing the browser ends it"; }; wait "$tp"; rm -f "$S/close-browser"
  assert_contains "$S/out" "close the browser to end it" "with no terminal, it says to close the browser"
  mkdir -p "$S/pg"; printf '#!/bin/bash\n[ -e "$S/agents" ]\n' > "$S/pg/pgrep"; chmod +x "$S/pg/pgrep"
  { sleep 2; echo; } | PATH="$S/pg:$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1
  grep -q "agents are browsing" "$S/out" && fail "no agent browsing: no warning: $(cat "$S/out")"
  touch "$S/agents"; { sleep 2; echo; } | PATH="$S/pg:$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1
  rm -f "$S/agents"; assert_contains "$S/out" "agents are browsing" "an agent browsing: the warning"
  rm -f "$S"/*.env "$S"/*.pid; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_VIEW_MINUTES=0.1'
  sleep 40 | PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1 & lp=$!
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "it outlived its deadline"; }; sleep 0.5; alive chrome && fail "Chromium outlived the deadline"
  assert_contains "$S/out" "is open on" "it opened on the desktop"
  assert_contains "$S/out" "closed after 0.1 minutes (HUB_BROWSER_VIEW_MINUTES)" "says the time ran out"
  no_computer
}
login_desktop_fails_closed() {   # AC6
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; mkdir -p "$(dirname "$CH")"; local np; np="$(no_view_tools)"
  printf '#!/bin/bash\nexit 1\n' > "$CH"; chmod +x "$CH"
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null; assert_eq "$?" 1 "Chromium did not start"
  assert_contains "$S/err" "did not start on this computer's desktop" "says why"; grep -q "is open on" "$S/out" && fail "says nothing opened: $(cat "$S/out")"
  printf '#!/bin/bash\nsleep 2\n' > "$CH"   # it starts, then stops within 5 s
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null; assert_eq "$?" 1 "Chromium stopped at once"
  assert_contains "$S/err" "stopped right after it started" "says why"
  make_chromium; no_computer
}
login_desktop_refusals() {   # AC7
  make_chromium; computer; conf '# none'; local np d st; np="$(no_view_tools)"
  bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 2 "profile mode off"
  assert_contains "$S/err" "HUB_BROWSER_PROFILE_PROJECTS_ACME=1" "says how"
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; bin/browser login projects/acme 'javascript:alert(1)' >/dev/null 2>&1 </dev/null; assert_eq "$?" 2 "only http(s)"
  ( umask 077; mkdir -p "$P_ACME" ); ln -sfn "host-$$" "$P_ACME/SingletonLock"; rm -f "$S/chrome.pid"
  PATH="$np" bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 1 "the profile is open"
  assert_contains "$S/err" "is open in Chromium" "says why"; [ -e "$S/chrome.pid" ] && fail "no second Chromium on an open profile"; rm -f "$P_ACME/SingletonLock"
  for d in localhost:10.0 :1; do [ "$d" = :1 ] && touch "$S/no-x"   # a forwarded display; a local one no X server answers
    DISPLAY="$d" bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null
    assert_eq "$?" 1 "no local display ($d)"; assert_contains "$S/err" "login opens on its desktop" "says why"
    [ -e "$S/chrome.pid" ] && fail "no Chromium without a local display ($d)"; done; rm -f "$S/no-x"
  # an agent opens the profile as login starts: Chromium hands the page to the agent's window (login's exits, or stays)
  printf '#!/bin/bash\nfor a; do case "$a" in --user-data-dir=*) ln -sfn "host-%s" "${a#*=}/SingletonLock" ;; esac; done\n[ -z "${STAY:-}" ] || sleep 5\n' "$$" > "$CH"
  for st in "" 1; do STAY="$st" PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null
    assert_eq "$?" 1 "the page went to another Chromium (STAY=$st)"; assert_contains "$S/err" "do not sign in" "says not to sign in there"
    grep -q "is open on" "$S/out" && fail "says nothing opened: $(cat "$S/out")"; rm -f "$P_ACME/SingletonLock"; done
  make_chromium; no_computer
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_VIEW_PORT=80x'   # off the desktop, a bad view port is exit 2
  bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 2 "a bad HUB_BROWSER_VIEW_PORT"
  assert_contains "$S/err" "must be a port number" "says why"
}
login_desktop_late_handoff() {   # the page went to another Chromium after the 1 s check: login still says not to sign in
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np; np="$(no_view_tools)"; mkdir -p "$(dirname "$CH")"; ( umask 077; mkdir -p "$P_ACME" )
  printf '#!/bin/bash\nfor a; do case "$a" in --user-data-dir=*) u="${a#*=}" ;; esac; done\nsleep 1.5; ln -sfn "host-%s" "$u/SingletonLock"\n' "$$" > "$CH"; chmod +x "$CH"
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" < /dev/null; assert_eq "$?" 1 "a late handoff"
  assert_contains "$S/err" "do not sign in" "a late handoff: says not to sign in there"; rm -f "$P_ACME/SingletonLock"; make_chromium; no_computer
}
login_desktop_stale_lock() {   # a lock naming a dead process is not another Chromium
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np dp; np="$(no_view_tools)"; mkdir -p "$(dirname "$CH")"; ( umask 077; mkdir -p "$P_ACME" )
  sh -c 'exit 0' & dp=$!; wait "$dp"; ln -sfn "host-$dp" "$P_ACME/SingletonLock"   # stale: Chromium replaces it as it starts
  printf '#!/bin/bash\necho $$ > "$S/chrome.pid"\nfor a; do case "$a" in --user-data-dir=*) u="${a#*=}" ;; esac; done\nsleep 1.5; ln -sfn "host-$$" "$u/SingletonLock"\nsleep 8\n' > "$CH"; chmod +x "$CH"
  { sleep 4; echo; } | PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err"; assert_eq "$?" 0 "a stale lock: $(cat "$S/err")"
  rm -f "$P_ACME/SingletonLock"; make_chromium; no_computer
}
login_desktop_refusal_stops_chromium() {   # a refused login stops its own Chromium
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np; np="$(no_view_tools)"; mkdir -p "$(dirname "$CH")"; ( umask 077; mkdir -p "$P_ACME" )
  printf '#!/bin/bash\necho $$ > "$S/chrome.pid"\nfor a; do case "$a" in --user-data-dir=*) ln -sfn "host-%s" "${a#*=}/SingletonLock" ;; esac; done\nsleep 5\n' "$$" > "$CH"; chmod +x "$CH"
  PATH="$np" bin/browser login projects/acme https://tool.example/ > /dev/null 2>&1 < /dev/null; assert_eq "$?" 1 "refused"
  sleep 0.5; alive chrome && fail "the refused login's Chromium is left running"; rm -f "$P_ACME/SingletonLock"; make_chromium; no_computer
}
contract_says_desktop() {   # AC8
  grep -q '^## On an ADE Computer (story V6)' .ade/context/browser.md && grep -q 'HUB_BROWSER_DESKTOP' .ade/context/browser.md &&
    grep -q 'forwarded `host:N` never counts' .ade/context/browser.md && grep -q 'Never sign in, or type a secret' .ade/context/browser.md &&
    grep -q '"ADE sign-in: <folder>"' .ade/context/browser.md && grep -q 'first stop the agents' .ade/context/browser.md &&
    grep -q 'never in your window' templates/hub/CLAUDE.md && grep -q 'HUB_BROWSER_DESKTOP' .ade/context/per-machine.md ||
    fail "the contract, the hub rules and per-machine say when the browser shows on the desktop and where to sign in"
}
login_desktop_sandbox() {   # AC9
  make_chromium; computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np r; np="$(no_view_tools)"; mkdir -p "$S/ns"
  for r in 1 0; do printf '#!/bin/bash\nexit %s\n' "$r" > "$S/ns/unshare"; chmod +x "$S/ns/unshare"; rm -f "$S/chrome.argv" "$S"/*.pid
    { sleep 2; echo; } | PATH="$S/ns:$np" bin/browser login projects/acme https://tool.example/ >/dev/null 2>&1
    [ -s "$S/chrome.argv" ] || fail "Chromium started (unshare exits $r)"
    if [ "$r" = 1 ]; then grep -qx -- --no-sandbox "$S/chrome.argv" || fail "no user namespace: --no-sandbox"
    else grep -qx -- --no-sandbox "$S/chrome.argv" && fail "a user namespace: the sandbox stays on"; fi; done
  no_computer
}
desktop_on_for_new_hubs() {   # AC10 (the new hub's value: tests/test_init.sh, below)
  grep -q 'HUB_BROWSER_DESKTOP' templates/hub.conf.defaults && fail "not in hub.conf.defaults: an update never turns it on in an existing hub"
  grep -q '^HUB_BROWSER_DESKTOP=on$' bin/init || fail "bin/init writes it on for a new hub"
}

# story V9a: the pinned Playwright MCP's own tools/list, saved from the package: {comment, package, tools: [{name, readOnly}]}
TOOLS=tests/fixtures/playwright-mcp-tools.json
SETTINGS3="templates/folder-settings.json .claude/settings.json projects/acme/.claude/settings.json"
# browser_rules acts|reads|unsafe <settings.json>: one V9a check of the fixture's tools against the file's ask and deny,
# for both server names (the folder's own playwright server, the browser plugin's)
browser_rules() { python3 - "$1" "$2" "$TOOLS" <<'PY'
import json, sys
check, f, fx = sys.argv[1:4]
p = json.load(open(f))["permissions"]; ask, deny = p.get("ask", []), p.get("deny", [])
tools = json.load(open(fx))["tools"]
FREE = {"browser_navigate", "browser_navigate_back", "browser_tabs"}   # ask only in a folder on the person's own browser (V9)
SRV = ("playwright", "plugin_browser_playwright")
assert FREE <= {t["name"] for t in tools if not t["readOnly"]}, "the three free tools are acts of this pin"
for t in tools:
    for srv in SRV:
        rule = "mcp__%s__%s" % (srv, t["name"])
        if check == "acts" and not t["readOnly"]:
            if t["name"] in FREE: assert rule not in ask and rule not in deny, "free in every folder made today: " + rule
            else: assert rule in ask or rule in deny, "an act that neither asks nor is denied: " + rule
        if check == "reads" and t["readOnly"]: assert rule not in ask and rule not in deny, "looking never asks: " + rule
if check == "unsafe":
    for srv in SRV: assert "mcp__%s__browser_run_code_unsafe" % srv in deny, "run_code_unsafe is not denied: " + srv
PY
}
browser_acts_all_ask() {   # V9a AC1: every act of the pinned MCP asks or is denied; navigate, navigate_back and tabs stay free
  local f; for f in $SETTINGS3; do browser_rules acts "$f" || fail "$f: every browser act asks or is denied, but navigate, navigate_back and tabs"; done
}
browser_reads_never_ask() {   # V9a AC2: no read-only tool of the pinned MCP is in ask or deny
  local f; for f in $SETTINGS3; do browser_rules reads "$f" || fail "$f: a read-only browser tool asks or is denied"; done
}
run_code_unsafe_denied() {   # V9a AC3: browser_run_code_unsafe is denied for both server names
  local f; for f in $SETTINGS3; do browser_rules unsafe "$f" || fail "$f: browser_run_code_unsafe is denied"; done
}
tools_fixture_matches_pin() {   # V9a AC4: the fixture comes from the pinned package; a new pin without a new fixture fails
  [ -f "$TOOLS" ] || fail "no $TOOLS (the pinned Playwright MCP's tools/list)"
  assert_eq "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["package"])' "$TOOLS")" "$(bash -c '. bin/lib.sh; browser_mcp_pkg')" "the fixture is the pinned package's tools/list (save it again with the command in its comment)"
  python3 - "$TOOLS" <<'PY' || fail "$TOOLS: one row per tool (its name and readOnly flag) and, in its comment, the command that saves it again"
import json, sys
d = json.load(open(sys.argv[1])); n = [t["name"] for t in d["tools"]]
assert n and len(n) == len(set(n)), n
assert all(set(t) == {"name", "readOnly"} and t["name"].startswith("browser_") and isinstance(t["readOnly"], bool) for t in d["tools"]), d["tools"]
assert list(d)[0] == "comment" and "tools/list" in d["comment"] and "browser_mcp_pkg" in d["comment"], d.get("comment")
PY
}
folder_settings_rerendered() {   # V9a AC5: a folder made from the template before V9a gets its rules from bin/new --settings, with a .bak
  local f=projects/old-rules; local s="$f/.claude/settings.json"
  bin/new "$f" >/dev/null || fail "bin/new $f"
  # its settings as the template before V9a rendered them: the same file without V9a's 16 rules
  python3 - "$s" <<'PY' || fail "could not write $s as before V9a"
import json, sys
d = json.load(open(sys.argv[1])); p = d["permissions"]
t = ["browser_" + x for x in ("drag", "drop", "hover", "handle_dialog", "close", "resize", "emulate_media", "run_code_unsafe")]
v9a = {"mcp__%s__%s" % (srv, x) for srv in ("playwright", "plugin_browser_playwright") for x in t}
p["ask"] = [r for r in p["ask"] if r not in v9a]; p["deny"] = [r for r in p["deny"] if r not in v9a]
open(sys.argv[1], "w").write(json.dumps(d, indent=2) + "\n")
PY
  cp "$s" "$S/old-settings.json"; browser_rules acts "$s" 2>/dev/null && fail "the settings before V9a already have its rules"
  bin/new --settings "$f" >/dev/null || fail "bin/new --settings $f"
  cmp -s "$s.bak" "$S/old-settings.json" || fail "bin/new --settings keeps the old settings as $s.bak"
  for c in acts reads unsafe; do browser_rules "$c" "$s" || fail "$s after bin/new --settings: the new rules ($c)"; done
  # bin/update brings the same 16 rules to such a folder (its settings merge, templates/owned-paths), after the owner's yes
  python3 - bin/update.py "$S/old-settings.json" "$s" <<'PY' || fail "bin/update's settings merge adds V9a's rules to a folder from before it"
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("upd", sys.argv[1]); u = importlib.util.module_from_spec(spec); spec.loader.exec_module(u)
old, new = json.load(open(sys.argv[2])), json.load(open(sys.argv[3]))
m, ch = u.settings_delta(old, old, new, 2)
srt = lambda d: dict(d, permissions={k: sorted(v) for k, v in d["permissions"].items()})   # the merge appends what it adds
assert srt(m) == srt(new), m
want = {("+", "permissions." + k, r) for k in ("ask", "deny") for r in set(new["permissions"][k]) - set(old["permissions"][k])}
assert set(ch) == want and len(want) == 16, (ch, want)
PY
  grep -qF 'WHY+=("a change to templates/folder-settings.json")' bin/update || fail "bin/update waits for the owner's yes to a folder-settings change"
}
browser_run_node_first() {   # V7 AC6: on Linux, run execs npx with ~/.local/node/bin first when its node is there
  make_chromium; conf '# none'; rm -rf "$HOME/.local/node" "$S/npx.path"
  AGENT_PLATFORM=linux bin/browser run projects/acme 2> "$S/err" || fail "run: $(cat "$S/err")"
  assert_eq "$(cat "$S/npx.path")" "$PATH" "Linux with no ~/.local/node: PATH unchanged"
  mkdir -p "$HOME/.local/node/bin"; printf '#!/bin/bash\n' > "$HOME/.local/node/bin/node"; chmod +x "$HOME/.local/node/bin/node"; rm -f "$S/npx.path"
  AGENT_PLATFORM=linux bin/browser run projects/acme 2> "$S/err" || fail "run: $(cat "$S/err")"
  assert_eq "$(cat "$S/npx.path")" "$HOME/.local/node/bin:$PATH" "Linux: ~/.local/node/bin first"
  grep -qx -- '@playwright/mcp@0.0.84' "$S/npx.argv" || fail "still the pinned MCP: $(cat "$S/npx.argv")"
  rm -f "$S/npx.path"; AGENT_PLATFORM=macos bin/browser run projects/acme 2> "$S/err" || fail "run: $(cat "$S/err")"
  assert_eq "$(cat "$S/npx.path")" "$PATH" "macOS: PATH unchanged"
  rm -rf "$HOME/.local/node"
}

browser_macos_and_autoinstall() {   # macOS finds Playwright's Chromium; run and install always make sure it is there
  conf '# none'; rm -rf "$HOME/.cache" "$HOME/Library"; rm -f "$S/npx.calls"
  local M="$HOME/Library/Caches/ms-playwright/chromium-1252/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  AGENT_PLATFORM=macos bin/browser status > "$S/out" 2>&1; assert_eq "$?" 1 "macOS: no Chromium yet"
  mkdir -p "$(dirname "$M")"; printf '#!/bin/bash\n' > "$M"; chmod +x "$M"
  AGENT_PLATFORM=macos bin/browser status > "$S/out" 2>&1; assert_eq "$?" 0 "macOS: Chromium found in ~/Library/Caches"
  grep -qx "ready  chromium $M" "$S/out" || fail "macOS status: $(cat "$S/out")"
  AGENT_PLATFORM=macos bin/browser run projects/acme 2> "$S/err" || fail "run: $(cat "$S/err")"
  grep -q install-browser "$S/npx.calls" && fail "Chromium is there: no install: $(cat "$S/npx.calls")"
  rm -rf "$HOME/Library" "$S/npx.calls"
  AGENT_PLATFORM=macos bin/browser run projects/acme 2> "$S/err" || fail "run: $(cat "$S/err")"
  assert_eq "$(sed -n 1p "$S/npx.calls")" "-y @playwright/mcp@0.0.84 install-browser chromium" "run installs a missing Chromium first"
  sed -n 2p "$S/npx.calls" | grep -q -- '--browser chromium' || fail "then starts the MCP: $(cat "$S/npx.calls")"
  rm -f "$S/npx.calls"; AGENT_PLATFORM=macos bin/browser install > "$S/out" 2>&1 || fail "install: $(cat "$S/out")"
  assert_eq "$(cat "$S/npx.calls")" "-y @playwright/mcp@0.0.84 install-browser chromium" "bin/browser install"
  bin/browser bogus 2> "$S/err"; assert_eq "$?" 2 "unknown command still usage"
}
browser_macos_login_window() {   # macOS: login opens a real Chromium window on the folder's profile; no Xvfb, VNC or view
  make_chromium; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_VIEW_MINUTES=1'; rm -rf "$HOME/Library"; rm -f "$S"/*.argv "$S"/*.pid "$S/close-browser" "$S/rc"
  local M="$HOME/Library/Caches/ms-playwright/chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  mkdir -p "$(dirname "$M")"; cp "$CH" "$M"
  { sleep 2; touch "$S/close-browser"; } & local w=$!
  AGENT_PLATFORM=macos HUB_BROWSER_VIEW_MINUTES=1 bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"; assert_eq "$?" 0 "macOS login: $(cat "$S/err")"; wait "$w"
  grep -qx -- "--user-data-dir=$P_ACME" "$S/chrome.argv" && grep -qx "https://tool.example/login" "$S/chrome.argv" || fail "Chromium on the folder's profile: $(cat "$S/chrome.argv")"
  [ -e "$S/Xvfb.argv" ] || [ -e "$S/x11vnc.argv" ] || [ -e "$S/websockify.argv" ] && fail "no Xvfb, x11vnc or websockify on macOS"
  grep -q "^DISPLAY=" "$S/chrome.env" && fail "no private display"
  # a killed login takes its Chromium with it, so the profile is free again
  rm -f "$S/close-browser" "$S"/*.pid "$S/chrome.argv"
  AGENT_PLATFORM=macos bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err" & local l=$! c="" i
  for i in $(seq 1 40); do [ -s "$S/chrome.argv" ] && c="$(pgrep -P "$l" -f "user-data-dir=$P_ACME")" && [ -n "$c" ] && break; sleep 0.25; done
  [ -n "$c" ] || fail "the login did not start Chromium: $(cat "$S/err")"
  kill -TERM "$l"; wait "$l" 2>/dev/null; for i in $(seq 1 20); do kill -0 "$c" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$c" 2>/dev/null && { kill "$c"; fail "a killed login left Chromium open on the profile"; }
  # no Chromium yet: login installs it first, and says so when that fails
  rm -rf "$HOME/Library" "$S/npx.calls"
  AGENT_PLATFORM=macos bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "macOS login: the install brought no Chromium"
  assert_eq "$(cat "$S/npx.calls" 2>/dev/null)" "-y @playwright/mcp@0.0.84 install-browser chromium" "macOS login installs a missing Chromium"
  grep -q "bin/server install" "$S/err" && fail "bin/server install is Ubuntu's advice, not a Mac's: $(cat "$S/err")"
  rm -f "$S/close-browser"; conf '# none'; AGENT_PLATFORM=macos bin/browser login projects/acme https://tool.example/login 2> "$S/err"; assert_eq "$?" 2 "profile mode off: still refused"
}
browser_macos_login_fails_closed() {   # macOS: a Chromium that fails, or hands the page to another one, is never "saved"
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_VIEW_MINUTES=1'; rm -rf "$HOME/Library"; ( umask 077; mkdir -p "$P_ACME" ); rm -f "$P_ACME/SingletonLock"
  local M="$HOME/Library/Caches/ms-playwright/chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing" stay
  mkdir -p "$(dirname "$M")"; printf '#!/bin/bash\nexit 21\n' > "$M"; chmod +x "$M"
  AGENT_PLATFORM=macos bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "Chromium failed: $(cat "$S/out")"
  assert_contains "$S/err" "Chromium stopped with an error" "says Chromium failed"; grep -q "is saved" "$S/out" && fail "a failed Chromium saved nothing: $(cat "$S/out")"
  # an agent's Chromium took the profile after the check (its lock names another live process): ours exits 0, or stays
  for stay in 0 30; do
    printf '#!/bin/bash\necho $$ > "$S/chrome.pid"\nfor a; do case "$a" in --user-data-dir=*) ln -sfn "host-%s" "${a#*=}/SingletonLock" ;; esac; done\n[ %s = 0 ] || exec sleep %s\n' "$$" "$stay" "$stay" > "$M"
    AGENT_PLATFORM=macos HUB_BROWSER_VIEW_MINUTES=0.1 bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "another Chromium has the page (stay $stay): $(cat "$S/out")"
    assert_contains "$S/err" "do not sign in" "says not to sign in there"; grep -q "is saved" "$S/out" && fail "nothing was saved: $(cat "$S/out")"
    alive chrome && fail "the refused login's Chromium is left running"; rm -f "$P_ACME/SingletonLock"; done
  rm -rf "$HOME/Library"
}
ALL="server_installs_chromium browser_macos_and_autoinstall browser_macos_login_window browser_macos_login_fails_closed isolated_by_default out_dir_stays_in_folder wired_through_folder_mcp hub_from_own_path login_tunnelled_view view_fails_closed profiles_per_folder ask_first_unchanged browser_acts_all_ask browser_reads_never_ask run_code_unsafe_denied tools_fixture_matches_pin folder_settings_rerendered browser_run_node_first
  desktop_shows_browser headless_elsewhere desktop_from_conf_only login_on_desktop login_desktop_ends login_desktop_fails_closed
  login_desktop_refusals login_desktop_late_handoff login_desktop_stale_lock login_desktop_refusal_stops_chromium
  contract_says_desktop login_desktop_sandbox desktop_on_for_new_hubs"
for t in ${@:-$ALL}; do "$t"; done
echo ok
