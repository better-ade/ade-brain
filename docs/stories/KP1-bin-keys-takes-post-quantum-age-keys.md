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
