# V7: on Linux, the hub's browser runs on node 20 or newer, from nodejs.org

Status: **Approved (2026-12-06)**: the owner's "yes" to "Approve A54 and V7?". From the review of ade-cli's A53 fix
round (item 1); the owner asked for this story: "a53 stories yes" (2026-12-06). It also takes the gap A53 left to ade-brain: `bin/server install` installs apt's
`nodejs`.

Risk: **high** (it downloads and installs a program on the hub's server). Review: the build's thorough review plus one
adversarial pass, on the stronger model; at most one fix round. Verification: `bash tests/run.sh` (docs/architecture.md).

## Why
- The pinned Playwright MCP (`@playwright/mcp@0.0.84`, Playwright 1.65) needs node 20. On an older node it stops:
  "Playwright requires Node.js 20 or higher".
- `bin/server install` installs Ubuntu's `nodejs` (12 on 22.04, 18 on 24.04), so its own Chromium step (npx) fails on
  a fresh Ubuntu.
- ade (A53) now puts node 24.22.3 from nodejs.org into `~/.local/node` on Linux, and puts it first for what ade starts.
  The hub's systemd units set their own PATH without it. A Telegram session (`bin/chat start`, run by the chat unit)
  starts the browser through `bin/browser run`, which runs `npx` from that PATH: it gets apt's node 18, or none.

## Defaults (coordinator)
1. **node joins `bin/server`'s pinned tools**, the same way as gitleaks and bun: node 24.22.3, the `.tar.gz` for x64
   or arm64 from nodejs.org over https, its sha256 pinned in `bin/server`, unpacked into `~/.local/node`. The version
   is ade's `NODE_VERSION` (A53) and ade-computer's `image/versions.env`; the sha256s are ade's (the same `.tar.gz`
   files). A version change changes all three.
