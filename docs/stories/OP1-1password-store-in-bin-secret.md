# OP1: a 1Password store in bin/secret

Status: **Approved by the owner, 2026-12-10** (picker: A, as written, with every default). Asked for on 2026-12-10: "please add 1pass"; the owner picked
"1Password as a store" (not hub-only, a one-time import, or the `op` CLI on the ADE Computer).
Risk: **high** (secrets). Review: the build's thorough review plus one adversarial pass, on the stronger model; at most
one fix round. Verification: `bash tests/run.sh`, run by the reviewer. Companion: ade-secrets story S10.

## Why
A person who keeps keys in 1Password should not copy them into the Keychain, `pass` or the file store. The hub reads them
from the vault with `op read` when a key is needed and keeps no copy.

## The change
`HUB_SECRET_STORE=1password` in `hub.conf` (`secret_store`, `bin/lib.sh:749-751`), next to keychain, pass and file. The hub
has its own small `op` store; it does not delegate to ade-secrets (open question 1). It never switches by itself.

- **Where items live.** `HUB_OP_VAULT` in `hub.conf` names the vault (a name, never a secret; also a hub policy variable,
  read from `hub.conf` only, like `HUB_SECRET_STORE`). Item title `ade.<service>.<name>` (`keychain_service` as in pass),
  Password category, field `password`. `secret_get` runs `op read "op://<vault>/<title>/password"`.
- **has and list** use `op item list --vault <vault> --format json` (titles only, no values). `--list` strips the
  `ade.<service>.` prefix.
- **`--set` refuses** on this store: exit 3, "add the item ade.<service>.<name> in the 1Password app (field password);
  bin/secret never passes a value to op". Why: the one way to create an item without a value in argv is a JSON template on
  stdin, which in bash means building JSON around a value (open question 2). So `bin/keys set` on this store prints the same
  line and stores nothing.
- **`--forget` refuses** (exit 3): "delete the item in 1Password; bin/secret never deletes there".
- **Agent sessions.** As today, `bin/secret <name>` works in an agent session (only `ssh.*` is refused,
  `bin/secret:24`); the 1Password approval prompt, on the person's screen, is the check (open question 3). Every `op` call
  runs under `timeout` (`bin/lib.sh:105-117`), `HUB_OP_TIMEOUT` seconds (default 30), so nothing hangs on an unanswered
  prompt.
