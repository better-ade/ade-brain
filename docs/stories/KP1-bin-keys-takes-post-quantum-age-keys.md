# KP1: bin/keys takes age's post-quantum keys

Status: **Approved (2026-12-11)** by the owner ("yes approve it").

Risk: **high** (keys and secrets). Review: the build's thorough review plus one adversarial pass, on the stronger
model; at most one fix round. Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
- age 1.4.0 (2026-12-01) makes `age-keygen` write a post-quantum hybrid key (ML-KEM-768 + X25519) by default. Its
  public key is `age1pq1` followed by 1952 bech32 characters, 1959 in all. age 1.3.x makes one only with `-pq`.
- `bin/keys receive --new` runs plain `age-keygen`. With age 1.4 it prints an `age1pq1…` key.
- `bin/keys share` (bin/keys:114-118) and `to_is_me` (bin/keys:241-243) take an age key only if it matches
  `^age1[02-9ac-hj-np-z]{58}$`, the X25519 form. So `share` refuses the key `receive --new` just printed:
  "the recipient is a GitHub user name or an age1… key …; nothing sealed", exit 2.
- CI's `brew install age` now installs 1.4.0. Every macOS run fails test_keys_share.sh "share to an age1 key", and
  test_in_hub.sh fails with it: main 0bb7095, and every open hub PR. The release workflow runs on macos-latest and
  would fail the same way.

## The change (bin/keys)
- A helper `age_key_ok <s>` takes:
  - an X25519 key: `age1` and exactly 58 lowercase bech32 characters;
  - a post-quantum key: `age1pq1` and lowercase bech32 characters, exactly 1959 characters in all. The length is
    checked separately, because a bash regex count is capped at 255 (RE_DUP_MAX).
- `share` and `to_is_me` use it in place of the X25519-only regex.
- Every other plugin recipient (`age1<name>1…`) is still refused. With such a recipient, age would run an
  `age-plugin-<name>` program from PATH.
- Anywhere the key is shown in full, use `shown` or say "the age key" (the post-quantum key is 1959 characters).
- Check that a block sealed to a post-quantum key carries the full key in its `to:` line, and that `receive` reads
  it back whole (no length cap cuts it). Fix it if not.

## Acceptance criteria (tests/test_keys_share.sh)
Each runs where `age-keygen -pq` works (age 1.3 and later). Elsewhere it prints one skip line and passes.
1. **kp1_pq_key_taken:** `bin/keys share <age1pq1… key> deepseek` exits 0. The receiver, holding that post-quantum
   identity, runs `bin/keys receive <block>`: it is not refused as "not you", and the value arrives.
2. **kp1_malformed_refused:** exit 2, nothing sealed and age never run, for each of:
   - the post-quantum key one character short, and one character long;
   - the key in upper case;
   - `age1pq1` followed by a non-bech32 character (`b`, `i`, `o` or `1`);
   - a plugin form `age1foo1…`.
3. **kp1_x25519_unchanged:** the X25519 path still works: the `ac3_receive_new` tests pass with an X25519 identity
   (`age-keygen` without `-pq` on 1.3, or `receive --new` where it makes one).
4. **kp1_receive_new_any_age:** `receive --new`, then `share` to the key it printed, then `receive`, works whichever
   kind of key `age-keygen` makes (the existing ac3 flow). On CI macOS (age 1.4) this is the post-quantum path.
5. **kp1_old_age_refused** (added in the build, 2026-12-11): with an age older than 1.3, `share` to an `age1pq1…` key
   exits 1, nothing sealed, and age is never asked to seal. An older age reads `age1pq1…` as a plugin recipient named
   `pq` and would run `age-plugin-pq` from PATH, so bin/keys refuses first.

## Not in this story
- Pinning age to a version, or forcing `receive --new` to make an X25519 key.
- age 1.4's warning on SSH (non post-quantum) recipients. Sharing to a GitHub user's SSH keys stays as it is; moving
  off it is a later question for the owner.
