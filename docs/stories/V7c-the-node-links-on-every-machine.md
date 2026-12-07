# V7c: the node links on every machine, and a failed link is only a note

Status: **Approved (2026-12-07)**: the owner's "yes approve" to "Do you approve the V7c build?"
(https://claude.ai/artifact/TRQhBsoqYgbaiREUmh5Hgm), Default 1 included, which changes V7b's Default 3. The owner asked
for it ("A", 2026-12-07) in answer to "merge #133 now; I write story V7c with all seven fixes, before the next release". The seven findings come from V7b's review (PR #133, https://github.com/better-ade/ade-brain/pull/133).

Risk: **high** (it changes how the server installs a program and what a login shell runs). Review: the build's thorough
review plus one adversarial pass, on the stronger model, and at most one fix round. Verification: `bash tests/run.sh`
(docs/architecture.md). It lands before the next release: V7 and V7b are unreleased.

## Why
1. **A failed link stops the install with a wrong message.** If npm's link fails, `bin/server install` exits 1
   with "node 24.22.3 was not installed", though node is in place. If node's or npx's link fails, nothing is said.
2. **A machine where V7 already placed node gets no links.** A rerun says "node: present" and stops, so an SSH login
   still finds apt's node 18. This hits machines that ran main since V7 (#132), such as the Fly test machine.
3. **No test sees a dry run make links.** The dry-run test checks only `~/.local/bin/gitleaks`.
4. **The fake tarball has no `bin/npm`**, so the npm link dangles in the tests, and no test checks that a link runs.
5. **A failed removal of `node.ade-old` is silent.**
6. **The session that ran the install still finds apt's node** (bash's cache; `~/.profile` runs only at login).
   The closing steps don't say to log in again.
7. **Two texts are wrong.** `bin/server:17` doesn't name the links. V7b's Default 4 says "Tests 1 to 6"; it is 1 to 5.

