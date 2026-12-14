# 0002: Other providers and engines

- Status: Proposed (provider section written by story SP, 2026-11-09; the owner's data-sharing rule below is the owner's
  decision of 2026-11-09). The engines section is S2a's to append; S2a does not create a second 0002.
- Context: the plan `docs/plans/2026-11-09-other-ai-cli-agents.md` runs hub sessions on other providers (SP) and other
  CLIs (S2a onward). Both send client code and hub notes to vendors other than Anthropic.
- Decision: see the sections below.
- Consequences: see each section.

## Providers (story SP)

Claude Code stays the CLI; only the endpoint changes (`ANTHROPIC_BASE_URL` from the `bin/lib.sh` table). DeepSeek ships;
Kimi, Qwen, GLM, MiniMax, OpenRouter and Ollama ship disabled (no go line until a live run); Meta is not offered. Findings:
`.ade/context/engines.md`. Contract: `.ade/context/providers.md`.

### Credential option

Credential option 1, `apiKeyHelper`, chosen on S0 item 21's evidence (runs d1, t3, t8):

- The provider layer of the merged `--settings` file sets `apiKeyHelper` to `'<hub>/bin/secret' <secret-name>`. Only
  Claude Code runs it, so no hook, Bash tool command or MCP server inherits the key. The key is never in the
  environment, argv, the launcher file or the settings file.
- `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1` is set too, as defence in depth (option 2), not as the mechanism.
- `bin/work` runs `bin/secret` once before launch and refuses (exit 1) on failure or empty output, because Claude Code
  does not fail closed when the helper fails at startup, and with no key it sends the Anthropic login to the third
  party (engines.md, "apiKeyHelper failure", "No Anthropic credential sent").
- Consequence: a cached key keeps working after a later helper failure until a 401. The Keychain-stored Anthropic
  login was not tested (OPEN: live check on the owner's Mac before the first real session).

### Data sharing per hub

Owner rule, 2026-11-09: **DeepSeek may be enabled only in the owner's own, non-client hubs.**

- Mechanism: `HUB_OWNED_BY_OWNER=1` in `hub.conf` (absent = a client hub). It is read only from `hub.conf`; `bin/lib.sh`
  unsets it before sourcing, like `HUB_PROVIDER` and `HUB_PROVIDERS_ALLOWED`.
- In a client hub, `bin/work --provider deepseek` (or `HUB_PROVIDER=deepseek`) exits 2 naming this ADR, even when
  `HUB_PROVIDERS_ALLOWED` lists deepseek, and `bin/doctor` flags such an allowlist. Anthropic sessions are unaffected.
- The row field `owner_only` in `bin/lib.sh` carries the rule, so S3a's `bin/agent` applies the same check.
- **GLM and MiniMax added, owner-only, off until tested (owner, 2026-12-08); GLM's 2026-11-29 drop reversed** (story
  SP4). Muse stays dropped. Neither row has a go line until a live run with the owner's key.