- Sealing to an `age1pq1…` key with an age older than 1.3 (Ubuntu's apt age is 1.1): bin/keys refuses it (AC5); it does
  not install or upgrade age.
- The size of a `--link` secret: a block sealed to a post-quantum key is about 5 KB, not 0.5 KB. Whether the one-time
  service takes that for an anonymous secret is not tested here (no real call).

## KP1 verification (reviewer, 2026-12-11)
- First gate on 8099229: `bash tests/run.sh` exited 0, 67 ok, 0 FAIL, 2817 s. The thorough review and the adversarial
  pass then found one material flaw, so it was not Done:
  - F1 (material): no test covered a plugin recipient with an X25519 key's length (58 characters after `age1`). If the
    X25519 regex in bin/keys:63 were loosened, age would run `age-plugin-foo` from PATH and every test would still pass.
  - F2 (low): the KP1 skip passed on an age of 1.3 or later whose `age-keygen` made no post-quantum key.
  - F4 (low): the contract did not list `kp1_*` or name `age_key_ok` on the receiver line.
  - F3 (owner's call, not this story): share shows only the first 80 characters of a post-quantum key. That is the
    ML-KEM part; the X25519 part and the checksum are at the end.
- One fix round, 567ff42 (tests and contract only; bin/keys unchanged):
  - F1: `ac3_receive_new` shares to `age1foo1qqqsyqcyq5rqwzqfpg9scrgwpugpzysnzs23v9ccrydpk8qahraas9`. It expects exit 2
    and age never run. It sits in ac3, so it runs on Linux too.
  - F2: `kp1()` fails when `age --version` is 1.3 or later, and skips otherwise.
  - F4: the contract's Tests and Receiver lines.
- Re-gate: `bash tests/run.sh` on c552c46 (567ff42 merged with T2 d266bdf), run by the reviewer in a clean detached
  worktree on macOS (`/bin/bash` 3.2, age 1.3.2). It ended exit 0 after 2672 s, with 67 ok and 0 FAIL. The last lines:
  ```
  ok    test_work.sh
  ok    e2e_adopt.sh
  ok    e2e_keys_link.sh
  ok    e2e_keys.sh
  ok    e2e_share.sh
  ```
  The gate ran with T2 (tests ignore live sessions, PR not yet merged): on this machine the owner's live
  `claude --remote-control demo` session fails 4 suites on any branch based on main. T2 changes no KP1 file.
- CI on 567ff42 (PR #147): `ci / verify pass 38m22s` and `ci-linux / verify pass 29m16s`. The macOS runner image
  (20261130) poured age 1.3.2 and Linux has apt age 1.2.1, so no run used a real age 1.4.0. The 1.4 default key is
  covered only through `kp1_receive_new_any_age` with `-pq`. Check main's first macOS run after the merge for
  `Bottle age (1.4.0)`.
- Mutations, each a scratch copy of 567ff42 running the whole tests/test_keys_share.sh:

  | Mutation of bin/keys | Result |
  |---|---|
  | none | ok, no skip |
  | F1: `x="^age1${b}{58}\$"` to `[a-z0-9]{58}` (on 8099229: ok, the gap) | FAIL "a plugin recipient of an X25519 key's length is refused: got [1] want [2]" (bash 5 and 3.2) |
  | no 1959 length check | FAIL `kp1_malformed_refused` |
  | X25519 only | FAIL `kp1_pq_key_taken` |
  | `to_is_me` with the old regex | FAIL "the post-quantum identity opens it" |
  | no age version check; threshold 1.1 | FAIL `kp1_old_age_refused` |
  | the whole key shown | FAIL "share showed the whole 1959-character key" |
  | any alphanumeric; upper case allowed in the post-quantum class | FAIL (ac3 F1 test; `kp1_malformed_refused`) |

- F2, with an `age-keygen` that refuses `-pq` and a stated `age --version`:
  - v1.3.2 and v1.4.0: FAIL "age … is 1.3 or later, yet age-keygen made no post-quantum key".
  - v1.2.0, 1.1.1 and `(devel)`: one skip line naming the version, then ok.
- Adversarial pass on 8099229, using a scratch hub, real age 1.3.2 and plugin shims on PATH. No plugin ran, and these
  were refused with exit 2 before age ran:
  - a key one character short or one long;
  - upper or mixed case;
  - leading or trailing whitespace, or a newline inside the key;
  - Cyrillic, full-width and zero-width look-alikes, and high bytes, under every locale and both bashes;
  - `age1foo1…` at 62 and at 1959 characters, `age1pq11…` and `age1tagpq1…`.

  Other cases:
  - A bad checksum exited 1 when age refused it.
  - An old-age shim (v1.1.1 or `(devel)`) exited 1 after only `--version`.
  - A crafted `to:` line in a block signed by the attacker was refused as "not you", unless it was the receiver's own
    key.
  - 30 crafted `--version` strings parsed the same on bash 3.2 and 5.
- Tests per AC:
  - AC1: `kp1_pq_key_taken`.
  - AC2: `kp1_malformed_refused`, plus the ac3 F1 test.
  - AC3: `kp1_x25519_unchanged`.
  - AC4: `kp1_receive_new_any_age`.
  - AC5: `kp1_old_age_refused`.

  Each fails under its mutation above. The diff touches bin/keys, tests/test_keys_share.sh,
  .ade/context/keys-share.md and this story only, so it stays within the story.
- Left to the owner, none material:
  - F3, the 80-character cut.
  - On a bad checksum, age's own error prints the whole key.
  - `(devel)` builds of age, and Linux senders on apt age 1.1 or 1.2, cannot seal to a post-quantum key. They get exit 1
    and a message that needs age 1.3.
