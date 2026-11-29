# SP2: Kimi and Qwen as providers behind Claude Code; GLM and Muse dropped

Status: **Approved (2026-11-29)** by the owner ("Both, SP2 first"; GLM and Muse dropped, Gemini kept). Risk: high (two new vendors receive the client's code and
the hub's notes; new keys).
Owner's words (2026-11-29): "I'm thinking if we should consider deepseek and kimi3 as orchestrator too", then "let's
also add Qwen", then "Anthropic, DeepSeek, Kimi and Qwen" ... "let's plan around these". This story covers the provider rows; the orchestrator is story SP3.
Earlier record: story SP (providers), ADR 0002, `.ade/context/providers.md`, `.ade/context/engines.md`.
Verification command: `bash tests/run.sh`.

## Goal
Two more rows in the provider table, used exactly like `deepseek`: `kimi` (Moonshot AI) and `qwen` (Alibaba Cloud
Model Studio), each through its vendor's documented Anthropic-compatible endpoint for Claude Code, if one exists at
build time. A role, `bin/work --provider` and `bin/agent` can then name them for focus agents and delegation.

## Spike first (S0 item 21 method)
- The builder reads each vendor's current Claude Code guide and records the base URL, the key header, the model ids
  (which Kimi and Qwen models exist now: the owner said "kimi3"; confirm the real name) and the data terms, with links,
  in `.ade/context/engines.md`.
- With the owner's keys (set by the owner: `bin/keys set kimi`, `bin/keys set qwen`; never in chat, argv or a file),
  run the same checks DeepSeek passed: focus, agents, delegation, effort, remote. One go or no-go per feature, with the
  run's evidence. No key, no live run: the row lands disabled with models `unconfirmed`, like `glm`.

## Acceptance criteria
1. `kimi_qwen_rows` (tests/test_providers.sh): `providers` lists `kimi` and `qwen`; each row has base_url, secret, label,
   model slots and `owner_only` 1; base URLs live only in `bin/lib.sh`.
2. `kimi_qwen_dry_run` (tests/test_providers.sh): `bin/work --provider kimi|qwen --dry-run` sets exactly the provider's
   variables and the key comes only through `apiKeyHelper`.
3. `kimi_qwen_feature_go` (tests/test_providers.sh): `provider_feature_go` answers per the spike's verdicts; a no-go
   feature exits 2 with `provider_no_go_reason`.
4. `kimi_qwen_keys` (tests/test_keys.sh): `bin/keys` lists both, stored or missing, never a value.
5. `kimi_qwen_redaction` (tests/test_agent.sh): their key shapes are masked in delegated output.
6. `glm_muse_gone` (tests/test_providers.sh, tests/test_keys.sh): no `glm` row, no `muse` key tool, and `bin/work --provider glm`
   exits 2 as an unknown provider; docs, README and the contract name the providers as anthropic, deepseek, kimi, qwen
   (Gemini stays as an engine, story E1). Existing GLM tests move to Kimi or Qwen where they test the mechanism.
7. engines.md records each spike run and verdict; providers.md lists the rows.

## Out of scope
The orchestrator on a provider (SP3). Gemini (stays, story E1).
