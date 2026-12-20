# BX5a: reads hold against a hostile page

Status: **Approved** as fix forward (owner 2026-12-20: "just continue working on it until end, let's just fix it
forward"). From the BX5 review's minor findings 1, 3, 4, 6 and 7 (findings 2 and 5 went into BX6).
Risk: **high** (what a page in the person's signed-in browser can make the agent see, or where it can make the hub write).
Verification: `bash tests/run.sh` in ade-brain, and `bash tests/run.sh` in better-ade/ade-browser-extension.
After: BX6 (built on its branches).

## Today
- `bin/events.py`'s last secret pattern, `[a-z][a-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@`, can start a match at every letter
  of a long run, so it takes quadratic time. `bin/browser_mcp.py` masks the outline with it: a 200,000-character
  hostile outline stalls the server about 52 s.
- The extension cuts the title and url to 2,000 characters (`extension/read.js`, `cut`) before the hub masks them.
  A key that straddles the cut is no longer whole, so the mask misses it and its first 12 characters leak.
- `browser_screenshot`'s folder check refuses a link at the end of the path but follows one in the middle.
- `printable` replaces C0, DEL and C1, but lets format characters (Cf: bidi controls, zero-width) through.
- Three tests pass for the wrong reason or are missing: the link test's folder is named "link", so it passes on the
  path name; no test shows control characters replaced; no test shows a wait for a masked key never matching.

## The change
1. The URL pattern gets a lookbehind, `(?<![a-z0-9+.-])[a-z][a-z0-9+.-]*://...`, so a match starts only at the start of
   a scheme. Every existing masking case keeps its result. (The reviewer measured 0.003 s on the same input.)
2. The extension sends the title and url up to 4,000 characters. The hub masks them, then cuts them to 2,000. The
   comment in `bin/browser_mcp.py` that says otherwise is fixed.
3. A screenshot path is refused when any part of it is a link: its resolved path must equal its absolute path. The
   answer names the part: "... is a link".
4. `printable` also replaces Cf characters with U+FFFD.

## Acceptance criteria (ade-brain `tests/test_browser_mcp.sh` and `tests/test_events.sh`; 2 also in the extension's `tests/run.sh`)
1. **secret_pattern_linear**: Given 200,000 letters with no "://", when the hub masks them, then it takes under 1 s; and
   `user:pass@` in a URL is still masked.
2. **title_and_url_masked_before_cut**: Given a title and a url whose key starts at character 1,990, then the agent sees
   the mask and none of the key's characters; and the extension sends at most 4,000 characters of each.
3. **screenshot_refuses_a_link_mid_path**: Given a folder named `shots` that is a link in the middle of the path, when
   the agent asks for a screenshot there, then the answer says "is a link" and no file is written.
4. **format_characters_replaced**: Given page text with U+202E, U+200B and a control character, then each comes out as
   U+FFFD.
5. **wait_never_matches_masked_text**: Given a page whose only match is a masked key, when the agent waits for that key,
   then the wait times out.
6. **contract_records_the_change**: `.ade/context/browser-extension.md` says the hub masks before it cuts, and the
   4,000-character limit; any other `.ade/context/` file that lists the secret patterns shows the lookbehind.

## Not in this story
- The act fixes from the BX6 review (BX6a). Field checks before typing (BX9).

## Verification record
Reviewer, 2026-12-20, on ade-brain e73e7fc3 (PR #177) and ade-browser-extension d08ea148 (PR #6), both worktrees clean.
- ade-brain `bash tests/run.sh`: exit 0 in 4,833 s; 77 of 77 lines `ok` (73 test files and 4 e2e), among them
  `ok    test_browser_mcp.sh`, `ok    test_events.sh`, `ok    test_browser_host.sh`. No reruns.
- ade-browser-extension `bash tests/run.sh`: exit 0 in 15.6 s; `ok    extension tests (45 top-level)`, `ok    gitleaks`,
  `ok` (node --test: 240 pass, 0 fail).
- CI: #177 ci/verify pass (56m38s), ci-linux/verify pass (39m46s); #6 ci/verify pass (17s), ci-linux/verify pass (11s).
- Tests: AC1 secret_pattern_linear (test_browser_mcp.sh, test_events.sh); AC2 title_and_url_masked_before_cut (hub and
  extension read.test.mjs); AC3 screenshot_refuses_a_link_mid_path; AC4 format_characters_replaced; AC5
  wait_never_matches_masked_text; AC6 contract_records_the_change. Mutants on scratch copies: 15 (12 hub, 3 extension),
  14 caught. The one that survived cuts the outline before masking it; that order predates BX5a, no AC covers it, and a
  conforming extension can't reach it.
- Review (risk high): the build's review plus one adversarial pass by the reviewer. No material finding. Minor
  follow-ups: the JWT pattern is still quadratic (about 16 s per snapshot on a 200,000-character "eyJ" outline), and the
  contract's "masking takes linear time" named more than the URL pattern (reworded in the commit that adds this record);
  a key across the extension's 4,000 cut can still leak its head after a long secret run; a search-only folder in the
  output path is refused; Cf also replaces ZWJ and ZWNJ inside words.
- Done.
