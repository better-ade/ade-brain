# V7b: a login shell finds the hub's node, and the node swap's edges are tested

Status: **Approved (2026-12-07)**: the owner's "yes" to "Do you approve the V7b build?" (https://claude.ai/artifact/SS2ccC4hhomFak8MXSic1v). The owner asked for it: "2 - yes" (2026-12-07), in answer
to "Write V7b from those follow-ups?". The follow-ups come from V7's review
(https://claude.ai/artifact/92TPEyAV5J1tUPwrCmoHJX). V7 is PR #132 (bdc6a65).

Risk: **high** (it changes how the server finds an installed program, and the rollback of a swap). Review: the build's
thorough review plus one adversarial pass, on the stronger model, and at most one fix round. Verification:
`bash tests/run.sh` (docs/architecture.md).

## Why
1. **An SSH login finds no node that `bin/server` installed.** ade's start-file line (`node_rc`) is written only
   when `ade` installs node itself. So suppose the person declined ade's node and then ran `bin/server install`. A
   later SSH login has no node on its PATH, though apt's node used to be there. As a result:
   - `bin/dispatch` stops with "dispatch: node not found";
   - `bin/doctor` says node MISSING;
   - a BMAD node call fails.
   The units, `bin/browser run` and `ade` runs are fine, because they put `~/.local/node/bin` first themselves.
2. **Six mutations of V7's swap survive.** The code is right; the tests are missing. The six:
   - node 20 exactly counted as too old;
   - tar's exit not checked;
   - the old node deleted instead of moved aside;
   - no rollback when the last rename fails;
   - leftovers from a killed run not cleared;
   - a dangling link at `~/.local/node` not moved aside.
3. **A failed move into `node.ade-new` leaves a half-copied folder** until the next run. The move copies across
   file systems, so a full disk can stop it partway. `~/.local/node` itself is untouched. ade's `node_place`
   cleans up in this case.
4. **A dangling `node.ade-old` is not put back.** If `~/.local/node` is a dangling link and the last rename
   fails, the restore tests with `-e`, which is false for a dangling link. The link is then left beside
   `~/.local/node`. ade tests with `-L` too.

## Defaults (coordinator)
1. **Links in `~/.local/bin`, as bun's are.** `bin/server` already links `~/.bun/bin/bun` there, and Ubuntu's
   `~/.profile` puts `~/.local/bin` on a login PATH, before `/usr/bin`. So a link there finds node 24.22.3 ahead of
   apt's node 18.
2. **A `node`, `npx` or `npm` already in `~/.local/bin` is left alone, whether a file or a link.** It is
   someone else's. A link made by an earlier run still points into `~/.local/node/bin`, so it stays right after a
   swap.
3. **The links are made only after a node is placed.** A node 20 or newer that was already on PATH, from nodesource
   or nvm, gets no links: it is the person's own. (V7c changes this: a node already in `~/.local/node` gets them too.)
4. **Tests 1 to 5 below are the V7 reviewer's.** All of them pass on bdc6a65, and each surviving mutant fails at least
   one of them.

## The change (lines at bdc6a65, V7's branch)
`bin/server:176-179`
```
  run mkdir -p "$d" && run rm -rf "$d/node.ade-new" "$d/node.ade-old" && run mv "$t/u/node-v$v-linux-$ARCH" "$d/node.ade-new" || return 1
  if [ -e "$d/node" ] || [ -L "$d/node" ]; then run mv "$d/node" "$d/node.ade-old" || { run rm -rf "$d/node.ade-new"; return 1; }; fi
  run mv "$d/node.ade-new" "$d/node" || { [ ! -e "$d/node.ade-old" ] || run mv "$d/node.ade-old" "$d/node"; run rm -rf "$d/node.ade-new"; return 1; }
  run rm -rf "$d/node.ade-old"; }
```
```diff
-  run mkdir -p "$d" && run rm -rf "$d/node.ade-new" "$d/node.ade-old" && run mv "$t/u/node-v$v-linux-$ARCH" "$d/node.ade-new" || return 1
+  run mkdir -p "$d" && run rm -rf "$d/node.ade-new" "$d/node.ade-old" && run mv "$t/u/node-v$v-linux-$ARCH" "$d/node.ade-new" || { run rm -rf "$d/node.ade-new"; return 1; }
   if [ -e "$d/node" ] || [ -L "$d/node" ]; then run mv "$d/node" "$d/node.ade-old" || { run rm -rf "$d/node.ade-new"; return 1; }; fi
-  run mv "$d/node.ade-new" "$d/node" || { [ ! -e "$d/node.ade-old" ] || run mv "$d/node.ade-old" "$d/node"; run rm -rf "$d/node.ade-new"; return 1; }
-  run rm -rf "$d/node.ade-old"; }
+  run mv "$d/node.ade-new" "$d/node" || { { [ ! -e "$d/node.ade-old" ] && [ ! -L "$d/node.ade-old" ]; } || run mv "$d/node.ade-old" "$d/node"; run rm -rf "$d/node.ade-new"; return 1; }
+  run rm -rf "$d/node.ade-old"
+  # a login shell (SSH) finds it too: Ubuntu's ~/.profile puts ~/.local/bin on PATH; a node already there is left alone
+  local b; run mkdir -p "$HOME/.local/bin" || return 1
+  for b in node npx npm; do [ -e "$HOME/.local/bin/$b" ] || [ -L "$HOME/.local/bin/$b" ] || run ln -s "$d/node/bin/$b" "$HOME/.local/bin/$b"; done; }
```
`.ade/context/server.md`, the Tools item, after "…then swapped into `~/.local/node` (…)": "`node`, `npx` and
`npm` are linked into `~/.local/bin` (as bun is) so that a login shell finds them; one already there is left alone."

`tests/test_server.sh`: the V7 reviewer's five tests go before `ALL=`, plus the three new ones in ACs 7 to 9:
```diff
+server_node_tar_fails() {   # tar unpacks the node tarball but exits 2 (a write error on its last file): nothing placed
+  reset; fake_node "$HOME/.local/node" 18.19.1
+  printf '#!/bin/bash\ncase "$1 $2" in "-xzf "*/node.tar.gz) "$S/sys/tar" "$@"; exit 2 ;; esac; exec "$S/sys/tar" "$@"\n' > "$S/bin/tar"; chmod +x "$S/bin/tar"
+  install; rm -f "$S/bin/tar"; assert_eq "$rc" 1 "tar failed: the install fails"
+  assert_eq "$("$HOME/.local/node/bin/node" --version)" v18.19.1 "tar failed: the old node stays"
+  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "tar failed: nothing beside ~/.local/node"
+}
+server_node_swap_rollback() {   # the last rename fails: the old node is put back, nothing left beside it
+  reset; fake_node "$HOME/.local/node" 18.19.1; echo old > "$HOME/.local/node/old"
+  printf '#!/bin/bash\n[ "$1" = "$HOME/.local/node.ade-new" ] && [ "$2" = "$HOME/.local/node" ] && exit 1\nexec "$S/sys/mv" "$@"\n' > "$S/bin/mv"; chmod +x "$S/bin/mv"
+  install; rm -f "$S/bin/mv"; assert_eq "$rc" 1 "the rename failed: the install fails"
+  assert_eq "$(cat "$HOME/.local/node/old" 2>/dev/null)" old "the old node is put back"
+  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "nothing beside ~/.local/node"
+}
+server_node_links() {   # a ~/.local/node link (dangling, or to an old node) is replaced; what it pointed to is untouched
+  reset; mkdir -p "$HOME/.local"; ln -s "$S/nowhere" "$HOME/.local/node"; install; assert_eq "$rc" 0 "dangling link: $(cat "$S/err")"
+  [ -d "$HOME/.local/node" ] && [ ! -L "$HOME/.local/node" ] || fail "the dangling link is replaced by the folder"
+  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "dangling link: nothing beside"
+  reset; rm -rf "$S/keep"; fake_node "$S/keep" 18.19.1; mkdir -p "$HOME/.local"; ln -s "$S/keep" "$HOME/.local/node"; install
+  assert_eq "$rc" 0 "link to node 18: $(cat "$S/err")"; assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "link replaced"
+  [ ! -L "$HOME/.local/node" ] && [ -x "$S/keep/bin/node" ] || fail "the link's target is left alone"
+}
+server_node_20() {   # node 20 exactly counts as present
+  reset; rm -rf "$S/n20"; fake_node "$S/n20" 20.0.0; cp "$S/n20/bin/node" "$S/bin/node"; install; assert_eq "$rc" 0 "node 20: $(cat "$S/err")"
+  grep -q 'nodejs.org' "$S/calls" && fail "node 20 is present"; true
+}
+server_node_stale() {   # a killed earlier run left node.ade-new and node.ade-old: cleared, the new node in place
+  reset; fake_node "$HOME/.local/node" 18.19.1; fake_node "$HOME/.local/node.ade-new" 18.0.0; mkdir -p "$HOME/.local/node.ade-old/x"
+  install; assert_eq "$rc" 0 "stale folders: $(cat "$S/err")"
+  assert_eq "$("$HOME/.local/node/bin/node" --version)" v24.22.3 "stale folders: the new node in place"
+  assert_eq "$(ls -a "$HOME/.local" | grep node)" node "stale folders: nothing beside ~/.local/node"
+}
 ALL="$ALL server_node_pinned server_node_install server_node_present server_node_swap server_npx_node_first server_contract_node"
+ALL="$ALL server_node_tar_fails server_node_swap_rollback server_node_links server_node_20 server_node_stale"
+ALL="$ALL server_node_login_path server_node_move_fails server_node_dangling_old"
```

## Acceptance criteria (`tests/test_server.sh`; no real download, all under the fake HOME)
1. **server_node_tar_fails**: tar unpacks the tarball but exits 2. The install fails, the old node stays, and nothing
   is left beside `~/.local/node`.
2. **server_node_swap_rollback**: the last rename fails. The old node is put back, and nothing is left beside it.
3. **server_node_links**: a dangling link at `~/.local/node` is replaced by the folder. A link to an old node is
   replaced, and the old node it points to is left alone.
4. **server_node_20**: node 20 exactly counts as present, and nothing is downloaded.
5. **server_node_stale**: a killed run left `node.ade-new` and `node.ade-old` behind. Both are cleared, and the new
   node is in place.
6. **server_contract_node** (V7's test, extended): `.ade/context/server.md` names the links in `~/.local/bin`.
7. **server_node_login_path**: after an install, `~/.local/bin/node`, `npx` and `npm` are links into
   `~/.local/node/bin`. With a fake node 18 in a folder after `~/.local/bin` on PATH, as apt's node is after it
   on a login PATH, `node --version` gives `v24.22.3`. A `~/.local/bin/node` that is someone else's file is left
   as it was. A second install keeps the links. With a node 22 already on PATH, no links are made.
8. **server_node_move_fails**: the move into `node.ade-new` fails partway, faked by an `mv` that writes part of the
   folder and then exits 1. The install fails, no `node.ade-new` is left, and `~/.local/node` is as it was.
9. **server_node_dangling_old**: `~/.local/node` is a dangling link and the last rename fails. The link is back at
   `~/.local/node`, and nothing is left beside it.

ACs 1 to 5 are the V7 reviewer's tests, so they pass on bdc6a65. Their evidence is the V7 mutations they catch, and the
builder shows each one: R6, R10, R11, R12, R13 and R15. Tests 6 to 9 must fail before their code exists, and the
builder shows that.

## Out of scope
- Calling `hub_node_path` in `bin/dispatch` and `bin/doctor`. The links cover them, and an SSH session's BMAD
  calls too.
- A login shell whose start file does not add `~/.local/bin`, such as a non-Ubuntu `~/.profile`. `bin/doctor`
  still says what is missing.
- The Mac, which is unchanged.
- ade's own node, which is A53 and A54.

## Notes
- Outside check (high risk): the reviewer's full run. Then the owner, on the Fly machine: decline ade's node, run
  `bin/server install`, SSH in again, and run `node --version` and `bin/doctor`.
- Story format: the source and a diff for each change, per the owner's standing rule.

## References
- review: V7's reviewer, https://claude.ai/artifact/92TPEyAV5J1tUPwrCmoHJX
- story: docs/stories/V7-the-hubs-node-on-linux-comes-from-nodejs-org.md (PR #132)
- contract: .ade/context/server.md, Tools

## Verification
Reviewer (ade-reviewer subagent), 2026-12-07, on ee04281 (branch v7b-login-node over a459df8, worktree clean before and
after), risk high: the build's thorough review, then one adversarial pass and this gate. No fix round.
- `bash tests/run.sh`, with nothing else running (08:16:27 to 09:01:28 PST): EXIT=0, 64 ok, 0 FAIL, 2701 s; tail:
  `ok test_sync.sh`, `ok test_update.sh`, `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`,
  `ok e2e_share.sh`. test_root.sh and test_server.sh: ok.
- bin/server:176-182 is the story's diff exactly, and its "before" is bdc6a65's 176-179 (a459df8 is the same there).
  Tests 1 to 5 are the V7 reviewer's, word for word, and pass on a459df8. Tests 6 to 9 (server_contract_node,
  server_node_login_path, server_node_move_fails, server_node_dangling_old) each fail on a459df8's bin/server and
  contract (scratch copy). The commit touches only bin/server, .ade/context/server.md, tests/test_server.sh and this
  story; no secret, no AI attribution.
- Mutations on scratch copies: 12 of 17 caught. Caught: links into node.ade-new, npm not linked, relative link targets,
  the restore testing -L only, a failed move removing ~/.local/node, the rollback keeping node.ade-new, node.ade-old
  kept after a good swap, and the builder's no links, guard without -L, no rollback, dangling ~/.local/node kept, node
  20 too old. Survived: R1 (the dry run really makes ~/.local/bin and the links: dry_run_changes_nothing checks only
  ~/.local/bin/gitleaks), R10 (a failed link ignored: no test makes one fail), R2 (links made before the last rename),
  R5 (the guard without -e: ln -s refuses the file anyway) and R9 (no mkdir: ~/.local/bin is always there in the tests).
- By hand (scratch): AC7's second install downloads and swaps (one nodejs.org call, 18.19.1 to 24.22.3); a tarball laid
  out as nodejs.org's (bin/npm and bin/npx relative links into lib/node_modules/npm) resolves through ~/.local/bin; a
  ~/.local/bin that links to a folder gets the links there; the dry run prints the three `ln -s` and makes nothing; a
  failed last rename leaves no link; apt's node 18 on PATH gets the links, and a login PATH finds node 24.22.3 and npx.
- Findings, none blocking (for the owner):
  1. (minor) A failed link: npm's (the loop's last) stops the install with "node 24.22.3 was not installed" though node
     is in place; node's and npx's pass with only ln's own error. A rerun says "node: present" and never links. Inputs:
     ~/.local/bin read-only, a file, or a dangling link.
  2. (minor) A machine where V7's bin/server already placed node 24.22.3 gets no links on a rerun ("node: present").
     V7 is unreleased; the owner's outside check needs a machine with no ~/.local/node.
  3. (minor) R1 and R10 have no test.
  4. (nit) The fake tarball has no bin/npm, so the npm link dangles in the tests.
  5. (nit) A failed removal of node.ade-old is now silent (it no longer sets the status).
  6. (nit) The SSH session that ran the install, and a non-login `ssh host cmd`, still find apt's node: ~/.profile runs
     only at login, and adds ~/.local/bin only when it exists then.
  7. (nit) bin/server's header names bun's link, not node's; Default 4 says tests 1 to 6, the ACs say 1 to 5.
