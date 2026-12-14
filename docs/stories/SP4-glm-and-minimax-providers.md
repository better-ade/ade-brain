# SP4: GLM (Z.ai) and MiniMax as providers behind Claude Code

Status: **Approved by the owner, 2026-12-08** ("pick A" on https://claude.ai/artifact/QY3cTYYwMqbkdTgaTiG23A): built after PC6, K5, MK1 and DC1. **Moved up by the owner, 2026-12-14** ("yes please"): built next, without waiting for K5, MK1 or DC1. From the owner's pick on 2026-12-08 ("pick A, B" on the options page
https://claude.ai/artifact/GbTB3UTjnVDVa8qTd3MmfD). Risk: **high** (two new vendors receive the client's code and the
hub's notes; new keys).
Owner's words (2026-12-08): "can we also add the other chinese frontier models on the ade computer", then "pick A, B".
This reverses one part of SP2: GLM was dropped on 2026-11-29 and comes back. Muse stays dropped.
Earlier record: stories SP and SP2, ADR 0002 ("A future provider gets its own owner decision before it ships"),
`.ade/context/providers.md`, `.ade/context/engines.md`.
Verification command: `bash tests/run.sh`.

## Goal
Add two more rows to the provider table, used exactly like `kimi` and `qwen`:
- `glm` (Z.ai);
- `minimax` (MiniMax).

Each uses its vendor's documented Anthropic-compatible endpoint for Claude Code. A role, `bin/work --provider` and
`bin/agent` can then name them.

Both ship **off**: no go line until a live run with the owner's key. Both are owner-only (`owner_only` 1), so a client
hub never sends code to them. The ADE Computer image does not change: every hub gets the rows from ade-brain.

## What the vendors document (read 2026-12-08; the builder re-reads)

| | GLM (Z.ai) | MiniMax |
|---|---|---|
| Base URL | `https://api.z.ai/api/anthropic` ([guide](https://docs.z.ai/scenario-example/develop-tools/claude)) | `https://api.minimax.io/anthropic` ([guide](https://platform.minimax.io/docs/token-plan/claude-code)) |
| Key | A Standard API key, pay as you go, works at this URL ([notice](https://docs.z.ai/devpack/notice/api-key-management.md)) | The Claude Code guide asks for an M Plan (subscription) key. Pay-as-you-go is not stated. |
| Models | `glm-5.4` (main, opus, sonnet), `glm-5.3-flash` (haiku, small). The guide's defaults still name GLM-4.7; its FAQ names GLM-5.4. | `MiniMax-M4[1m]` in every slot, per the guide |
| Data | Generally processed in Singapore. API data is used only for abuse prevention, safety and troubleshooting ([privacy policy](https://docs.z.ai/legal-agreement/privacy-policy.md), 2026-12-05). | The terms could not be read: the [privacy policy](https://platform.minimax.io/docs/guides/privacy-policy.md) page was empty. |

## Spike first (S0 item 21 method, as SP2)
- **Re-read the vendors' guides.** Record the following in `.ade/context/engines.md`, with links:
  - the base URL;
  - the key header;
  - the model ids;
  - each documented key shape;
  - the data terms.
- **Read MiniMax's terms.** Try its privacy policy and terms of service again.
  - If they still can't be read, the `terms` clause says so. The row stays owner-only either way.
- **Check the MiniMax model id.** Confirm that Claude Code passes `MiniMax-M4[1m]` through unchanged. `[1m]` is Claude Code's own 1M-context marker. If it doesn't pass through, use `MiniMax-M4`.
- **The live run needs the owner's keys.** The owner sets them with `bin/keys set glm` and `bin/keys set minimax`; a key is never in chat, argv or a file.
  - MiniMax needs an M Plan key.
  - Then run the checks DeepSeek passed: focus, agents, delegation, effort and remote. Record one go or no-go per feature, with the run's evidence.
  - No key means no live run: the rows land with no go line.

## Acceptance criteria
1. `glm_minimax_rows` (tests/test_providers.sh):
   - `providers` lists `glm` and `minimax`;
   - each row has `base_url`, `secret`, `label`, the model slots, `owner_only` 1 and `terms`;
   - base URLs live only in `bin/lib.sh`.
2. `glm_minimax_dry_run` (tests/test_providers.sh): `bin/work --provider glm|minimax --dry-run` sets exactly the provider's variables, and the key comes only through `apiKeyHelper`.
3. `glm_minimax_no_go` (tests/test_providers.sh):
   - with no go line, every feature exits 2 with `provider_no_go_reason`;
   - a client hub is refused with the row's `terms`.
4. `glm_minimax_keys` (tests/test_keys.sh):
   - `bin/keys` lists both, stored or missing, with where to get the key, and never a value;
   - neither name is accepted as a key of your own.
5. `glm_minimax_redaction` (tests/test_agent.sh): their documented key shapes are masked in delegated output, as are keys named as one (SP2).
6. `muse_gone` (tests/test_providers.sh, tests/test_keys.sh) replaces `glm_muse_gone`:
   - no `muse` row or key tool, and `bin/work --provider muse` exits 2;
   - the name scan looks for Muse only;
   - `doctor_flags_dropped_provider` uses `muse` as its dropped entry.
7. `providers_documented` (tests/test_providers.sh): every name `providers` prints is in the `## Ids` section of `providers.md` and in the README's key list.
8. **The owner's decision is recorded.**
   - ADR 0002 records it: "GLM and MiniMax added, owner-only, off until tested (owner, 2026-12-08); GLM's 2026-11-29 drop reversed".
   - engines.md records the spike.

## Source (ade-brain origin/main 62037e9)

`bin/lib.sh:124-125`
```bash
# kimi and qwen (story SP2): from each vendor's Claude Code guide, read 2026-11-29 (.ade/context/engines.md); no live run yet.
providers() { echo "deepseek kimi qwen"; }
```
```diff
-# kimi and qwen (story SP2): from each vendor's Claude Code guide, read 2026-11-29 (.ade/context/engines.md); no live run yet.
-providers() { echo "deepseek kimi qwen"; }
+# kimi and qwen (story SP2), glm and minimax (story SP4): from each vendor's Claude Code guide (.ade/context/engines.md); no live run yet.
+providers() { echo "deepseek kimi qwen glm minimax"; }
```

`bin/lib.sh:146-147` (the last row, qwen)
```bash
    qwen:owner_only) echo 1 ;;
    qwen:terms) echo "no client has approved sending its code to Alibaba Cloud, which keeps prompts and responses up to 30 days" ;;
```
```diff
     qwen:owner_only) echo 1 ;;
     qwen:terms) echo "no client has approved sending its code to Alibaba Cloud, which keeps prompts and responses up to 30 days" ;;
+    glm:base_url) echo "https://api.z.ai/api/anthropic" ;;
+    glm:secret) echo "glm-api-key" ;;
+    glm:label) echo "GLM (Z.ai) API key" ;;
+    glm:model|glm:opus|glm:sonnet) echo "glm-5.4" ;;
+    glm:haiku|glm:small) echo "glm-5.3-flash" ;;
+    glm:owner_only) echo 1 ;;
+    glm:terms) echo "no client has approved sending its code to Z.ai, where it is generally processed in Singapore" ;;
+    minimax:base_url) echo "https://api.minimax.io/anthropic" ;;
+    minimax:secret) echo "minimax-api-key" ;;
+    minimax:label) echo "MiniMax API key" ;;
+    minimax:model|minimax:opus|minimax:sonnet|minimax:haiku|minimax:small) echo "MiniMax-M4[1m]" ;;
+    minimax:owner_only) echo 1 ;;
+    minimax:terms) echo "MiniMax's API data terms could not be read, so where it keeps prompts and whether it trains on them is unknown" ;;
```

`bin/lib.sh:379-381` (bin/keys)
```bash
key_tools() { echo "anthropic deepseek kimi qwen gemini telegram"; }
key_secret() { case "$1" in anthropic) echo "anthropic-api-key" ;; deepseek|kimi|qwen) provider_field "$1" secret ;; gemini) echo "gemini-api-key" ;; telegram) channel_secret telegram ;; *) return 1 ;; esac; }
key_source() { case "$1" in anthropic) echo "console.anthropic.com" ;; deepseek) echo "platform.deepseek.com" ;; kimi) echo "platform.kimi.ai, Kimi API Platform" ;; qwen) echo "Alibaba Cloud Model Studio, Singapore" ;; gemini) echo "aistudio.google.com" ;; telegram) echo "@BotFather in Telegram" ;; *) return 1 ;; esac; }
```
```diff
-key_tools() { echo "anthropic deepseek kimi qwen gemini telegram"; }
-key_secret() { case "$1" in anthropic) echo "anthropic-api-key" ;; deepseek|kimi|qwen) provider_field "$1" secret ;; ...
-key_source() { case "$1" in ... qwen) echo "Alibaba Cloud Model Studio, Singapore" ;; gemini) ...
+key_tools() { echo "anthropic deepseek kimi qwen glm minimax gemini telegram"; }
+key_secret() { case "$1" in anthropic) echo "anthropic-api-key" ;; deepseek|kimi|qwen|glm|minimax) provider_field "$1" secret ;; ...
+key_source() { case "$1" in ... qwen) echo "Alibaba Cloud Model Studio, Singapore" ;; glm) echo "z.ai, a Standard API key (pay as you go)" ;; minimax) echo "platform.minimax.io, an M Plan key" ;; gemini) ...
```

`bin/keys:34-35`
```bash
  # nor a name ade reads as an AI tool's key in this list (ade-cli KEYS_ASKED/KEY_PROVIDERS still hold glm and muse)
  for t in $(key_tools) glm muse; do [ "$1" != "$t" ] && [ "$1" != "$(key_secret "$t")" ] || return 1; done
```
```diff
-  # nor a name ade reads as an AI tool's key in this list (ade-cli KEYS_ASKED/KEY_PROVIDERS still hold glm and muse)
-  for t in $(key_tools) glm muse; do [ "$1" != "$t" ] && [ "$1" != "$(key_secret "$t")" ] || return 1; done
+  # nor a name ade reads as an AI tool's key in this list (ade-cli KEYS_ASKED/KEY_PROVIDERS still hold muse)
+  for t in $(key_tools) muse; do [ "$1" != "$t" ] && [ "$1" != "$(key_secret "$t")" ] || return 1; done
```

`tests/test_providers.sh:697-702` (inside `glm_muse_gone`, renamed `muse_gone`)
```bash
  providers | tr ' ' '\n' | grep -qx glm && fail "glm row"
  provider_field glm base_url >/dev/null && fail "glm base_url"
  grep -qE '^ *glm:' bin/lib.sh && fail "glm case in lib.sh"
  conf 'HUB_PROVIDERS_ALLOWED="anthropic glm"' 'HUB_OWNED_BY_OWNER=1'
  out=$(dry --provider glm projects/demo 2>&1); assert_eq "$?" "2" "glm is an unknown provider"
  echo "$out" | grep -qF "no provider 'glm' in bin/lib.sh" || fail "glm refusal says there is no such provider: $out"
```
```diff
-  providers | tr ' ' '\n' | grep -qx glm && fail "glm row"
-  provider_field glm base_url >/dev/null && fail "glm base_url"
-  grep -qE '^ *glm:' bin/lib.sh && fail "glm case in lib.sh"
-  conf 'HUB_PROVIDERS_ALLOWED="anthropic glm"' 'HUB_OWNED_BY_OWNER=1'
-  out=$(dry --provider glm projects/demo 2>&1); assert_eq "$?" "2" "glm is an unknown provider"
-  echo "$out" | grep -qF "no provider 'glm' in bin/lib.sh" || fail "glm refusal says there is no such provider: $out"
+  providers | tr ' ' '\n' | grep -qx muse && fail "muse row"
+  provider_field muse base_url >/dev/null && fail "muse base_url"
+  grep -qE '^ *muse:' bin/lib.sh && fail "muse case in lib.sh"
+  conf 'HUB_PROVIDERS_ALLOWED="anthropic muse"' 'HUB_OWNED_BY_OWNER=1'
+  out=$(dry --provider muse projects/demo 2>&1); assert_eq "$?" "2" "muse is an unknown provider"
+  echo "$out" | grep -qF "no provider 'muse' in bin/lib.sh" || fail "muse refusal says there is no such provider: $out"
```
Also in that test:
- `tests/test_providers.sh:712`: the name scan becomes `'muse|meta-model'`.
- `:717`: the provider list gains `glm minimax`.
- `:719`: the README check gains `GLM MiniMax`.
- `:708-710`: the `k4.allowed` lines follow the new `bin/keys` lines; `.ade/context/hub-interface.md:50` names `muse` only.
- `tests/test_keys.sh:215-225` (and its run list at `:228`) and `test_providers.sh:334-338` change the same way: glm out, muse kept.
- `templates/hub/README.md:43`: the key list gains `glm, minimax`.

## Out of scope
- **ade-cli's `ade setup` list.** It still offers "GLM (needs the live check)" and "Muse", and doesn't offer Kimi, Qwen or MiniMax (`ade:1122-1123`, `:1461`, `:1630`, `:1660`, `:2866`). That needs a follow-up ade-cli story.
  - The builder reads, without changing it, what ade-cli's GLM choice does against the new row, and records it in Notes.
- The orchestrator on a provider (SP3).
- Xiaomi MiMo, Doubao and LongCat: no Claude Code guide was found for any of them.

## Notes
- The cost is about 4 agent runs: the build, the gate, a thorough review and an adversarial pass, with at most one fix round.
- Queued after PC6 and the API-key stories (K5, MK1, DC1), as the owner picked.

**From the build (2026-12-14):**
- **The MiniMax id is `MiniMax-M4`, not `MiniMax-M4[1m]`.** The diff above shows the id from before the spike. Claude Code
  2.1.346 sent `MiniMax-M4` for `MiniMax-M4[1m]`: it drops the suffix and adds the `context-1m-2025-08-07` beta header. This
  was seen on a local fake server with a fake key. Whether MiniMax accepts the id still needs a live run with a real key.
- **Z.ai's guide now names `glm-5.4[1m]`.** The row keeps the approved ids with no suffix. The suffix and
  `CLAUDE_CODE_AUTO_COMPACT_WINDOW` are recorded in engines.md as untested.
- **AC5 needed no new code.** Neither vendor documents a key shape, and `bin/agent.py` already hides a key that is named as
  one. The test fails when those patterns are removed from a scratch copy. A bare
  key with no name next to it is masked only if it matches a general shape already there (`sk-...`, 32 or more characters).
- **MiniMax's terms still can't be read**, so the `terms` clause stands.
- **ade-cli's GLM choice** (code read only, checkout at ffd7931; not run). `ade setup` asks for a GLM key and calls
  `bin/keys set glm`, which exits 2 today and will now store `glm-api-key`. It then runs `bin/agent --live-test glm`. By the
  code, `candidate_refusal` refuses that: a client hub gets the row's `terms`, an owner's hub gets "no delegation go". So
  GLM can't become the everything agent or a focus agent through `ade setup` until a live run adds go lines. The person
  is asked for a key that nothing can use yet, which the follow-up ade-cli story should handle. Muse is still refused.
- **`ade keys` asks for GLM's key, not MiniMax's** (ade-cli main 28b480c, read only: `KEYS_ASKED="deepseek glm muse gemini"`).
  It now stores a GLM key that nothing can use yet. It never asks for Kimi's, Qwen's or MiniMax's: `bin/keys set <tool>`
  does. The README says so. The same follow-up ade-cli story should handle this.
- **Upgrade edges:**
  - A hub may hold a key of its owner's own named `minimax` (K4 allowed the name). Nothing renames, moves or removes it. It
    isn't the tool's key, so the `minimax` line says missing until `bin/keys set minimax` stores `minimax-api-key`.
  - The list, `bin/keys set minimax` and `bin/keys forget minimax` now say that the old one is there, that `bin/secret minimax`
    reads it and that `bin/secret --forget minimax` removes it. The same goes for a secret under any tool's bare name.
  - `bin/keys share <who> --all` seals it under its own name, next to the tool's key (fix round: before it, `--all` sealed
    nothing, or left the own key out). `bin/keys share <who> minimax` still means the tool's key.
  - A hub from before SP2 stored its GLM key as `zai-api-key`. The new row reads `glm-api-key`, so the key is set again.

## Verification
Reviewer (a subagent that did not build it), 2026-12-14, on fa2f10e in a clean detached worktree. Two full runs: the first
red, the second green.
```
bash tests/run.sh   # run 1, 20:35 to 21:32: exit 1, 71 ok, 1 FAIL, 3421 s
FAIL  test_events.sh
FAIL: hook_deadline: took 2248 ms with a slow git and a held lock

bash tests/run.sh   # run 2, 21:41 to 22:38: exit 0, 72 ok, 0 FAIL, 3436 s
```
- **The red run** is a timing check (limit 2000 ms) on a loaded Mac, tracked as ade-brain issue #163. This story does not
  change `tests/test_events.sh`, `bin/inbox` or `bin/events.py`. Timed 8 times each under load, fa2f10e took 1756 to
  1988 ms (0 over the limit) and its parent without this story, 02e7d08, 1747 to 2040 ms (1 over). Nothing was changed
  between the two runs.
- **Tests**, one per criterion:

| Criterion | Test |
|---|---|
| 1 | `glm_minimax_rows` |
| 2 | `glm_minimax_dry_run` |
| 3 | `glm_minimax_no_go` |
| 4 | `glm_minimax_keys` |
| 5 | `glm_minimax_redaction` |
| 6 | `muse_gone` (test_providers.sh, test_keys.sh), `doctor_flags_dropped_provider` |
| 7 | `providers_documented` |
| 8 | `glm_minimax_recorded` |
| fix round | `own_key_under_tool_name`, `share_all_upgrade`, `keys_own_note` |

- **Breaking the code on purpose**: on 3deb0b3 the tests caught 23 of 25 breaks. One miss, the owner rule in
  `candidate_refusal`, was fixed in the fix round. The other, the `authorization` pattern, is covered by the Bearer rule.
  On f364371 they caught 12 of 12 breaks of the fix.
- **Review**: high risk, one thorough and one adversarial pass, one fix round (f364371). The one material finding was that
  `bin/keys share <who> --all` sealed nothing, or left out a key of the person's own stored as `minimax`. It is closed;
  nothing material is left. No way was found for a client hub to use either provider, or for a key to reach another vendor.
- **Merge**: neither merge (3137294, fa2f10e) has hand edits, and this story's patch is the same before and after them.
- **Not tested**: nothing was run against the real GLM or MiniMax services, so both rows stay off. Also not tested: the real
  Keychain and 1Password (fakes only), `--all` on 1Password, the `pass` store, and Linux. `bin/agent --live-test` was read,
  not run.

## Open points (2026-12-14, from the review; none material, none fixed here)
1. With only a key of your own named `minimax`, `bin/keys share <who> minimax` is refused without saying that `--all` would
   share it.
2. One stored name with a space or an odd character makes `bin/keys share <who> --all` seal nothing. Older than this story.
3. With 1Password locked, `bin/keys` prints the "locked" message 10 times (7 on main) and `bin/keys forget` prints it twice.
4. Only this story, not the hub, says that a GLM key stored as `zai-api-key` must be set again.
5. In engines.md, runs m1 and m2, and the note that m5's looping answer was switched off by hand, rest on the builder's
   account: the request log does not hold them.