## Defaults (coordinator)
1. **The links are made whenever `~/.local/node` holds a node:** placed by this run, or by an earlier one (V7, or
   ade's A53). This replaces V7b's Default 3 ("only after a node is placed"). A node 20 or newer on PATH with no
   `~/.local/node` (nodesource, nvm) still gets no links: it is the person's own.
2. **A link that cannot be made is a note on stderr, never a failed install.** node itself is in place, and the
   units, `bin/browser run` and `ade` put `~/.local/node/bin` first themselves.
3. **A `node.ade-old` that cannot be removed is a note too.** The new node is in place.
4. **Findings 1, 3 and 4 use the V7b reviewer's validated fixes** (test_server.sh ok, 117 s, on a scratch copy).

## The change (lines at ee04281, V7b's build; main after #133 merges)

### 1. `node_links`, a failed link is a note (findings 1, 2, 5)
`bin/server:179-182`
```
  run rm -rf "$d/node.ade-old"
  # a login shell (SSH) finds it too: Ubuntu's ~/.profile puts ~/.local/bin on PATH; a node already there is left alone
  local b; run mkdir -p "$HOME/.local/bin" || return 1
  for b in node npx npm; do [ -e "$HOME/.local/bin/$b" ] || [ -L "$HOME/.local/bin/$b" ] || run ln -s "$d/node/bin/$b" "$HOME/.local/bin/$b"; done; }
```
```diff
-  run rm -rf "$d/node.ade-old"
-  # a login shell (SSH) finds it too: Ubuntu's ~/.profile puts ~/.local/bin on PATH; a node already there is left alone
-  local b; run mkdir -p "$HOME/.local/bin" || return 1
-  for b in node npx npm; do [ -e "$HOME/.local/bin/$b" ] || [ -L "$HOME/.local/bin/$b" ] || run ln -s "$d/node/bin/$b" "$HOME/.local/bin/$b"; done; }
+  run rm -rf "$d/node.ade-old" || echo "server: could not remove $d/node.ade-old; remove it yourself" >&2
+  node_links; }
+# node_links: ~/.local/bin/node, npx and npm linked into ~/.local/node/bin, so a login shell (SSH) finds the hub's node
+# (Ubuntu's ~/.profile puts ~/.local/bin on PATH). One already there is someone else's and left alone. A link that
+# cannot be made is a note, never a failed install: node itself is in place (V7c)
+node_links() { local b l="$HOME/.local/bin"
+  run mkdir -p "$l" || { echo "server: could not make ~/.local/bin; a login shell will not find node" >&2; return 0; }
+  for b in node npx npm; do [ -e "$l/$b" ] || [ -L "$l/$b" ] || run ln -s "$HOME/.local/node/bin/$b" "$l/$b" ||
+    echo "server: could not link ~/.local/bin/$b; a login shell will not find it" >&2; done; return 0; }
```

### 2. A rerun links a node that is already there (finding 2)
`bin/server:221-223`
```
    for t in gitleaks bun claude node; do
      if have "$t"; then echo "$t: present"; elif [ -z "$ARCH" ]; then echo "$t: no build for $(uname -m); not installed"
      else install_tool "$t" || exit 1; fi
```
```diff
     for t in gitleaks bun claude node; do
-      if have "$t"; then echo "$t: present"; elif [ -z "$ARCH" ]; then echo "$t: no build for $(uname -m); not installed"
+      if have "$t"; then echo "$t: present"; [ "$t" != node ] || [ ! -x "$HOME/.local/node/bin/node" ] || node_links
+      elif [ -z "$ARCH" ]; then echo "$t: no build for $(uname -m); not installed"
       else install_tool "$t" || exit 1; fi
```
`node_links` always returns 0, so `set -u` and the `||` list never stop the loop.

### 3. Log in again (finding 6)
`bin/server:258-259`
```
    echo "== one manual step, over SSH on this machine"
    echo "  1. claude            sign in with your Pro or Max login (Claude Code prints a link to open on your own computer)"
```
```diff
     echo "== one manual step, over SSH on this machine"
+    echo "  (log in again first: a new SSH session finds node and claude in ~/.local/bin)"
     echo "  1. claude            sign in with your Pro or Max login (Claude Code prints a link to open on your own computer)"
```

### 4. The header names the links (finding 7)
`bin/server:17-18`
```
#      Code (its own `claude install`), node (~/.local/node, unless a node 20 or newer with npx is on PATH; V7), and
#      Playwright's Chromium with its system dependencies through the pinned
```
```diff
-#      Code (its own `claude install`), node (~/.local/node, unless a node 20 or newer with npx is on PATH; V7), and
-#      Playwright's Chromium with its system dependencies through the pinned
+#      Code (its own `claude install`), node (~/.local/node, unless a node 20 or newer with npx is on PATH; V7; its
+#      node, npx and npm linked into ~/.local/bin, V7b, V7c), and Playwright's Chromium with its system dependencies through the pinned
```

### 5. The contract (Default 1 and 2)
`.ade/context/server.md:42-43`
```
   `node`, `npx` and `npm` are linked into `~/.local/bin` (as bun is) so that a login shell finds them;
   one already there is left alone. node is present when a node 20 or newer with npx is on PATH, `~/.local/node/bin`
```
```diff
-   `node`, `npx` and `npm` are linked into `~/.local/bin` (as bun is) so that a login shell finds them;
-   one already there is left alone. node is present when a node 20 or newer with npx is on PATH, `~/.local/node/bin`
+   `node`, `npx` and `npm` are linked into `~/.local/bin` (as bun is) so that a login shell finds them,
+   whenever `~/.local/node` holds a node, on a rerun too (V7c); one already there is left alone;
+   a link that cannot be made is a note, not a failed install. node is present when a node 20 or newer with npx is on PATH, `~/.local/node/bin`
```

### 6. V7b's story (findings 2 and 7)
`docs/stories/V7b-a-login-shell-finds-the-hubs-node.md:40-42`
```
3. **The links are made only after a node is placed.** A node 20 or newer that was already on PATH, from nodesource
   or nvm, gets no links: it is the person's own.
4. **Tests 1 to 6 below are the V7 reviewer's.** All of them pass on bdc6a65, and each surviving mutant fails at least
```
```diff
 3. **The links are made only after a node is placed.** A node 20 or newer that was already on PATH, from nodesource
-   or nvm, gets no links: it is the person's own.
+   or nvm, gets no links: it is the person's own. (V7c changes this: a node already in `~/.local/node` gets them too.)
-4. **Tests 1 to 6 below are the V7 reviewer's.** All of them pass on bdc6a65, and each surviving mutant fails at least
+4. **Tests 1 to 5 below are the V7 reviewer's.** All of them pass on bdc6a65, and each surviving mutant fails at least
```

## Acceptance criteria (`tests/test_server.sh`; no real download, all under the fake HOME)
1. **server_node_links_fail** (new): `~/.local/bin` is read-only. The install exits 0, node 24.22.3 is in place, and a
   note names each of `node`, `npx` and `npm`. Then `~/.local/bin` is a file: exit 0, and a note says
   "could not make ~/.local/bin".
2. **server_node_links_rerun** (new): `~/.local/node` holds node 24.22.3 and `~/.local/bin` has no links. The install
   says `node: present`, downloads nothing from nodejs.org, and makes the three links into `~/.local/node/bin`.
3. **dry_run_changes_nothing** (extended): after a dry run there is no `~/.local` at all.
4. **server_node_login_path** (extended): the fake tarball has `bin/npm`, and each of the three links runs (`-x`).
5. **server_node_old_left** (new): the old node cannot be removed (a read-only folder in it). The install exits 0,
   the new node is in place, and a note says to remove `node.ade-old`.
6. **manual_step_printed** (extended): the closing steps say to log in again first.
7. **server_contract_node** (extended): `.ade/context/server.md` says the links are made on a rerun too, and that a
   link that cannot be made is a note.

Tests 1, 2, 5, 6 and 7 must fail before their code exists, and the builder shows that. Tests 3 and 4 strengthen
existing tests; their evidence is a mutation each catches: a dry run that makes `~/.local/bin` (3), and a link to a
name the tarball lacks (4).

### The tests (sketch; the builder fits them to the suite)
`tests/test_server.sh:84-85` (finding 4, the reviewer's validated fix)
```diff
 fake_node() { mkdir -p "$1/bin"; printf '#!/bin/bash\ncase "$1" in --version) echo v%s ;; -p) echo %s ;; esac\n' "$2" "${2%%.*}" > "$1/bin/node"
-  cp "$S/bin/npx" "$1/bin/npx"; chmod +x "$1/bin/node" "$1/bin/npx"; }
+  cp "$S/bin/npx" "$1/bin/npx"; printf '#!/bin/bash\n' > "$1/bin/npm"; chmod +x "$1/bin/node" "$1/bin/npx" "$1/bin/npm"; }
```
`tests/test_server.sh:222` (finding 3, the reviewer's validated fix)
```diff
-  assert_eq "$(changes)" "" "a dry run installs nothing"; [ ! -e "$S/units" ] && [ ! -d "$HOME/Project" ] && [ ! -e "$HOME/.local/bin/gitleaks" ] || fail "a dry run changed the machine"
+  assert_eq "$(changes)" "" "a dry run installs nothing"; [ ! -e "$S/units" ] && [ ! -d "$HOME/Project" ] && [ ! -e "$HOME/.local" ] || fail "a dry run changed the machine"
```
`tests/test_server.sh:203-205` (finding 6)
```diff
   grep -q "claude .*Pro or Max login" "$S/out" || fail "claude login step: $(cat "$S/out")"
+  grep -q "log in again first" "$S/out" || fail "says to log in again: $(cat "$S/out")"
   grep -q "bin/keys set telegram" "$S/out" || fail "telegram key step"
```
`tests/test_server.sh:336-337` (contract)
```diff
-      '`node`, `npx` and `npm` are linked into `~/.local/bin`' 'a login shell finds them' 'one already there is left alone'; do
+      '`node`, `npx` and `npm` are linked into `~/.local/bin`' 'a login shell finds them' 'one already there is left alone' \
+      'on a rerun too' 'a link that cannot be made is a note'; do
```
`tests/test_server.sh:378` (finding 4, the reviewer's validated fix)
```diff
-  for b in node npx npm; do assert_eq "$(readlink "$HOME/.local/bin/$b")" "$HOME/.local/node/bin/$b" "~/.local/bin/$b links into ~/.local/node/bin"; done
+  for b in node npx npm; do assert_eq "$(readlink "$HOME/.local/bin/$b")" "$HOME/.local/node/bin/$b" "~/.local/bin/$b links into ~/.local/node/bin"
+    [ -x "$HOME/.local/bin/$b" ] || fail "~/.local/bin/$b runs"; done
```
New, before the `ALL=` lines (the first half is the reviewer's validated `server_node_links_fail`):
```
present_tools() { local c; for c in gitleaks bun claude; do printf '#!/bin/bash\necho x\n' > "$S/bin/$c"; chmod +x "$S/bin/$c"; done; }
absent_tools() { rm -f "$S/bin/gitleaks" "$S/bin/bun" "$S/bin/claude"; }
server_node_links_fail() {   # V7c AC1: ~/.local/bin takes no link, or cannot be made: node in place, the install goes on, a note says so
  local b; reset; present_tools
  mkdir -p "$HOME/.local/bin"; chmod 555 "$HOME/.local/bin"; install; chmod 755 "$HOME/.local/bin"
  assert_eq "$rc" 0 "links refused: $(cat "$S/err")"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "links refused: node in place"
  for b in node npx npm; do grep -q "could not link ~/.local/bin/$b" "$S/err" || fail "a note names ~/.local/bin/$b: $(cat "$S/err")"; done
  rm -rf "$HOME/.local"; mkdir -p "$HOME/.local"; : > "$HOME/.local/bin"; install; absent_tools
  assert_eq "$rc" 0 "no ~/.local/bin: $(cat "$S/err")"; grep -q "could not make ~/.local/bin" "$S/err" || fail "a note: $(cat "$S/err")"
}
server_node_links_rerun() {   # V7c AC2: V7 placed ~/.local/node and made no links; a rerun says present, downloads nothing, links it
  local b; reset; present_tools; fake_node "$HOME/.local/node" 24.22.3; install; absent_tools
  assert_eq "$rc" 0 "rerun: $(cat "$S/err")"; grep -qx 'node: present' "$S/out" || fail "node present: $(cat "$S/out")"
  grep -q 'nodejs.org' "$S/calls" && fail "a rerun downloads node again"
  for b in node npx npm; do assert_eq "$(readlink "$HOME/.local/bin/$b")" "$HOME/.local/node/bin/$b" "a rerun links ~/.local/bin/$b"; done
}
server_node_old_left() {   # V7c AC5: the old node cannot be removed: the new one in place, the install goes on, a note says so
  reset; present_tools; fake_node "$HOME/.local/node" 18.19.1; chmod 555 "$HOME/.local/node/bin"; install
  chmod 755 "$HOME/.local/node.ade-old/bin" 2>/dev/null; absent_tools
  assert_eq "$rc" 0 "old node kept: $(cat "$S/err")"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "the new node in place"
  grep -q 'could not remove .*node.ade-old; remove it yourself' "$S/err" || fail "a note: $(cat "$S/err")"
}
```
```diff
 ALL="$ALL server_node_login_path server_node_move_fails server_node_dangling_old"
+ALL="$ALL server_node_links_fail server_node_links_rerun server_node_old_left"
```

## Out of scope
- `hub_node_path` in `bin/dispatch` and `bin/doctor` (as V7b).
- A login shell whose start file does not add `~/.local/bin`.
- The Mac, which is unchanged. ade's own node (A53, A54).
- Removing a `node.ade-old` that a later run cannot clear.

## Notes
- Outside check (high risk): the reviewer's full run. Then the owner, on the Fly machine where V7's node is already in
  place: run `bin/server install` again, SSH in again, and run `node --version` (v24.22.3) and `bin/doctor`.
- The read-only tests rely on the suite not running as root (chmod 555 does not stop root). CI runs as the runner user.
- Story format: the source and a diff for each change, per the owner's standing rule.

## References
- review: V7b's reviewer, in PR #133's body (findings 1 to 7)
- stories: docs/stories/V7-the-hubs-node-on-linux-comes-from-nodejs-org.md (#132),
  docs/stories/V7b-a-login-shell-finds-the-hubs-node.md (#133)
- contract: .ade/context/server.md, Tools

## Verification
Reviewer (ade-reviewer subagent), 2026-12-07, on defb359 (branch v7c-node-links over fa8fb6a, worktree clean before and
after), risk high. The build's review was in the builder's own session, so this pass is the thorough review plus the one
adversarial pass. No fix round.
- `bash tests/run.sh`, no other suite running (10:49:09 to 11:26:56 PST): exit=0, 64 ok, 0 FAIL, 2267 s; tail:
  `ok test_sync.sh`, `ok test_update.sh`, `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`,
  `ok e2e_share.sh`. test_root.sh, test_server.sh, test_browser.sh: ok. Part of the run overlapped the reviewer's
  single-function test_server.sh runs on a scratch clone. Load at the end: 4.10 9.40 8.46. No lint is configured (CI
  runs only the gate). `bash -n` is clean, and shellcheck finds no new warning in bin/server against fa8fb6a.
- The code is exactly the story's diffs (changes 1 to 6). On fa8fb6a's bin/server and contract, these fail:
  server_node_links_fail, server_node_links_rerun, server_node_old_left, manual_step_printed and server_contract_node.
  dry_run_changes_nothing and server_node_login_path pass there, as expected for tests that were only made stronger.
- Mutations on a scratch clone, each reverted afterwards: 15 of 19 caught.
  - Caught: a failed mkdir returns 1 (AC1); no link note (AC1); the link note on stdout (AC1); the mkdir note on stdout
    (AC1); no rerun links (AC2); the rerun guard without its `-x` (server_node_login_path); mkdir outside `run` in a dry
    run (AC3); the fake tarball without npm (AC4); no rm note (AC5); a failed rm returns 1 (AC5); no "log in again" line
    (AC6); each of the two contract phrases (AC7); no links after a fresh install; no `[ -e ] || [ -L ]` guard, with
    `ln -sf`.
  - Survived R1: `ln -s` outside `run`. A dry rerun with `~/.local/node` and `~/.local/bin` makes three real links, and
    no test runs a dry rerun.
  - Survived R2: no `[ -L ]`. A dangling link of the person's own is still left alone, but with a false "could not link"
    note.
  - Survived R3: the rerun guard tests the `~/.local/node` folder, not its node. That makes dangling links when the
    folder holds no node and a node 22 is on PATH.
  - Survived: `ln -sf` with the guard kept (equivalent).
  - A proposed test for each of R1 to R3 passes on defb359 and fails on its mutant.
- Findings, none blocking (for the owner):
  1. (minor) R1: the dry rerun's links have no test. The code is right: a dry rerun prints the three `+ ln -s` lines and
     makes nothing.
  2. (nit) R2 and R3 have no test.
  3. (nit, deferred by the builder) A dry rerun prints a no-op `+ mkdir -p ~/.local/bin`.
  4. (nit, out of scope here) A `node.ade-old` that could not be removed fails a later node install at its first
     `rm -rf`. That install happens only when the hub's node stops counting as present (older than 20, or no npx). A new
     pin alone does not trigger it: `have node` does not compare versions with the pin.
