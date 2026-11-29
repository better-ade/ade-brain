# SP3: the orchestrator on a provider, opt-in per hub

Status: **Approved (2026-11-29)** by the owner ("Both, SP2 first"), after SP2; it replaces the 2026-11-21 decision. Risk: high (the orchestrator sees the whole hub, handles
Telegram and the owner's approvals; it changes an owner decision of 2026-11-21: "the orchestrator stays on Claude
Code", recorded in story E1).
Owner's words (2026-11-29): "I'm thinking if we should consider deepseek and kimi3 as orchestrator too", then "let's
also add Qwen", then "Anthropic, DeepSeek, Kimi and Qwen" ... "let's plan around these".
Verification command: `bash tests/run.sh`.

## Goal
A hub can run its orchestrator (the hub-root session) on `deepseek`, `kimi` or `qwen`, behind Claude Code as today,
only when the owner opts in for that hub. Anthropic stays the default.

## Design
- `hub.conf`: `HUB_ROOT_PROVIDER` (default empty = Anthropic). Set only by `bin/models root --provider <p>`, which shows
  what leaves the machine (the whole hub's context, client notes, memory, Telegram messages) and needs a typed yes.
- A provider may be chosen only when its row has `provider_feature_go <p> orchestrator`, which only an orchestrator
  spike grants: with the owner's key, scripted runs check that the model keeps the hub's rules (hooks fire, the guard
  blocks, it never reports Done without the verification command's output, it never defaults an owner approval, no
  secret is echoed). The evidence goes in `.ade/context/engines.md`.
- `bin/doctor` and hub-root `bin/context` keep `orchestrator_endpoint_warning`, now naming the provider and the opt-in.

## Acceptance criteria
1. `root_provider_default_anthropic` (tests/test_providers.sh): no `HUB_ROOT_PROVIDER` means Claude Code's own login.
2. `root_provider_needs_go` (tests/test_providers.sh): a provider without the `orchestrator` go is refused, exit 2.
3. `root_provider_needs_yes` (tests/test_models.sh): `bin/models root --provider` without a typed yes changes nothing.
4. `root_provider_dry_run` (tests/test_providers.sh): the hub-root launch sets exactly that provider's variables.
5. `root_provider_warning` (tests/test_doctor.sh): doctor and context name the provider.
6. The spike's runs and verdicts per provider are in engines.md.

## Out of scope
Any engine other than Claude Code at the root (Gemini stays off the root).
