# KP2: share shows both ends of a long age key

Status: **Approved (2026-12-12)** by the owner. My question: "Should I make that change to `bin/keys share` as a small
follow-up story?" The owner's answer: "Yes please".

Risk: **high** (keys and secrets: this is the line the person checks before anything is sealed). Review: the build's
thorough review plus one adversarial pass, on the stronger model; at most one fix round. Verification:
`bash tests/run.sh` (docs/architecture.md).

## Today
- `bin/keys share` shows the recipient as `tos` (bin/keys:131): `shown "$to"` keeps the first 80 characters, and a
  longer key gets "…" added.
- A post-quantum age key (story KP1) is 1959 characters. Its first 80 are `age1pq1` and the start of the ML-KEM part.
  The X25519 part and the bech32 checksum are at the end, and the person never sees them.
- `tos` appears in "sealing to the age key …", in the `[y/N]` question, and in the "sealed … for …" lines.

## The change (bin/keys, one line)
```diff
-  tos="$(shown "$to")"; [ "${#to}" -le 80 ] || tos="${tos}…"
+  tos="$(shown "$to")"; [ "${#to}" -le 80 ] || tos="$(shown "${to:0:40}")…$(shown "${to: -24}")"
```
- A key of 80 characters or fewer (X25519, a GitHub user name) is shown whole, as today.
- A longer key is shown as its first 40 characters, "…", then its last 24.
- `${to: -24}` (with the space) works in macOS `/bin/bash` 3.2.

## Acceptance criteria (tests/test_keys_share.sh)
1. **kp2_pq_key_ends:** `share` to a post-quantum key shows `${PQ:0:40}…${PQ: -24}` in "sealing to the age key" and in
   the `[y/N]` question. It never shows the whole key, and age still gets the whole key. Like the other `kp1_*` tests,
   it runs where `age-keygen -pq` works (age 1.3 and later). Elsewhere it prints one skip line and passes.
2. **kp1_x25519_unchanged** keeps passing: an X25519 key (62 characters) is shown whole.

## Not in this story
- `bin/keys receive` (`to:` and the "not you" line still cut at 80 characters through `shown`).
- `receive --new`, which already prints the whole key.

## Contract
- .ade/context/keys-share.md: the Tests line adds `KP2: kp2_*`; say how share shows a key longer than 80 characters.
