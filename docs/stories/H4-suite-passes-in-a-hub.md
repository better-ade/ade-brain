# H4: the test suite passes inside a hub

Status: **Approved** (owner's standing direction, 2026-11-28: "keep hacking and making these as stable as possible").
Risk: **low** (tests only; no product change). Verification: `bash tests/run.sh`.

## Today
A hub made by `bin/init --persona tech-lead --client "Acme Corp" --owner "Sam Lee" --dest <dir>` fails six test files
when `bash tests/run.sh` runs inside it, because they check things only the template has. In a hub `README.md` is
rendered from `templates/hub/README.md` and `.claude/settings.json` names the hub's root model (`HUB_ROOT_MODEL` in
`hub.conf`):
- `tests/test_ade_open.sh` readme_documents_the_ade_path: "README has no 'Deep work inside ADE' section"
- `tests/test_chat_send.sh`: "[bin/chat send] not in README.md"
- `tests/test_keys_share.sh`: "[bin/keys share] not in README.md"
- `tests/test_keys.sh`: "[bin/keys set] not in README.md"
- `tests/test_limits.sh`: "the template itself names no model: got [sonnet] want [<none>]"
- `tests/test_providers.sh`: "README has no provider section"

Story U1's `bin/update` runs the suite inside real hubs as its gate, so these must pass there.

## The rule
An initialized hub is one with `hub.conf` at its root (`$REPO/hub.conf`; `make_hub` never copies it), as U1 did in
`tests/test_root.sh`. There a template-only README assertion is skipped (`templates/hub/README.md` documents none of
these features), and the model assertion checks the hub's own equivalent: the root settings name `HUB_ROOT_MODEL`. In
the template every assertion is unchanged.

## Acceptance criteria (each named by its test)
1. **six_files_pass_in_a_hub** (tests/test_in_hub.sh): in a hub made by `bin/init`, each of the six files (the
   README and model checks, and the whole of the three files that cannot run one check) exits 0 with `ok` last.
2. **template_assertions_still_bite** (tests/test_in_hub.sh): in a template copy (no `hub.conf`) with the documented
   text removed from `README.md` and a model put in `.claude/settings.json`, the same checks fail with their template
   messages.

## Out of scope
`tests/test_root.sh` (fixed by U1); the other test files; `bin/update`.
