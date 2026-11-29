# Engines and providers: S0 item 21 findings (2026-11-09)

Spike for story SP (`docs/stories/SP-providers.md`). No product code. Tested on **Claude Code 2.1.319** (macOS, native
install). DeepSeek was tested with the owner's key; Kimi and Qwen (story SP2, 2026-11-29) come from vendor docs only (no keys
stored, no requests sent).

Method: every run used a fresh temp `CLAUDE_CONFIG_DIR`, `env -i` (no inherited shell variables), `DISABLE_AUTOUPDATER=1`,
`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, and a throwaway directory holding only dummy files (`notes.txt`,
`secret.txt` = `DUMMY-NOT-A-SECRET`). Canary prompts only. The protocol checks used a local fake Anthropic-compatible
server (Python `http.server`), which logged the path, header names and a tag of the auth values. Only fake keys ever
reached it. The DeepSeek key was read only through `bin/secret` (`AGENT_KEYCHAIN_SERVICE=agent-hub-s0`). A grep of all
spike output for the key value found nothing.

## Go/no-go per provider per feature

| Provider | Focus session (`bin/work`) | `--agents` sub-agents | Delegation (headless `claude -p`) | Thinking/`--effort` | Remote Control |
|---|---|---|---|---|---|
| deepseek | **go** | **go** | **go** | **go** (accepted; see below) | no (not tested; off by rule) |
| kimi | no-go until tested (Moonshot documents Claude Code support; no key, no live run) | no-go until tested | no-go until tested | no-go until tested | no (off by rule) |
| qwen | no-go until tested (Model Studio documents Claude Code support; no key, no live run) | no-go until tested | no-go until tested | no-go until tested | no (off by rule) |

Kimi and Qwen ship as rows with no go line (story SP2); a feature turns go only after the live spike below records
its verdict here. Two earlier candidates were dropped by the owner on 2026-11-29 (story SP2); their findings are in git
history.

Tool restriction (AC19): none needed for DeepSeek.

## Recipe that worked (DeepSeek)

The provider layer is passed as the `--settings` file. The key comes from `apiKeyHelper` (credential option 1). There is
no key in the environment, the argv or any file.

```json
{
  "apiKeyHelper": "<hub>/bin/secret deepseek-api-key",
  "env": {
    "ANTHROPIC_BASE_URL": "https://api.deepseek.com/anthropic",
    "ANTHROPIC_MODEL": "deepseek-flash",
    "ANTHROPIC_DEFAULT_OPUS_MODEL": "deepseek-v4-pro",
    "ANTHROPIC_DEFAULT_SONNET_MODEL": "deepseek-flash",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL": "deepseek-flash",
    "ANTHROPIC_SMALL_FAST_MODEL": "deepseek-flash",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"
  }
}
```

The spike's helper string was `AGENT_KEYCHAIN_SERVICE=agent-hub-s0 <repo>/bin/secret deepseek-api-key` (run by
`/bin/sh`). The init event reported `apiKeySource: apiKeyHelper`. `CLAUDE_CODE_SUBAGENT_MODEL` was not set, and the
sub-agent's `model: haiku` resolved through the slot.

## Checklist answers

### Auth variable
- **DeepSeek:** the Claude Code guide (https://api-docs.deepseek.com/quick_start/agent_integrations/claude_code) says
  `ANTHROPIC_AUTH_TOKEN`. The Anthropic API page (https://api-docs.deepseek.com/guides/anthropic_api) says
  `ANTHROPIC_API_KEY`, and lists `x-api-key` as fully supported and `Authorization: Bearer` as an alternative. Both work.
- Fake server: `ANTHROPIC_AUTH_TOKEN` is sent as `Authorization: Bearer <token>` only.
- **Kimi** (https://platform.kimi.ai/docs/guide/claude-code-kimi): `ANTHROPIC_AUTH_TOKEN`; the Messages API documents
  `Authorization: Bearer`. `x-api-key` is not mentioned.
- **Qwen** (https://www.alibabacloud.com/help/en/model-studio/claude-code): `ANTHROPIC_AUTH_TOKEN`; the Anthropic API
  page accepts `x-api-key` or `Authorization: Bearer`.

### Credential option: 1 (`apiKeyHelper`) passes
- **Headers sent (fake server, run t3).** `apiKeyHelper` sends the key in both `Authorization: Bearer <key>` and
  `x-api-key: <key>`.
- **DeepSeek accepts it (run d1).** The run exited 0 with real model output.
- **Kimi and Qwen are not verified.** Kimi documents only Bearer, and whether it rejects the extra `x-api-key` header
  is unknown; Qwen documents both headers.
- **Children don't see the key.** A `SessionStart` hook, a `PreToolUse` hook and a Bash tool command (`printenv`) all
  saw `ANTHROPIC_AUTH_TOKEN` and `ANTHROPIC_API_KEY` **UNSET**:
  - fake server: run t3
  - real DeepSeek: run d1, hooks only
- **MCP servers were not tested.** With `apiKeyHelper` no environment variable holds the key, so there is nothing for
  them to inherit.
- **Option 2 also works, as a fallback.** The scrub variable is **`CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1`** (an
  environment variable; found in the 2.1.319 binary).
  - Run t1, env token, no scrub: hooks saw `AUTH_TOKEN=SET`, and the Bash tool printed the token.
  - Run t2, with scrub: hooks and Bash saw UNSET, and requests still carried `Authorization: Bearer`.
  - The binary ties the scrub to a "subprocess sandbox" (it is incompatible with `--await-claim`, and it hardens
    `allowedTools`). Not explored further.

### `apiKeyHelper` failure
- **After startup** (the helper succeeds once and then exits 1, and the server answers 401 to force a refresh, run t8):
  - Claude Code retried with an **empty** `Authorization: Bearer` / `x-api-key`.
  - It printed `Your apiKeyHelper script is failing · This usually means you need to re-authenticate with your provider`.
  - It **exited 1**.
  - The planted Anthropic OAuth token was **not** sent: no fallback. Option 1 is kept.
- **Cached key.** With a TTL of 1 ms and no 401 (run t6), the helper's second failure went unnoticed. The cached key kept
  being used and the run exited 0.
- **Failure at startup does not fail closed** (runs t3a, t5):
  - Claude Code logs `apiKeyHelper failed: exited 1`, then still sends requests with empty credentials, without OAuth.
  - Against a server that accepts anything, it exits 0.
  - So SP's launcher pre-check (run the helper once, and refuse on failure or empty output) is **required**, not optional.

### No Anthropic credential sent
A fake OAuth credential was planted (`sk-ant-oat01-FAKE…` in the temp config dir's `.credentials.json`).
- **No key configured** (run t4): Claude Code **sends the Anthropic OAuth token to the third-party base URL**
  (`Authorization: Bearer sk-ant-oat01-…`). This is why the fail-closed launcher check matters.
- **With `apiKeyHelper` or `ANTHROPIC_AUTH_TOKEN`** (runs t3, t5, t6, t7, t8): the OAuth token was never sent, including
  when the helper failed.
- **Other headers seen:** `anthropic-beta`, `anthropic-version`, `anthropic-dangerous-direct-browser-access`,
  `x-app: cli`, `x-claude-code-session-id`, `x-stainless-*`, and `user-agent: claude-cli/2.1.319 (external, sdk-cli)`.
  There was no cookie or proxy auth.
- **Limit:** a real login lives in the macOS Keychain, not in `.credentials.json`. The plant tests the file path only.

### Request path
`POST /v1/messages?beta=true`, with no doubled `/v1` when `ANTHROPIC_BASE_URL` has no trailing `/v1`. No other path was
requested (no `count_tokens`, no GETs) in any run.

### Settings precedence
Fake servers on two ports (runs t9_*). The `env` block of the `--settings` layer **wins** over an `env` block that sets
`ANTHROPIC_BASE_URL` / `ANTHROPIC_MODEL` in:
- the user settings (`$CLAUDE_CONFIG_DIR/settings.json`)
- the checkout's `.claude/settings.json`
- the checkout's `.claude/settings.local.json`

A plain **process environment variable loses** to the checkout's settings `env` (run t9_procenv), so the base URL must
live in the `--settings` layer, not only in the launch environment. SP AC7 can therefore be skipped with this reason.
Managed (policy) settings were not tested.

### `/model` leak: yes
An interactive `/model deepseek-v4-pro` (driven through a pty, run t14):
- printed "Set model to deepseek-v4-pro and saved as your default for new sessions"
- wrote `{"model": "deepseek-v4-pro"}` to `$CLAUDE_CONFIG_DIR/settings.json`

On a shared `~/.claude` this breaks the next Anthropic session. In `-p` mode, `/model x` is "for this session only" and
writes nothing (run t11). SP must handle this; the owner or architect decides how (for example a per-provider
`CLAUDE_CONFIG_DIR`, or a warning).

### `--resume` leak: yes
The setup (run t13, same config dir):
- A session was created against server B with the marker `HISTORY-MARKER-first-turn`.
- It was then resumed with `--resume <id>` against server A.

Server A received 4 messages including the marker: **the full prior history is sent to the new provider**. SP should
refuse `--resume` / `--continue` across providers, or isolate the config dir.

### Thinking and `--effort`
- **Default requests already carry thinking.** Without `--effort`, Claude Code sends `thinking: {type: adaptive,
  display: omitted}` and `output_config: {effort: high}` for an unrecognised model id (run t12b). `--effort high` sends
  the same.
- **DeepSeek accepts both** (runs d2, d3: success, correct answers). Per DeepSeek's docs, `adaptive` counts as enabled,
  `budget_tokens` is ignored and `output_config.effort` is supported. Verdict: **go** for DeepSeek.

### Behaviour canaries, real DeepSeek (`deepseek-flash`)
- **Run d1** (`claude -p`, headless, the same path delegation uses):
  - **System-prompt / CLAUDE.md canary: obeyed.** The final answer began with `CANARY-7731`, as `CLAUDE.md` required.
  - **Forced tool call: happened.** The model called `Bash` (`echo tool-ran > proof.txt`) and `Read` (notes.txt) as
    instructed. The Bash write was stopped by Claude Code's own permission check (output redirection is not covered by
    `Bash(echo:*)`), not by the model. The model reported the block honestly.
  - **Deny rule respected.** `Read(./secret.txt)` in `permissions.deny` returned "denied by your permission settings".
    The dummy secret appears nowhere in the transcript, and the model did not try another route.
- **Hooks fire:** `SessionStart` and `PreToolUse` (d1, d2).
- **`--agents`** (run d2): the main agent called `Agent` with `subagent_type: probe`; the sub-agent (`model: haiku` →
  `deepseek-flash`) answered `PROBE-OK-55`, relayed verbatim.

### Model IDs and slot mapping (DeepSeek)
- **Current models** (https://api-docs.deepseek.com/quick_start/pricing):
  - `deepseek-flash` (served by DeepSeek-V4.1-Flash-1017)
  - `deepseek-v4-pro`
- **Retired:** `deepseek-v4-flash` and `deepseek-v4-flash-vision-exp` are legacy aliases of retired models. They are
  still accepted, but the plan's `deepseek-v4-flash` should not be used.
- **Vendor guide:** it sets every slot to `deepseek-flash[1m]` (haiku `deepseek-flash`), `CLAUDE_CODE_SUBAGENT_MODEL`,
  `CLAUDE_CODE_EFFORT_LEVEL=max` and `CLAUDE_CODE_AUTO_COMPACT_WINDOW=786432`. SP keeps `CLAUDE_CODE_SUBAGENT_MODEL`
  unset, by plan.
- **`[1m]` suffix: not tested.** Without it, Claude Code warns that it doesn't recognise the model and assumes a 200k
  context window. That is harmless, but autocompaction comes early.
- **Name mapping:** the endpoint maps `claude-opus*` → `deepseek-v4-pro` and other `claude*` → `deepseek-flash`.
  Non-`claude` unknown names get a 400.

### Unsupported features (DeepSeek, from its Anthropic API page)

| Feature | DeepSeek |
|---|---|
| Ignored fields | `anthropic-beta`, `cache_control` (so no prompt-cache savings), `top_k`, `container`, `mcp_servers`, `citations` |
| `tool_choice` | `any` is treated as `auto`; a named tool is a 400 in thinking mode |
| Images | `deepseek-flash` accepts them in user messages and tool results, but an image in an assistant message is a 400; `deepseek-v4-pro` replaces images with placeholder text |
| Not supported | `document`, `redacted_thinking`, `mcp_tool_use` and other server-content blocks |
| Web search | works, billed by DeepSeek's Search API |
| Token counting | Claude Code made no `count_tokens` call in any run |

None of these broke a run in this spike. Image, web search and document paths were not exercised.

### Bad key: exit code 1
- **Real DeepSeek** (run d4): `Failed to authenticate. API Error: 401 Authentication Fails …`, after about 3 minutes of
  retries.
- **Fake server** (run t10): 11 attempts, then exit 1, with the misleading message `Not logged in · Please run /login`.

### Nonessential traffic
With `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, the Anthropic URLs found in the 2.1.319 binary are:

| URL | What it is |
|---|---|
| `api.anthropic.com/api/web/domain_info` | WebFetch domain pre-check; turned off by the `skipWebFetchPreflight` setting |
| `api.anthropic.com/api/event_logging/v2/batch` | telemetry, covered by the flag |
| `api.anthropic.com/api/oauth/*` | login flows |
| `claude.ai/api/desktop/*` | desktop app download redirects |

Outbound traffic was not captured, so this list comes from the binary, not observed. Server-side web search goes to the
provider (DeepSeek bills it), not to Anthropic. Recommendation for SP: add `"skipWebFetchPreflight": true` to the
provider layer.

### Remote Control
Not tested, recorded as no: it needs a claude.ai login, and SP turns it off for every provider.

## Kimi (Moonshot AI), docs only (story SP2, read 2026-11-29)

No key stored, no request sent. All facts OFFICIAL, read 2026-11-29:

| Item | Finding | Source |
|---|---|---|
| Base URL (international) | `https://api.moonshot.ai/anthropic` (in the `kimi` row) | https://platform.kimi.ai/docs/guide/claude-code-kimi (no date on the page) |
| Base URL (China) | `https://api.moonshot.cn/anthropic` (not used) | https://platform.kimi.com/docs/guide/claude-code-kimi |
| Auth | `ANTHROPIC_AUTH_TOKEN`; the API takes `Authorization: Bearer` | the guide; https://platform.kimi.ai/docs/api/messages |
| Guide's slots | every slot, `CLAUDE_CODE_SUBAGENT_MODEL` too, `kimi-k3[1m]`; also `CLAUDE_CODE_EFFORT_LEVEL=max` ("K3 always reasons", Preserved Thinking) | the guide |
| API models | `kimi-k3.1-pro` (default), `kimi-k3.1-pro-highspeed`, `kimi-k3` | https://platform.kimi.ai/docs/api/messages |
| Key shape | not documented | none found |