- **OpenRouter and Ollama added, owner-only, off until tested (owner, 2026-12-09, "provider agnostic but primarily
  claude", pick A)** (story SP5). The orchestrator stays on Anthropic. Neither row has a go line until a live run. Whether a
  client hub may use Ollama is open.
- A future provider gets its own owner decision before it ships.

### Vendor API terms

DeepSeek: reviewed 2026-11-09 from DeepSeek's own documents (a reading, not legal advice):

- Training: allowed. Terms of Use §4.3 (last update 2026-03-27,
  https://cdn.deepseek.com/policies/en-US/deepseek-terms-of-use.html): DeepSeek "may, to a minimal extent, use Inputs
  and Outputs to provide, maintain, operate, develop or improve the Services". ToU §1.1 covers APIs, and the Open
  Platform Terms of Service (effective 2026-04-29,
  https://cdn.deepseek.com/policies/en-US/deepseek-open-platform-terms-of-service.html) have no carve-out. The only
  documented opt-out is a chat-app toggle; no API opt-out is documented.
- Storage and law: the Privacy Policy (last update 2026-02-10,
  https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html) says data is collected, processed and stored
  "in People's Republic of China"; PRC mainland law governs (Platform ToS §10.1), with disputes in Hangzhou (§10.2).
- Retention: no fixed period ("for as long as necessary", inputs "for as long as you have an account"); no zero-retention
  option.
- Terms are not negotiable: the API is "self-service and standardized", and the offline framework agreement "cannot be
  modified" (help-centre FAQ, https://static.deepseek.com/faq/index.html?lang=en). No DPA is published.
- Consequence: client code and confidential notes must not go to `api.deepseek.com`; hence the owner rule above. The terms
  can change with 7 days' notice (Platform ToS §11.1); re-check before relying on this.

GLM (Z.ai): read 2026-12-14 (a reading, not legal advice): business user data is "generally processed in Singapore", kept
"only to the extent necessary to provide the API Services" (no number of days), and not used to train models "except to the
extent necessary to prevent abuse". The API Additional Terms were not read. MiniMax: its data terms could not be read on
2026-12-08 or 2026-12-14, so storage, retention and training are unknown. Links: `.ade/context/engines.md`, "GLM and
MiniMax". OpenRouter: a prompt goes to OpenRouter and then to the chosen model's vendor, under that vendor's terms; its
own terms were not read. Ollama: the session goes to the server on this machine, and an id Ollama tags as a cloud
model (`:cloud`, `...-cloud`) is refused, since it runs on Ollama's servers. The agent files of
the checkout and of the repos a session adds are checked for one too, and the request never goes through a proxy. Not seen
by the hub: `/model` typed in a session; in the checkout or an added repo, a skill's or command's model, `fallbackModel`,
`modelOverrides` and a plugin's agents; a cloud model copied to another name (`ollama cp`); and, on OpenRouter, an agent
file that names another vendor's model.
Meta: not reviewed (not offered).

### Role routing and the orchestrator

Owner-approved plan, 2026-11-18 (role-based model routing):

- **The hub-root orchestrator runs on Anthropic only.** It names a role; `bin/agent --role` runs the task on the first
  `provider:model` candidate this hub may use. `bin/doctor` and hub-root `bin/context` warn when `ANTHROPIC_BASE_URL`
  points at another host; they do not block.
- **The data-sharing rule still holds.** A candidate passes the same checks as `bin/work --provider`, so a client hub
  never sends work to DeepSeek, even when the role table or the allowlist lists it.
- **Delegated agents are read-only, and their output is data.** It can approve nothing.
- **No fallback after a run starts**, so client data never moves to a second vendor unnoticed. Skipping a candidate
  before any call is allowed.
- Consequence: a provider-backed role sends the files it reads in the checkout to that provider, so it stays limited to
  the owner's own hubs, and deny rules keep common secret files out of its tools. Contract: `.ade/context/providers.md`, "Roles".

### The Anthropic API key (story H1, 2026-11-22)

- `bin/keys set anthropic` stores an Anthropic API key (`anthropic-api-key`) for `ade setup`. It is read only through
  Claude Code's `apiKeyHelper` (`bin/secret`), never an environment variable, and read once before launch (exit 2 when
  it cannot be read or is empty).
- **A stored key never switches role runs silently.** By default only `bin/agent --live-test anthropic` uses it; role
  runs (`bin/agent --role`) use it only when `hub.conf` sets `HUB_AGENT_ANTHROPIC_KEY=1` (never the environment), and keep
  the Claude login otherwise. `bin/work`, `bin/chat start` and `ade claude` keep the Claude login.
- Consequence: an owner who signs in with a key and wants delegated runs billed to it opts in once in `hub.conf`; the
  live test can pass on the key while role runs still use the login. Contract: `.ade/context/hub-interface.md`.

## Engines (E1, 2026-11-21)

Owner's decisions, 2026-11-21: builders and focus agents may use DeepSeek, GLM and Muse through Claude Code, and
**Gemini through the Gemini CLI**; the orchestrator stays on Claude Code; GPT/Codex stays paused.

- **Decision.** An engine is the CLI a role entry runs in: `claude` (Claude Code, every provider with a base URL) or
  `gemini` (the Gemini CLI). `gemini:<model>` entries run through `bin/gemini-run`, which re-checks every gate and gives
  the CLI a hub-owned home (`GEMINI_CLI_HOME`) with the hub's user settings (yolo disabled, environment redaction on,
  project `.env` files ignored, no discovery commands, hooks or MCP servers, the rules read from
  `AGENTS.md`/`CLAUDE.md`/`GEMINI.md`) and an `--admin-policy` (secret files denied; a delegated run gets the read tools
  only). The checkout's own `.gemini/` configuration is refused. Not the system-settings slot: the CLI ignores a file
  there unless root owns it. Yolo is refused in any spelling, as `--dangerously-skip-permissions` is. Verified with the
  real CLI 0.67.0 offline (`tests/test_gemini_real.sh`).
- **Sign-in.** The CLI's own Google login, else a key stored with `bin/keys set gemini`. The CLI takes a key only from its
  environment, so the key is given to that one process (never argv or a file); its tools' children rely on the CLI's
  best-effort redaction (residual risk, `engines.md`).
- **Data sharing.** Google's unpaid API terms (and the free login's) allow using prompts to improve its products, so
  Gemini is owner-only by default, like DeepSeek; a client hub uses it only with `HUB_GEMINI_CLIENT_APPROVED=1` in
  `hub.conf`, set when that client approved it, and only when `HUB_PROVIDERS_ALLOWED` lists `gemini`.
- **Consequences.** A Gemini session has no Claude Code hooks (no C6 events), plugins, BMAD skills, `--agents`, Telegram
  channel or Remote Control. The reviewer stays on Claude Code and the verification command still decides Done. Details:
  `.ade/context/engines.md`, "Gemini CLI engine".
