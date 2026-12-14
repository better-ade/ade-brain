# Providers behind Claude Code (contract, story SP)

Claude Code stays the CLI; a provider changes only the endpoint and models. Written by SP; S3a (`bin/agent`) reads the
same table, never a copy. Findings: `engines.md`. Decision and terms: `decisions/0002-providers-and-engines.md`.

## Ids
`anthropic` (default; Claude Code's own login; no row), `deepseek`, `kimi` (disabled), `qwen` (disabled), `glm`
(disabled), `minimax` (disabled), `openrouter` (disabled), `ollama` (disabled; a model server on this machine). `meta` is absent. `glm` was dropped on 2026-11-29 (story SP2) and came back with story SP4.

## The table (`bin/lib.sh`)
- `providers` prints the row ids. `provider_field <p> <field>` prints a field; it returns 1 for an unknown pair.
- Fields: `base_url` (https, no trailing `/` or `/v1`; `ollama` is `http` on the loopback address), `secret` (Keychain name for `bin/secret`), `label` (doctor),
  `model`, `opus`, `sonnet`, `haiku`, `small` (slot values), `owner_only` (`1` = only in a hub with `HUB_OWNED_BY_OWNER=1`),
  `terms` (one clause on the vendor's data terms, which `provider_hub_refusal` quotes; story SP2).
  Story SP5 adds two: `any_model` (an extended regex: the row has no model id of its own and takes any id that matches,
  at most 100 characters, no `..`) and `key_fixed` (a word, `a-z` only, that `apiKeyHelper` echoes in place of a stored
  key; not a secret). `not_model` (a regex) and `not_model_why` are optional: ids the row refuses although they match
  `any_model`, and the reason. `provider_model_barred <p> <m>` prints that reason, never the id (1 = not refused); every path that
  takes an id uses it: `hub.conf`, `--model`, a role, a sub-agent's model, and `provider_settings_write`. A row has `secret` or a usable `key_fixed`; with neither, every path refuses it
  (`provider_fixed_key`, `provider_no_key_reason`).
- deepseek: `https://api.deepseek.com/anthropic`, `deepseek-api-key`, main/sonnet/haiku/small `deepseek-flash`, opus
  `deepseek-v4-pro`, `owner_only` 1.
- kimi: `https://api.moonshot.ai/anthropic`, `kimi-api-key`, every slot `kimi-k3`, `owner_only` 1.
- qwen: `https://dashscope-intl.aliyuncs.com/apps/anthropic`, `qwen-api-key`, main/opus/sonnet `qwen3.7-max`,
  haiku/small `qwen3.6-flash`, `owner_only` 1.
- glm (Z.ai): `https://api.z.ai/api/anthropic`, `glm-api-key`, main/opus/sonnet `glm-5.4`, haiku/small `glm-5.3-flash`,
  `owner_only` 1.
- minimax: `https://api.minimax.io/anthropic`, `minimax-api-key`, every slot `MiniMax-M4`, `owner_only` 1.
- openrouter: `https://openrouter.ai/api` (never `/api/v1`), `openrouter-api-key`, `any_model` `<vendor>/<model>[:tag]`,
  `owner_only` 1.
- ollama: `http://127.0.0.1:11434`, `key_fixed` `ollama`, `any_model` `<model>[:tag]`, `owner_only` 1. Loopback only: no
  setting moves it to another machine. `not_model` refuses an id tagged `cloud` or `...-cloud`, in any letter case: it runs on
  Ollama's servers. What the hub does not see (`/model`, `ollama cp`, an openrouter agent file that names another vendor):
  engines.md, "What the hub does not see".
- kimi, qwen, glm and minimax: values from the vendors' Claude Code guides (engines.md); no live run yet. No row carries a
  `[1m]` suffix: Claude Code drops it before it sends the id (engines.md, "The `[1m]` suffix").
- `provider_feature_go <p> <focus|agents|delegation|effort|remote>`: exit 0 = go. deepseek: focus, agents, delegation,
  effort go; remote no. kimi, qwen, glm, minimax, openrouter and ollama: all no until the live spike. One go per `case` line.
- `provider_no_go_reason <p> <feature>` names "S0 item 21, .ade/context/engines.md".
- `provider_model_ok <p> <m>`: a slot alias (`opus`, `sonnet`, `haiku`) or a row id; in an `any_model` row, an alias or an id of that form. `provider_model_id` resolves an alias.
- `provider_hub_refusal <p>`: prints the reason this hub may not use `<p>` (empty = it may). Fails closed: only
  `owner_only` `0` opens a row to client hubs; a missing value counts as owner-only. Every row today is `owner_only` 1. The reason is "`<p>` is only for the owner's
  own hubs (HUB_OWNED_BY_OWNER=1 in hub.conf): `<terms>` (ADR 0002)".
- `provider_scrub_vars`: the names that beat `apiKeyHelper` or switch Claude Code's backend (`ANTHROPIC_AUTH_TOKEN`,
  `ANTHROPIC_API_KEY`, `ANTHROPIC_CUSTOM_HEADERS`, `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX`,
  `CLAUDE_CODE_USE_FOUNDRY`, `CLAUDE_CODE_OAUTH_TOKEN`). `bin/agent` never passes them (allowlisted environment).
- No base URL override exists (`HUB_<P>_BASE_URL` is never read).

## `hub.conf` keys
- Read only from `hub.conf` (unset in `lib.sh` before sourcing): `HUB_PROVIDER` (default `anthropic`),
  `HUB_PROVIDERS_ALLOWED` (space-separated, default `anthropic`), `HUB_OWNED_BY_OWNER` (`1` = the owner's own hub).
- `HUB_<P>_MODEL`, `HUB_<P>_SMALL_MODEL` (`<P>` upper-case, `-` as `_`): main and small-fast slot overrides, checked
  like `--model`. An `any_model` row has no default: `HUB_OPENROUTER_MODEL` or `HUB_OLLAMA_MODEL` must hold a full id (not an
  alias), or the provider is refused, also with `--model`. `HUB_OPENROUTER_SMALL_MODEL` and `HUB_OLLAMA_SMALL_MODEL` are
  optional and fall back to it. These four are ignored in the environment; a refusal names the setting, never the bad id.
  `.local/hub.conf` is read after `hub.conf`, so it can set `HUB_OPENROUTER_MODEL` too (one machine's choice of vendor).
  A sub-agent in such a session may name a slot alias or an id `hub.conf` set, nothing else.
- `HUB_MODEL` and `HUB_AGENT_MODEL` are not passed to a provider session.

## Roles (`bin/roles`, `bin/agent`)
- Table in `bin/lib.sh`: `roles`, `role_candidates <role>` (exit 2: unknown role, bad entry, provider without a row, empty
  list), `candidate_refusal <p:m> [dir] [has|read]` (prints the reason, empty = usable), `role_pick <role> [dir] [has|read]`
  (sets `ROLE_PICK`, `ROLE_SKIPS`; 0 picked, 1 none usable, 2 bad table).
- Defaults: `routine` = `anthropic:sonnet deepseek:sonnet`; `triage` = `anthropic:haiku deepseek:haiku`; `reviewer` =
  `deepseek:sonnet anthropic:sonnet`; `architect`, `builder` = `anthropic:opus`. An `anthropic:` model must be `opus`,
  `sonnet`, `haiku` (optional `[1m]`) or `claude-*`. `HUB_ROLE_<ROLE>` in `hub.conf` replaces a list or adds a role (`-` as `_`); every `HUB_ROLE_*` is unset
  before `hub.conf` is sourced.
- `candidate_refusal` makes `bin/work --provider`'s checks with the `delegation` feature: allowlist, row,
  `provider_hub_refusal`, own hub, plain `claude`, go, model, `hub.conf` slot models, config dir, checkout settings, key (a
  `key_fixed` row needs none; a row with neither is refused).
  `anthropic` needs only the allowlist. `bin/roles` uses `--has`; `bin/agent` reads the key once before the run.
- `bin/work --role R <folder>` (story C2): `role_pick R` (`has`, no checkout dir) sets `--provider` and `--model`, then the
  same path and gates as `--provider` (focus go, key read, checkout settings). Excludes `--model`/`--provider` (exit 2);
  unknown role exit 2; none usable exit 1 with each skip. The pick wins over `HUB_MODEL`. Recorded as `role=` in the
  session entry; `bin/sessions` shows it in the ROLE column after STARTED (`-` when none).
- `bin/agent --role R --folder F`, task on stdin, runs in the folder's first checkout (else the hub folder). Exit 0 report;
  1 failed, timed out or killed, never retried elsewhere; 2 refused, nothing ran.
- Engine: `claude -p --output-format text --no-session-persistence --model M --tools Read,Grep,Glob --safe-mode --restricted
  --strict-mcp-config --disable-slash-commands`, plus `--settings <file>` for a provider (mode 600, removed, same layer as a
  provider session, with `disableAllHooks`, `ENABLE_TOOL_SEARCH=false` and `permissions.deny` `Read(**/<name>)` for `.env`,
  `.env.*`, `*.pem`, `*.key`, `id_rsa*`, `.ssh/**`, `.aws/**`, `.npmrc`, `.netrc`, `credentials*`, `secrets/**`). Not `--bare`:
  it never reads the Claude login and offers a provider run only `Read`.
- Environment: cleared, then only `HOME USER SHELL PATH LANG TMPDIR HTTPS_PROXY NO_PROXY SSL_CERT_FILE NODE_EXTRA_CA_CERTS`,
  `AGENT_FOLDER` and `CLAUDE_CONFIG_DIR` (provider: its own dir; Anthropic: `claude_home`, left unset when it is the default).
- Lifetime: own process group plus a watchdog in it; timeout (`AGENT_TIMEOUT`, default 540, cap 570), TERM, INT, HUP or the
  death of `bin/agent` end the group (TERM, KILL after 5 s).
- Output: `agent: role=... bytes=... truncated=... timeout=... full=<path>`, then `<<<AGENT-OUTPUT nonce=<32 hex> ...>>>`,
  at most 20 KiB, and `<<<END-AGENT-OUTPUT nonce=<same>>>` as the last line. Full text: `.local/agent-out/` (mode 600, 30
  days). Journal: `journal/delegations-YYYY-MM.md`, no task text; `bin/context` and `bin/changes` do not read it.
- `orchestrator_endpoint_warning`: `bin/doctor` (`WARN`) and hub-root `bin/context` (`WARNING:`), host only, not in a focus
  session (`AGENT_FOLDER`).

## Keys (`bin/keys`)
- `bin/keys` lists each `key_tools` entry: `anthropic` (`anthropic-api-key`, optional, story H1: a stored key is used by
  `bin/agent --live-test` through `apiKeyHelper` only, never an environment variable, and by role runs only with
  `HUB_AGENT_ANTHROPIC_KEY=1` in `hub.conf`; otherwise the Claude login; ADR 0002), `deepseek`, `kimi`,
  `qwen`, `glm`, `minimax`, `openrouter` (each its row's `secret`), `gemini` (`gemini-api-key`), `telegram` (`telegram-bot-token`, the bot for `bin/chat`, .ade/context/chat.md), with stored or missing and what the tool still needs for `bin/agent`. Never a value. `key_tools`, `key_secret` and
  `key_source` are in `bin/lib.sh`; a key tool with no provider row would show "not connected yet"; `gemini` is the Gemini CLI
  engine (story E1) and shows what it still needs (a sign-in counts as well as a key).
- `bin/keys set <tool|name>` reads the key from a hidden prompt or stdin through `bin/secret --set`; `bin/keys forget <tool|name>`
  removes it. A name that is not a tool is a key of your own only when it passes the name rule (story K4,
  .ade/context/hub-interface.md); any other name or an extra argument exits 2 and is never repeated, so a key-shaped
  argument is refused. Storing a key enables nothing. `ollama` is no key tool: `bin/keys set ollama` exits 2 and stores nothing.
  `set` execs `bin/secret --set <name> --note <line>`: bin/secret prints the line (where the key went, `secret_store_label`,
  and how to share it sealed; story K1) on stderr only after the key is stored and read back; a failed, refused or
  cancelled store exits non-zero with no such line.
- `bin/secret --set` passes the value to `security -i` on stdin, never as an argument, and reads it back to confirm; a failed store exits 1.

## A provider session (`bin/work --provider <p>`)
- Refused (exit 2): not allowed; no row; owner-only in a client hub; a command other than plain `claude`; a feature
  without a go; `--resume`, `--continue`, `-r`, `-c`; a model not allowed; `HUB` (environment) naming another hub
  than the script's own; `<hub>/.local`, the config dir or its `projects/` resolving outside `<hub>/.local`; the
  checkout's `.claude/settings.json` or `settings.local.json` setting a `provider_scrub_vars` name in `env`. For an `any_model` row also `CLAUDE_CODE_SUBAGENT_MODEL` there; for a row with
  `not_model` (ollama) also an agent file that names a refused id, or that cannot be read. `provider_checkout_refusal <p> <dir>
  [added dir ...]` looks in every folder Claude Code reads: the repository root, a worktree's main checkout, and for agents the
  `--add-dir` repos (engines.md, "What a checkout loads"). A role in `bin/agent` gets the same checks; it adds no folders. Missing or empty key: exit 1 with the
  `bin/secret --set <secret>` hint, before Claude Code starts. Dry runs never read the key.
- Command: `cd '<dir>' && env -u <each provider_scrub_vars name, and CLAUDE_CODE_SUBAGENT_MODEL for an any_model row> AGENT_FOLDER='<F>'
  CLAUDE_CONFIG_DIR='<hub>/.local/providers/<p>' claude --settings '<merged>'`, no `--remote-control`. A dry run
  (`WORK_DRY=1`) prints the command, then the merged settings JSON, and keeps no file.
- Merged settings (mktemp, mode 600, removed by the launcher's trap, or by `bin/work`'s own trap on any exit before
  the hand-off; nothing is written, exit 2, when a model id is empty or has other than `A-Z a-z 0-9 . _ : / - [ ]`): the folder's settings minus any `provider_scrub_vars` name in `env`, plus `apiKeyHelper`
  (`HUB='<hub>' AGENT_KEYCHAIN_SERVICE='<svc>' '<hub>/bin/secret' <secret>`, the hub and Keychain service the key
  pre-check used; `echo <word>` for a `key_fixed` row), `skipWebFetchPreflight: true`, and an `env` block (provider keys win) with
  `ANTHROPIC_BASE_URL`, `ANTHROPIC_MODEL`, `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL`, `ANTHROPIC_DEFAULT_FABLE_MODEL`
  (the row's `opus` value, so `/model fable` or an agent's `model: fable` never sends an Anthropic id to a vendor; story
  SP2), `ANTHROPIC_SMALL_FAST_MODEL`,
  `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1`. Never `CLAUDE_CODE_SUBAGENT_MODEL`,
  never a key. For ollama also `NO_PROXY` and `no_proxy`: what the folder's settings and the environment hold, plus
  `127.0.0.1` and `localhost` (or `*` alone), so a proxy from either, or from the checkout, never gets the prompt.
- Config dir `<hub>/.local/providers/<p>` holds memory links like `bin/setup`'s:
  `projects/<encode_path hub>/memory -> <hub>/memory`, `projects/<encode_path dir>/memory -> <hub>/<F>/memory`.
- Agents: front matter `provider:` absent or equal stays in `--agents`; another provider is left out, with
  `work: delegatable (not in --agents): <name> (provider <p>)` on stderr.

## The Gemini CLI engine (story E1)
- Engine table in `bin/lib.sh`: `engines` (`claude gemini`), `engine_of <provider>` (`gemini` for `gemini`, else
  `claude`), `gemini_cmd`, `gemini_model_ok` (`gemini-*`), `gemini_home <google|key>` (`<hub>/.local/engines/gemini-<auth>`,
  the CLI's `GEMINI_CLI_HOME`), `gemini_scrub_vars` (set empty), `gemini_unset_vars`, `gemini_yolo_refusal <args>`,
  `gemini_checkout_refusal <dir>`, `gemini_admin_policy_dir`, `gemini_system_refusal`, `gemini_auth [has|read]` (`google` |
  `key`, exit 1 none), `gemini_auth_hint`, `gemini_settings_write <home> <auth>`, `gemini_policy_write <file> <focus|agent>`.
- `provider_field gemini`: `secret` `gemini-api-key`, `label`, `owner_only` 1 (no `base_url`: not behind Claude Code).
  `provider_feature_go gemini`: `focus` and `delegation` go; `agents`, `effort`, `remote` no.
- `hub.conf`: `HUB_GEMINI_CLIENT_APPROVED=1` opens gemini to a client hub (unset before `hub.conf` is sourced, so never
  from the environment). `HUB_PROVIDERS_ALLOWED` must list `gemini`.
- Role entries `gemini:<model>`; `candidate_refusal` checks allowlist, `provider_hub_refusal`, own hub, the go, the model,
  the CLI installed, `gemini_system_refusal`, the checkout's `.gemini/` (with a dir), then a sign-in (`gemini_auth`).
  `bin/roles` appends `  (engine gemini)`. `bin/work --role` prints each skipped candidate as `work: skipped <c>: <why>`.
- `bin/gemini-run --auth google|key --mode focus|agent [gemini args]` (run in the checkout): re-checks the allowlist,
  client approval, own hub, yolo, the checkout and the machine's admin policies (exit 2); writes the user layer and
  `<home>/hub-policy-<mode>.toml`; sets `gemini_scrub_vars` empty, unsets `gemini_unset_vars`, pins `GEMINI_CLI_HOME`; runs
  `gemini --admin-policy <policy> [--skip-trust (agent)] <args>`, with `key` reading `gemini-api-key` once into
  `GEMINI_API_KEY` (exit 1 when missing or empty; the google login missing in its home: exit 1).
- Focus command: `cd '<dir>' && AGENT_FOLDER='<F>' '<hub>/bin/gemini-run' --auth <a> --mode focus -m <model>
  --approval-mode <default|auto_edit|plan> [-i <prompt>]`. Session entry `engine=gemini`; `bin/sessions` prints ENGINE
  as the last column, after LAST (`claude` for older entries).
- `bin/agent`: `bin/gemini-run --auth <a> --mode agent -p "<instruction>" -m <model> -o text -e none
  --allowed-mcp-server-names none --approval-mode default`.