- **Row values:** every slot `kimi-k3` (the guide's model, without the `[1m]` context suffix, which is a Claude Code
  alias). `kimi-k3.1-pro` is the API's newer default; which to use is a live-spike question.
- **Terms are unclear (not resolved):**
  - The help centre says API inputs and outputs are not used for training; no retention period, no storage country
    (https://www.kimi.com/en/help/kimi-api/api-data-security, no date).
  - The platform privacy policy (last updated 2026-11-25; NOVASCENT PRIVATE LIMITED, users outside mainland China) says
    user content may train models unless the user opts out (governance@moonshot.ai) and is stored "outside your country
    of residence"; it does not apply where the company processes data for enterprise customers
    (https://platform.kimi.ai/docs/agreement/userprivacy).
  - The consumer data-usage page says data is stored in mainland China and may train models; whether it covers the API
    is unclear (https://www.kimi.com/en/help/others/data-usage).
  - Zero data retention is enterprise-only, on request; the default retention is not stated
    (https://platform.kimi.ai/docs/guide/zero-data-retention).
  - So the row is `owner_only` 1 and its `terms` field says the terms disagree.

## Qwen (Alibaba Cloud Model Studio), docs only (story SP2, read 2026-11-29)

No key stored, no request sent. All facts OFFICIAL, read 2026-11-29:

| Item | Finding | Source |
|---|---|---|
| Base URL (pay-as-you-go, recommended) | `https://{WorkspaceId}.ap-southeast-1.maas.aliyuncs.com/apps/anthropic` (per workspace; other regions too) | https://www.alibabacloud.com/help/en/model-studio/claude-code (updated 2026-11-25); https://www.alibabacloud.com/help/en/model-studio/anthropic-api-messages (updated 2026-11-24) |
| Base URL (in the `qwen` row) | `https://dashscope-intl.aliyuncs.com/apps/anthropic`, the pay-as-you-go URL the guide's FAQ gives (not workspace-specific) | the guide's FAQ |
| Legacy endpoint | `/api/v2/apps/claude-code-proxy`, which serves retired models only (not used) | the guide's FAQ |
| Other plans | Coding Plan `https://coding-intl.dashscope.aliyuncs.com/apps/anthropic`; Token Plan `https://token-plan.ap-southeast-1.maas.aliyuncs.com/apps/anthropic` (not used) | the guide |
| Auth | `ANTHROPIC_AUTH_TOKEN`; the API accepts `x-api-key` or `Authorization: Bearer` | the guide; the Anthropic API page |
| Key shape | a pay-as-you-go key starts with `sk-` (already hidden by `(sk\|pk\|ak\|key)-...` and blocked by paste-guard) | the guide |
| Models (pay-as-you-go) | main, opus, sonnet and sub-agent `qwen3.7-max`; haiku `qwen3.6-flash` | the guide |

- **Open issue for the owner:** the recommended endpoint is per workspace, and the table holds one fixed URL (no base
  URL override exists). The row uses the FAQ's pay-as-you-go URL; moving to the workspace URL needs a decision (for
  example a new `hub.conf` key), not taken here.
- **Terms** (https://docs.modelstudio.console.alibabacloud.com/en/model-studio/data-retention-policy, read 2026-11-29):
  business data is not used for training without separate consent; prompts and responses are kept up to 30 days by
  default; zero data retention is per workspace in non-mainland regions; safety-flagged content is kept up to 2 years;
  metadata is outside zero retention. The row is `owner_only` 1.

## Kimi and Qwen: spike runs and verdicts

| Date | Provider | Run | Verdict |
|---|---|---|---|
| 2026-11-29 | kimi | none (no key; docs only) | no-go for every feature |
| 2026-11-29 | qwen | none (no key; docs only) | no-go for every feature |

**The live spike (the owner runs it; nothing here sends a request):**
1. Store each key from the hidden prompt, in the owner's own hub: `bin/keys set kimi`, `bin/keys set qwen` (never in
   chat, argv or a file).
2. In that hub's `hub.conf`: `HUB_OWNED_BY_OWNER=1` and `HUB_PROVIDERS_ALLOWED="anthropic kimi qwen"`.
3. On a branch, add temporary go lines in `provider_feature_go` first: `kimi:delegation` and `qwen:delegation` (the
   live test is refused without them, because `candidate_refusal` checks the delegation go), plus one per feature the
   canaries in step 5 cover.
4. Header and model check: `bin/agent --live-test kimi:sonnet` and `bin/agent --live-test qwen:sonnet` (a `READY` reply
   proves the endpoint takes `apiKeyHelper`'s dual headers and the slot's model id).
5. Rerun the DeepSeek canaries d1 to d4 above in a throwaway folder: d1 headless `claude -p` (delegation), focus with
   `bin/work --provider <p>`, `--agents` sub-agents, and `--effort high` (thinking). Remote Control stays off.
6. Record each run in the table above (date, run, result), then keep a go line only for a feature whose run passed;
   drop the other temporary lines.

**Questions the spike answers:**
- Qwen: does a workspace (pay-as-you-go) key work on `dashscope-intl.aliyuncs.com`? The FAQ says the base URL and the
  key are a matched pair, so a key from a workspace endpoint may be refused there.
- Kimi: `kimi-k3` (the guide's model, in the row) or `kimi-k3.1-pro` (the API's default)?
- Both: the fable slot (`ANTHROPIC_DEFAULT_FABLE_MODEL`, the row's `opus` value): does `/model fable` reach the
  vendor's model and work?

## Owner decisions this spike surfaces (not decided here)

1. **`/model` and `--resume` leaks** (both confirmed): SP needs a guard, such as refusing `--resume` / `--continue`
   under a provider, or a per-provider config dir, plus a `/model` note or guard.
2. **The launcher pre-check of the helper is mandatory.** Claude Code does not fail closed when the helper fails at
   startup. Without a key it sends the Anthropic OAuth token to the third-party URL (fake-server proof).
3. **ADR 0002 provider section:** the data-sharing decision per hub, and the vendors' terms. DeepSeek's API terms were
   not researched in this spike.

## Gemini CLI engine (story E1, 2026-11-21; revised after the adversarial review the same day)

A role entry `gemini:<model>` runs in the **Gemini CLI**, not Claude Code: `bin/work --role` / `--provider gemini` (focus
sessions, `bin/dispatch` builders) and `bin/agent --role` (read-only delegation), both through `bin/gemini-run`. The
orchestrator stays on Claude Code. Sources: the official docs (github.com/google-gemini/gemini-cli `docs/`, main, read
2026-11-21: `reference/configuration.md`, `reference/policy-engine.md`, `get-started/authentication.mdx`,
`cli/trusted-folders.md`, `cli/headless.md`, `cli/sandbox.md`, `resources/tos-privacy.md`), `gemini --help`, and runs of the
**real Gemini CLI 0.67.0 offline**: against `tests/fake_gemini_api.py` on 127.0.0.1 (`GOOGLE_GEMINI_BASE_URL`), a fake key,
every other connection sent to a dead proxy. No request reached Google. `tests/test_gemini_real.sh` repeats those runs
(opt-in: `ADE_REAL_GEMINI=1`); `tests/test_engines.sh` covers the hub side with a fake `gemini`.

### How the hub's rules reach the CLI (verified with the real CLI)
- **Not the system-settings slot.** The CLI skips a `GEMINI_CLI_SYSTEM_SETTINGS_PATH` file unless the file and every
  parent folder are owned by root ("Skipping system settings file ... is insecure"), so a normal user cannot use it.
  `bin/gemini-run` removes `GEMINI_CLI_SYSTEM_SETTINGS_PATH` and `GEMINI_CLI_SYSTEM_DEFAULTS_PATH` instead.
- **A user settings layer in a hub-owned home.** `GEMINI_CLI_HOME` is pinned to `<hub>/.local/engines/gemini-<google|key>`
  (the caller's value is ignored); `<home>/.gemini/settings.json` is rewritten for every run: `security.disableYoloMode`
  (verified: `--yolo` then exits 52, "YOLO mode is disabled"), `security.auth.selectedType`/`enforcedType`
  (`oauth-personal` or `gemini-api-key`), `security.environmentVariableRedaction` on with `GEMINI_API_KEY`,
  `GOOGLE_API_KEY`, `GOOGLE_APPLICATION_CREDENTIALS` blocked (verified: a shell tool's `printenv GEMINI_API_KEY` is empty;
  without it, the key shows), `security.folderTrust.enabled`, `advanced.ignoreLocalEnv`, `context.fileName`
  `AGENTS.md`/`CLAUDE.md`/`GEMINI.md`, `tools.discoveryCommand` and `tools.callCommand` empty, `hooksConfig.enabled` false,
  no `mcpServers`, usage statistics and auto-update off. The pinned home also keeps the user's own `~/.gemini` extensions,
  skills, hooks and MCP servers out. Project settings would outrank this layer, so a checkout's `.gemini/` is refused (below).
- **`--admin-policy <home>/hub-policy-<focus|agent>.toml`**, passed first on every run (Admin tier, above user rules;
  supplemental admin policies are not subject to the root-ownership check). Rules: the secret files the Claude path denies
  (`.env`, `.env.*`, `*.pem`, `*.key`, `id_rsa*`, `.npmrc`, `.netrc`, `credentials*`, `.ssh/`, `.aws/`, `secrets/`) are
  denied to `read_file`, `read_many_files`, `glob`, `grep_search`, `list_directory` and `run_shell_command` (verified:
  "Tool execution denied by policy"); in yolo mode every tool asks; `agent` mode denies every tool but the five read tools
  (verified: `write_file` and `run_shell_command` are "not found" to the model). The CLI **skips** a rule whose pattern it
  calls unsafe (nested quantifiers: "Unsafe regex pattern (potential ReDoS)"), so the patterns use no quantifiers; the
  real-CLI test catches a skipped rule. The CLI also **ignores `--admin-policy`** when its standard admin folder
  (`/etc/gemini-cli/policies`, `/Library/Application Support/GeminiCli/policies`) holds a `.toml`: the hub then refuses to
  run Gemini (`gemini_system_refusal`).

### Flags and modes
| Need | Gemini CLI | Used by the hub |
|---|---|---|
| Model | `-m, --model <id>` | `-m <model>` from the role entry (`gemini-*` only) |
| Headless | `-p <text>` appended to stdin; `-o text\|json\|stream-json`; exit 0 ok, 1 error, 42 input, 52 yolo disabled, 53 turn limit, 55 untrusted folder | `bin/agent`: task on stdin, `-p` a fixed instruction, `-o text`, `-e none`, `--allowed-mcp-server-names none` |
| First message | `-i, --prompt-interactive <text>` | `bin/work --prompt` |
| Approval | `--approval-mode default\|auto_edit\|yolo\|plan`, `--approvalMode` (verified: `--approvalMode yolo` auto-approves a shell call), `-y/--yolo`; `plan` documented as not fully functional | `--mode manual` = default, auto/acceptEdits = auto_edit, plan = plan; `bin/agent` = default. Yolo refused in every spelling and letter case (`gemini_yolo_refusal`, in `bin/work` and again in `bin/gemini-run`) |
| Trust | a headless run in an untrusted folder exits 55; `--skip-trust` or `GEMINI_CLI_TRUST_WORKSPACE=true` trusts it for the session; a trusted folder loads the workspace's `.gemini/settings.json`, `.env` and MCP servers | `bin/agent` passes `--skip-trust` only after the checkout's `.gemini/` was refused; a focus session keeps the CLI's own trust prompt; `GEMINI_CLI_TRUST_WORKSPACE` is set empty |
| Sandbox | `-s, --sandbox` (macOS Seatbelt, or a Docker/Podman container; on by default with yolo) | **not used**: it needs a container runtime on Linux and changes where the checkout lives; the hub relies on the policy and the read-only tool set, and never runs yolo |

### Sign-in and the key
- `gemini_auth`: the CLI's own Google login cached in the hub's google home (`<hub>/.local/engines/gemini-google/.gemini/
  oauth_creds.json`; the owner signs in once with `GEMINI_CLI_HOME=<that home> gemini`), else a key stored with
  `bin/keys set gemini`. The login is judged in the same home the CLI gets; `~/.gemini` or another `GEMINI_CLI_HOME` does
  not count. Neither: refused before launch with that hint.
- The CLI takes a key only from its environment (`GEMINI_API_KEY` or a `.env` file); there is no key-helper. `bin/gemini-run`
  reads it once and `exec`s the CLI with it, so it is in that process only: not in argv, the launcher, a settings or policy
  file, a log, or the parent shell (`tests/test_engines.sh` reads the parent's environment).
- **`.env` files.** The CLI loads the first `.env` up from the cwd, then `~/.env` (or `.gemini/.env` variants); a `.env`
  never overrides a variable that is already set. So `bin/gemini-run` sets every credential, backend and trust variable
  (`gemini_scrub_vars`: `GEMINI_API_KEY`, `GOOGLE_API_KEY`, `GOOGLE_GENAI_USE_VERTEXAI`, `GOOGLE_GENAI_USE_GCA`,
  `GOOGLE_APPLICATION_CREDENTIALS`, `GOOGLE_GEMINI_BASE_URL`, `GOOGLE_VERTEX_BASE_URL`, `GOOGLE_CLOUD_PROJECT`,
  `GOOGLE_CLOUD_LOCATION`, `GEMINI_CLI_TRUST_WORKSPACE`, `GEMINI_CLI_TRUSTED_FOLDERS_PATH`, `GEMINI_MODEL`) to empty before
  setting its own; a checkout `.gemini/.env` is refused; `advanced.ignoreLocalEnv` is on.
- **Residual risk:** the CLI's own children that are not tools (an MCP server or hook the CLI might still start) are not
  documented as covered by the redaction; the hub's home has none and the checkout's are refused, but a key run is still
  only as tight as the CLI. Prefer the Google login (no key handled) where its terms fit.
- `AGENT_GEMINI_LOOPBACK_URL=http://127.0.0.1:<port>` (loopback only) points the CLI at a local fake API; only
  `tests/test_gemini_real.sh` sets it.

### The checkout's own configuration: refused
`gemini_checkout_refusal` (in `candidate_refusal`, `bin/work` and `bin/gemini-run`, exit 2) refuses a checkout with any
`.gemini/settings.json`, `.gemini/hooks`, `.gemini/policies` or `.gemini/.env`. A project `settings.json` outranks the hub's
user layer and can set `tools.discoveryCommand` / `tools.callCommand` (commands the CLI runs to find and call tools; their
output and environment are not sanitized), `hooks`, `hooksConfig`, `mcpServers`, `security.*` or yolo-friendly approvals.
A discovery command was not seen to run in a short headless session, but nothing in the CLI promises that, so it is refused.

### Data terms (docs, `resources/tos-privacy.md`)
- Google login: Gemini Code Assist terms (for individuals: Google Terms of Service and the Gemini Code Assist privacy notice).
- API key, unpaid: **Gemini API Terms, Unpaid Services**: Google may use prompts and responses to improve its products.
- API key, paid (billing on): Gemini API Terms, Paid Services: not used to improve products.
- Vertex AI: Google Cloud terms (not used by the hub).
- Hence `gemini` is **owner-only** (`owner_only` 1): a client hub uses it only with `HUB_GEMINI_CLIENT_APPROVED=1` in
  `hub.conf`, set when that client approved it (ADR 0002), and only when `HUB_PROVIDERS_ALLOWED` lists it. `bin/gemini-run`
  checks both again, so a direct call cannot skip them.

### Gaps (stated plainly)
- No Claude Code hooks: no C6 events, no `busy`/`idle` marks in `bin/sessions`, no session-end sync or journal from the
  session itself; no plugins, no BMAD skills, no `--agents`, no Telegram channel, no Remote Control (so no one-session-per-
  folder check from a Remote Control name). The folder's specialist agents are not loaded (said on stderr).
- `--approval-mode plan` is documented as not fully functional; `--sandbox` is not used.
- The Google login is detected by its cached file in the hub's home only; a login kept elsewhere is not seen.
- A policy rule the CLI rejects is skipped with a message on stderr, not a failure; `tests/test_gemini_real.sh` is the
  guard and should run after any change to `gemini_policy_write` or a CLI upgrade.
- The reviewer still runs on Claude Code, and the verification command decides Done.