- **Failures** (exit, then message; never a value, `op`'s stderr is dropped). The check is `op vault list`, never
  `op whoami` (it says "not signed in" even when it works); the desktop app asks once per shell, so each `bin/secret` call
  is one shell's one prompt:

| Case | Exit | Message |
|---|---|---|
| `op` missing | 1 | HUB_SECRET_STORE=1password, but the op command is not installed |
| `HUB_OP_VAULT` unset or not a plain name | 1 | HUB_SECRET_STORE=1password needs HUB_OP_VAULT in hub.conf |
| locked or not signed in | 5 | 1Password is locked or not signed in: unlock the app, approve the prompt, run again |
| deadline passed | 5 | 1Password did not answer in N s |
| vault not in `op vault list` | 1 | no vault named V |
| item not found | 1 | <name> not stored (add ade.<service>.<name> in 1Password) |

- **Linux and headless.** `OP_SERVICE_ACCOUNT_TOKEN` is a secret; the hub neither reads nor stores it. On a server the
  file store or `pass` stays the way (open question 4). `secret_store_refusal` adds no platform check: `op` is on both.
- **Switching** is by `HUB_SECRET_STORE` in `hub.conf` only (never the environment, `checkout_gate_vars` and
  `hub_policy_vars` list it). No value moves; `bin/doctor` names the entries left in the old store; `bin/doctor` checks the
  1password store with `op vault list` under the deadline (a WARN when locked, never a value).
- `templates/hub/ACCESS.md:25-27` keeps its `op` note and says `HUB_SECRET_STORE=1password` is the hub's own way.
- **Fix round (review M1, M2):** `bin/ssh-guard` and `.ade/context/access.md` join the change, because OP1's item title
  `ade.<service>.ssh.<name>` opened the gap: the guard skipped `ssh.` after a `.` and let `op://` reads pass, and
  `bin/secret` read such an item in an agent session through a service ending in `.ssh` or a name in another case.

## Acceptance criteria (each named by its test, in `tests/test_secret_op.sh`; a stand-in `op` on PATH, never the real one)
1. **store_accepted**: `1password` is a valid `HUB_SECRET_STORE`; the invalid-store message lists it; keychain, pass and
   file tests pass unchanged; the environment cannot choose it.
2. **get_by_reference**: `bin/secret <name>` runs `op read op://V/ade.<service>.<name>/password`; the stand-in's log shows
   the reference in argv and the value only on stdout of `bin/secret`.
3. **has_list_names_only**: `--has` and `--list` call `op item list` only; the stand-in puts a sentinel in stderr and other
   fields, and no output holds it; `--list` prints bare names.
4. **set_and_forget_refuse**: `--set` and `--forget` exit 3 with the messages above, call no `op`, and read no value.
5. **no_value_anywhere**: with a sentinel value, it is in no `op` argv, no environment passed to `op`, no file, no log.
6. **failures**: each table row gives its exit and message; the sentinel is in none.
7. **deadline**: a stand-in `op` that sleeps is stopped at `HUB_OP_TIMEOUT`; exit 5; a bad value exits 2.
8. **agent_session**: with a session variable set, `bin/secret <name>` works, `ssh.*` is still refused, and the deadline holds.
9. **keys_set_line**: `bin/keys set <tool>` on this store prints the 1Password line and stores nothing.
10. **doctor_op**: `bin/doctor` reports `op vault list` ok, locked (WARN) and missing `op` (WARN) with the stand-in.

## Contract
`.ade/context/platform.md` "Secrets" gains the store: `HUB_SECRET_STORE=1password`, `HUB_OP_VAULT`, `HUB_OP_TIMEOUT`, the
item title and field, exit 5 for locked or timed out. **The builder confirms against the real `op` first** (version and
date in that file): `op read` exit codes for missing item vs locked app; `op item list --format json` holds titles and no
values; `op vault list` is the signed-in check with the desktop app.

## Manual check for the owner (real `op`, a test vault, your own terminal)
1. In 1Password make a Password item `ade.<hub>.owner-check` (field password `throwaway-1`) in a test vault.
2. `HUB_SECRET_STORE=1password` and `HUB_OP_VAULT=<test vault>` in `hub.conf`; `bin/secret --has owner-check` exits 0.
3. `v=$(bin/secret owner-check); [ "$v" = throwaway-1 ] && echo ok`: the app asks once.
4. Lock 1Password: `bin/secret owner-check` exits 5 within 30 s. `bin/secret --set owner-check` refuses.
5. Delete the item; switch the store back.

## Out of scope
Setting or deleting in 1Password, importing items, `op run`, service-account tokens, the ade-secrets store (S10), ade-cli
changes (`ade setup` offering this store).

## Open questions (the owner approved every default on 2026-12-10)
1. **Own store or delegate**: the hub's own `op` store (default; works with no ade-secrets, no scope, no record file) or
   delegate to ade-secrets (S10) through the v2 block, which brings the guard, `run` and one store for every tool but needs
   ade-secrets 0.4.0 and the v2 opt-in.
2. **Hub `--set`**: refuse, set in the app (default) or send a JSON template on stdin (needs `python3` or `jq`).
3. **Agent sessions**: allowed as today, the app's prompt is the check (default) or refused for this store, like `ssh.*`.
4. **Headless Linux**: out (default) or in, with the service-account token in a 0600 file and `op` run with it.

## Verification
Run by the reviewer (ade-reviewer subagent; the build was a subagent's), 2026-12-11, in the op1 worktree on a clean
tree. Command: `bash tests/run.sh`. High risk: thorough review plus one adversarial pass, one fix round.
- **Gate 1, on 97db093**: real tail `ok e2e_keys_link.sh`, `ok e2e_keys.sh`, `ok e2e_share.sh`, then `exit 0`; 68 ok,
  0 FAIL.
- **Tests**: ACs 1 to 10 are each a named check in `tests/test_secret_op.sh` that asserts the criterion; 17 code
  mutations (reference, sentinel paths, raw list, exits, deadline, refusals, agent session, keys, doctor) were each caught.
- **Adversarial pass** (a stand-in `op` only; the real `op` ran `--version` and `--help` only): no value in argv,
  environment, files, logs or messages; names and services with injection characters refused; two material flaws:
  - **M1** (closed in 79e1dc8): in an agent session, a dotted service (`AGENT_KEYCHAIN_SERVICE=hub.ssh`), a `HUB=`
    redirect, or a case variant (`Ssh.prod`) read an `ade.<svc>.ssh.<name>` item. Now each exits 1 "is a server
    password", with no `op` call.
  - **M2** (closed in 79e1dc8): `bin/ssh-guard` was silent on `op read "op://..."` and on `ade.<svc>.ssh.<name>`. Now
    `op://` asks ("a 1Password read outside bin/secret's rules"), and `.ssh.<name>` asks as a server-password read.
  - The new tests (`agent_session`'s `sshref` cases, `ssh_asks_op` in `tests/test_ssh.sh`) fail on 97db093's code and
    pass on 79e1dc8.
- **False-prompt pass on the wider guard**: it now also asks on `compose.ssh.yml`, `docs/deploy.ssh.md`,
  `build.ssh.example.com`, `module.ssh.public_ip`, `org.eclipse.jgit.transport.ssh.jsch`; asks, not refusals; not material.
- **Gate 2, on 79e1dc8**: real tail `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`,
  `ok e2e_share.sh`, then `exit 0`; 68 ok, 0 FAIL (`test_secret_op.sh` and `test_ssh.sh` ok).
- **Scope**: within the story and its fix round; the contract is in `.ade/context/platform.md` and `access.md`.
- **Not material, for the owner** (open after the one fix round):
  - `bin/doctor` makes one `op` check plus one per provider key, each up to the deadline (about 90 s at 30 s when
    locked), and still says "MISSING ... bin/secret --set" and "in the Keychain" on this store.
  - `bin/keys receive` refuses late ("could not store") after the one-time link is used.
  - `bin/chat` at login needs an approval at the Mac.
  - On macOS with no GNU `timeout`, the fallback kills `op` and its direct children only: a grandchild that holds
    stdout made a 1 s deadline take 25 s (still exit 5).
  - The real `op` behaviour (exit codes when locked or missing, no values in `op item list`) is unconfirmed: the
    owner's manual check above.

Findings: none blocking. Done.