2. **Present means node 20 or newer, with npx.** A node like that anywhere on PATH is left alone, as with the other
   tools. An older one (apt's) counts as missing. apt's `nodejs` is never removed.
3. **apt's `nodejs` and `npm` leave the package list.**
4. **The swap is A53's:** the new folder goes beside `~/.local/node`, an existing one is moved aside and removed only
   once the new one is in place. A cut-off run never leaves a half folder.
5. **One helper puts `~/.local/node/bin` first, on Linux only:** `bin/browser run` and `bin/server install` call it.
   The systemd units' PATH also starts with it.
6. **Units already installed are not rewritten.** `bin/browser run` sets its own PATH, so the browser works without
   them. They take the new PATH at the next `bin/schedule install` (`bin/server install` runs it when a job is absent).
7. **The Mac is unchanged.** Its launchd PATH has `/opt/homebrew/bin` and `/usr/local/bin`, where brew's node is.

## The change (lines on main, 8cab388)
### 1. node, pinned (Defaults 1 and 3)
`bin/server:39` and `bin/server:43`
```
server_packages() { echo "git python3 tmux gh age curl ca-certificates nodejs npm ufw unattended-upgrades xvfb x11vnc novnc websockify"; }
server_pin() { case "$1" in gitleaks) echo 8.30.1 ;; bun) echo 1.3.9 ;; claude) echo 2.1.330 ;; *) return 1 ;; esac; }
```
```diff
-server_packages() { echo "git python3 tmux gh age curl ca-certificates nodejs npm ufw unattended-upgrades xvfb x11vnc novnc websockify"; }
+server_packages() { echo "git python3 tmux gh age curl ca-certificates ufw unattended-upgrades xvfb x11vnc novnc websockify"; }
-server_pin() { case "$1" in gitleaks) echo 8.30.1 ;; bun) echo 1.3.9 ;; claude) echo 2.1.330 ;; *) return 1 ;; esac; }
+server_pin() { case "$1" in gitleaks) echo 8.30.1 ;; bun) echo 1.3.9 ;; claude) echo 2.1.330 ;; node) echo 24.22.3 ;; *) return 1 ;; esac; }
```
`bin/server:47-50`
```
server_url() { local v; v="$(server_pin "$1")"; case "$1" in
    gitleaks) echo "https://github.com/gitleaks/gitleaks/releases/download/v$v/gitleaks_${v}_linux_$2.tar.gz" ;;
    bun) echo "https://github.com/oven-sh/bun/releases/download/bun-v$v/$(bun_build "$2").zip" ;;
    claude) echo "https://downloads.claude.ai/claude-code-releases/$v/linux-$2/claude" ;; esac; }
```
```diff
-    claude) echo "https://downloads.claude.ai/claude-code-releases/$v/linux-$2/claude" ;; esac; }
+    claude) echo "https://downloads.claude.ai/claude-code-releases/$v/linux-$2/claude" ;;
+    node) echo "https://nodejs.org/dist/v$v/node-v$v-linux-$2.tar.gz" ;; esac; }
```
`bin/server:52-53` and `bin/server:63-65`
```
# server_sha <tool> <arch>: the sha256 of that release file, copied from the project's published checksums for the pinned
# version (gitleaks_8.30.1_checksums.txt, bun-v1.3.9 SHASUMS256.txt, Claude Code 2.1.330 manifest.json); a pin bump
    claude-x64) echo f390eaa0814e6a1bff74cbb47acb74cb9c89d30ced809fe0af5af00c7bfe8ebb ;;
    claude-arm64) echo 6016f90cac783e367fb1aa97c768a2efb94a0128a5b46b70fb3d8fcbbd9dd444 ;;
    *) return 1 ;;
```
```diff
-# version (gitleaks_8.30.1_checksums.txt, bun-v1.3.9 SHASUMS256.txt, Claude Code 2.1.330 manifest.json); a pin bump
+# version (gitleaks_8.30.1_checksums.txt, bun-v1.3.9 SHASUMS256.txt, Claude Code 2.1.330 manifest.json, node
+# v24.22.3 SHASUMS256.txt: the same as ade's NODE_SHA256_LINUX_*, .ade/context/server.md); a pin bump
     claude-arm64) echo 6016f90cac783e367fb1aa97c768a2efb94a0128a5b46b70fb3d8fcbbd9dd444 ;;
+    node-x64) echo 061ec3e3062115705b56b51fa9cc330ab50d34b6969387d4e4b1a50c6809acc2 ;;
+    node-arm64) echo 261af2af250dfd7e9f25cf151d1b2713a0adf8f10a9ad116c4947f68627affe8 ;;
     *) return 1 ;;
```
`bin/server:136-142` (apt's node no longer has a special case)
```
# apt_missing: the missing packages; nodejs and npm are left alone when node and npm are already on PATH (a node from
# elsewhere, whose npm the distribution's would clash with)
apt_missing() { local p m=""; for p in $(server_packages); do
    case "$p" in nodejs) command -v node >/dev/null 2>&1 && continue ;;
      npm) command -v npm >/dev/null 2>&1 && continue
        if command -v node >/dev/null 2>&1 && ! installed nodejs; then echo "npm: this node is not the distribution's; install npm the way node was installed" >&2; continue; fi ;; esac
    installed "$p" || m="$m $p"; done; echo "${m# }"; }
```
```diff
-# apt_missing: the missing packages; nodejs and npm are left alone when node and npm are already on PATH (a node from
-# elsewhere, whose npm the distribution's would clash with)
-apt_missing() { local p m=""; for p in $(server_packages); do
-    case "$p" in nodejs) command -v node >/dev/null 2>&1 && continue ;;
-      npm) command -v npm >/dev/null 2>&1 && continue
-        if command -v node >/dev/null 2>&1 && ! installed nodejs; then echo "npm: this node is not the distribution's; install npm the way node was installed" >&2; continue; fi ;; esac
-    installed "$p" || m="$m $p"; done; echo "${m# }"; }
+# apt_missing: the missing packages (node is a pinned tool, not apt's: V7)
+apt_missing() { local p m=""; for p in $(server_packages); do installed "$p" || m="$m $p"; done; echo "${m# }"; }
```

### 2. Present, installed, swapped (Defaults 2 and 4)
`bin/server:150`
```
have() { command -v "$1" >/dev/null 2>&1 || [ -x "$HOME/.local/bin/$1" ] || [ -x "$HOME/.bun/bin/$1" ]; }
```
```diff
-have() { command -v "$1" >/dev/null 2>&1 || [ -x "$HOME/.local/bin/$1" ] || [ -x "$HOME/.bun/bin/$1" ]; }
+have() { [ "$1" != node ] || { hub_node_path; hub_node_ok; return; }
+  command -v "$1" >/dev/null 2>&1 || [ -x "$HOME/.local/bin/$1" ] || [ -x "$HOME/.bun/bin/$1" ]; }
```
After `install_claude` (`bin/server:165-166`), a sketch:
```diff
+# install_node: the pinned tarball, unpacked in the temp folder, its node checked, then swapped into ~/.local/node:
+# the new one beside it first, an existing one moved aside and removed only once the new one is in place (as ade's A53)
+install_node() { local t="$1" v d="$HOME/.local"; v="$(server_pin node)"
+  fetch node "$t/node.tar.gz" && run mkdir "$t/u" && run tar -xzf "$t/node.tar.gz" -C "$t/u" --no-same-owner || return 1
+  [ "$DRY" = 1 ] || { [ -x "$t/u/node-v$v-linux-$ARCH/bin/npx" ] &&
+    [ "$("$t/u/node-v$v-linux-$ARCH/bin/node" --version 2>/dev/null </dev/null)" = "v$v" ]; } ||
+    { echo "server: node $v does not run on this machine" >&2; return 1; }
+  run mkdir -p "$d" && run rm -rf "$d/node.ade-new" "$d/node.ade-old" && run mv "$t/u/node-v$v-linux-$ARCH" "$d/node.ade-new" || return 1
+  if [ -e "$d/node" ] || [ -L "$d/node" ]; then run mv "$d/node" "$d/node.ade-old" || { run rm -rf "$d/node.ade-new"; return 1; }; fi
+  run mv "$d/node.ade-new" "$d/node" || { [ ! -e "$d/node.ade-old" ] || run mv "$d/node.ade-old" "$d/node"; run rm -rf "$d/node.ade-new"; return 1; }
+  run rm -rf "$d/node.ade-old"; }
```
`bin/server:194` and `bin/server:205`
```
    FAILED=0; NEED=""; for t in gitleaks bun claude; do have "$t" || NEED="$NEED $t"; done
    for t in gitleaks bun claude; do
```
```diff
-    FAILED=0; NEED=""; for t in gitleaks bun claude; do have "$t" || NEED="$NEED $t"; done
+    FAILED=0; NEED=""; for t in gitleaks bun claude node; do have "$t" || NEED="$NEED $t"; done
-    for t in gitleaks bun claude; do
+    for t in gitleaks bun claude node; do
```

### 3. The browser finds it (Default 5)
`bin/lib.sh:897-898`
```
# browser_mcp_pkg: the one pinned Playwright MCP: bin/browser run execs it, bin/server installs its own Playwright's Chromium
browser_mcp_pkg() { echo "@playwright/mcp@0.0.84"; }
```
```diff
 browser_mcp_pkg() { echo "@playwright/mcp@0.0.84"; }
+# hub_node_path: on Linux, ~/.local/node/bin first when its node is there (the node ade and bin/server install, V7)
+hub_node_path() { [ "$(platform)" = linux ] && [ -x "$HOME/.local/node/bin/node" ] || return 0
+  case "$PATH" in "$HOME/.local/node/bin:"*) ;; *) PATH="$HOME/.local/node/bin:$PATH"; export PATH; hash -r ;; esac; }
+# hub_node_ok: node 20 or newer, with npx (the pinned Playwright needs 20)
+hub_node_ok() { local v; command -v npx >/dev/null 2>&1 || return 1
+  v="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null </dev/null)"; [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge 20 ]; }
```
`bin/browser:56-57`
```
  run) [ $# -eq 2 ] || { echo "$USAGE" >&2; exit 2; }; folder "$2"; mcp_args "$2"
    exec npx -y "$(browser_mcp_pkg)" "${ARGS[@]}" ;;
```
```diff
   run) [ $# -eq 2 ] || { echo "$USAGE" >&2; exit 2; }; folder "$2"; mcp_args "$2"
-    exec npx -y "$(browser_mcp_pkg)" "${ARGS[@]}" ;;
+    hub_node_path; exec npx -y "$(browser_mcp_pkg)" "${ARGS[@]}" ;;
```
`bin/server:211-213`
```
    if browser_chromium >/dev/null; then echo "chromium: present"
    else run npx -y "$(browser_mcp_pkg)" install-browser --with-deps chromium && { [ "$DRY" = 1 ] || browser_chromium >/dev/null; } ||
      { echo "server: Chromium was not installed ($(browser_mcp_pkg) install-browser)" >&2; exit 1; }; fi
```
```diff
-    if browser_chromium >/dev/null; then echo "chromium: present"
+    hub_node_path; if browser_chromium >/dev/null; then echo "chromium: present"
     else run npx -y "$(browser_mcp_pkg)" install-browser --with-deps chromium && { [ "$DRY" = 1 ] || browser_chromium >/dev/null; } ||
```
`bin/schedule:59-61`
```
  printf 'WorkingDirectory=%s\nEnvironment=%s\nExecStart=/bin/bash %s\nStandardOutput=append:%s\nStandardError=append:%s\n' \
    "$(systemd_escape "$H")" "$(dq "PATH=$HOME/.bun/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin")" "$cmd" \
    "$(systemd_escape "$LOGS/$1.log")" "$(systemd_escape "$LOGS/$1.log")"
```
```diff
-    "$(systemd_escape "$H")" "$(dq "PATH=$HOME/.bun/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin")" "$cmd" \
+    "$(systemd_escape "$H")" "$(dq "PATH=$HOME/.local/node/bin:$HOME/.bun/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin")" "$cmd" \
```

### 4. The contract
`.ade/context/server.md:23-30`
```
2. **Packages**: `server_packages` (apt, the distribution's versions): ade's tool set `git python3 tmux gh age` (age:
   `bin/keys share` and `receive`, story I4), then
   `curl ca-certificates nodejs npm ufw unattended-upgrades xvfb x11vnc novnc websockify` (the last four for the browser
   …
   `nodejs` is skipped when `node` is on PATH, `npm` when `npm` is (or when that `node` is not the distribution's).
```
```diff
-   `curl ca-certificates nodejs npm ufw unattended-upgrades xvfb x11vnc novnc websockify` (the last four for the browser
+   `curl ca-certificates ufw unattended-upgrades xvfb x11vnc novnc websockify` (the last four for the browser
-   `nodejs` is skipped when `node` is on PATH, `npm` when `npm` is (or when that `node` is not the distribution's).
+   node is not apt's (V7): see Tools.
```
The Tools item (`.ade/context/server.md:32-33`) adds node `24.22.3` to the pins, into `~/.local/node`, present when a
node 20 or newer with npx is on PATH, and one line: "node's version is ade's `NODE_VERSION` and ade-computer's
`image/versions.env`; its sha256s are ade's `NODE_SHA256_LINUX_*`. A version change changes all three."

`.ade/context/browser.md:13-14`
```
- `bin/browser run <folder>` execs `npx -y @playwright/mcp@0.0.84` (`browser_mcp_pkg` in `bin/lib.sh`, the one pin)
  with that folder's arguments. `bin/server install` installs Chromium with that same package's Playwright:
```
```diff
 - `bin/browser run <folder>` execs `npx -y @playwright/mcp@0.0.84` (`browser_mcp_pkg` in `bin/lib.sh`, the one pin)
-  with that folder's arguments. `bin/server install` installs Chromium with that same package's Playwright:
+  with that folder's arguments, on Linux with `~/.local/node/bin` first (`hub_node_path`; the pin needs node 20, V7).
+  `bin/server install` installs Chromium with that same package's Playwright:
```
`bin/server:10-11` and `bin/server:15-17` (the header)
```
#   2. the missing packages of a fixed list (apt; the distribution's versions): ade's tool set (git python3 tmux gh age) and
#      the hub's needs (nodejs and npm only when node and npm are not already on PATH), plus, where the archive has them
#      missing tools at pinned versions (server_pin), each from its release file over https only and checked against
#      the sha256 pinned here (server_sha): gitleaks (~/.local/bin), bun (~/.bun/bin, linked into ~/.local/bin), Claude
#      Code (its own `claude install`), and Playwright's Chromium with its system dependencies through the pinned
```
```diff
-#      the hub's needs (nodejs and npm only when node and npm are not already on PATH), plus, where the archive has them
+#      the hub's needs, plus, where the archive has them
-#      Code (its own `claude install`), and Playwright's Chromium with its system dependencies through the pinned
+#      Code (its own `claude install`), node (~/.local/node, unless a node 20 or newer with npx is on PATH; V7), and
+#      Playwright's Chromium with its system dependencies through the pinned
```

## Acceptance criteria (`tests/test_server.sh`, `tests/test_browser.sh`, `tests/test_schedule.sh`; no real download)
1. **server_node_pinned**: on Linux (`AGENT_PLATFORM_TEST=1`) with no node, `bin/server install --dry-run` downloads
   `https://nodejs.org/dist/v24.22.3/node-v24.22.3-linux-x64.tar.gz` (and `-arm64` on aarch64) over https only, prints
   its pinned sha256, and asks apt for neither `nodejs` nor `npm`.
2. **server_node_install**: with a fake tarball and its sha256 given through `AGENT_SERVER_SHA_FILE`, the install puts
   `bin/node` and `bin/npx` in `~/.local/node`. A wrong sha256 installs nothing, says so and exits 1.
3. **server_node_present**: a node 22 with npx on PATH counts as present: nothing is downloaded. A node 18, or a node
   with no npx, counts as missing.
4. **server_node_swap**: an existing `~/.local/node` is replaced, with nothing left beside it. A cut-off tarball, or a
   node that does not answer `v24.22.3`, leaves the old one as it was and exits 1.
5. **server_npx_node_first**: the Chromium step's npx runs with `~/.local/node/bin` first on PATH.
6. **browser_run_node_first**: on Linux, `bin/browser run <folder>` execs npx with `~/.local/node/bin` first when its
   node is there, and with PATH unchanged when it is not. On macOS, PATH is unchanged.
7. **schedule_path_node**: each systemd unit `bin/schedule install` writes (`SCHEDULE_DRY=1`) has a PATH that starts
   with `$HOME/.local/node/bin`.
8. **server_contract_node**: `.ade/context/server.md` names node's pin and the three places that change together, and
   no longer names apt's `nodejs`.

Each test must fail before its code exists; the builder shows that.

## Out of scope
- ade (ade-cli): its own node, and its follow-ups, are A53 and A54.
- Rewriting units already installed (Default 6).
- Removing apt's `nodejs` from a server that has it.
- The Mac (Default 7). BW1 (`browser_chromium` on a Mac) stays its own story.

## Notes
- Outside check (high risk): the reviewer's full run, then the owner's run on the Fly machine: `bin/server install` on
  a fresh Ubuntu, then a Telegram message that opens a page in the agents' browser.
- The sha256s are A53's. A53's gate checks them against nodejs.org's signed SHASUMS256.txt; V7's reviewer checks the
  copy here against ade's.
- Assumption: a node 20 or newer already on PATH (nodesource, nvm) is left alone, as every other tool is (Default 2).
- Story format: the source and a diff per change, per the owner's standing rule, as A53 and U8 do.

## References
- review — https://claude.ai/artifact/UN7AavacSj9UTrwKSCistV, item 1
- story — docs/stories/V2-server-install.md
- story — docs/stories/V3-browser-on-server.md
- contract — .ade/context/server.md, Packages and Tools
- contract — .ade/context/browser.md

## Verification
Reviewer (ade-reviewer subagent), 2026-12-07, on cab282f (branch v7-hub-node over 5bbef74, worktree clean before and
after), risk high: the build's thorough review, then one adversarial pass and this gate. No fix round.
- `bash tests/run.sh`, with nothing else running (00:34:50 to 01:12:48 PST): EXIT=0, 64 ok, 0 FAIL, 2278 s; tail:
  `ok test_sync.sh`, `ok test_update.sh`, `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`,
  `ok e2e_share.sh`. tests/test_root.sh: ok.
- Each AC has its named test, and each test fails on 5bbef74's bin/ and .ade/context (scratch copy): server_node_pinned,
  server_node_install, server_node_present, server_node_swap, server_npx_node_first, server_contract_node and the
  updated installs_missing_from_fixed_list (tests/test_server.sh), browser_run_node_first (tests/test_browser.sh),
  schedule_path_node (tests/test_schedule.sh).
- Pins: both sha256s equal ade's `NODE_SHA256_LINUX_*` on ade-cli's main (A53), and 24.22.3 its `NODE_VERSION`. The
  download is https only (`--proto '=https'`); the sha file counts only with `AGENT_PLATFORM_TEST=1`, as for gitleaks,
  bun and claude; an unknown CPU (riscv64) installs nothing.
- Mutations on scratch copies: 20 of 28 caught. Survived: R4 and R4b (equivalent: have() without its subshell, as the
  story's sketch has it), and six test gaps: R6 (node 20 not enough), R10 (tar's exit unchecked), R11 (the old node
  removed, not moved aside), R12 (no rollback when the last rename fails), R13 (a stale node.ade-new not cleared), R15
  (a dangling-link ~/.local/node not moved aside). Five proposed tests pass on cab282f and catch each of the six:
  server_node_tar_fails, server_node_swap_rollback, server_node_stale, server_node_links, server_node_20.
- By hand (scratch): a HOME with a space, `%` and `$` gives a unit PATH escaped (`%%`, `$$`) and quoted whole;
  hub_node_path adds the folder once, and leaves PATH unchanged on macOS; a ~/.local/node that is a link is moved aside
  and its target left alone; the new lib.sh functions run under `set -u`.
- Findings, none blocking:
  1. Login shells: when bin/server, not ade, installs node, nothing puts ~/.local/node/bin on a login shell's PATH
     (ade's node_rc runs only after ade's own install). The units, bin/browser and `ade` runs find it; bin/dispatch,
     bin/doctor and a BMAD node call in an SSH session outside ade do not, where apt's node used to be found. A
     follow-up for the owner.
  2. The six test gaps above (the code is right; nothing tests the rollback paths).
  3. bin/server:176: a failed move into node.ade-new (a copy across file systems, a full disk) leaves the half folder
     until the next run; ade's node_place removes it. ~/.local/node is untouched.
  4. bin/server:178: the restore skips a node.ade-old that is a dangling link (a dangling ~/.local/node, then a failed
     last rename); ade's checks `-L` too.
- Secrets: none; the sha256s are public digests. No real download, apt, sudo, systemctl or npx was run.
- Scope: 10 files, all in this story.
- Still open (Notes): the owner's run on the Fly machine.
- Result: Done.
