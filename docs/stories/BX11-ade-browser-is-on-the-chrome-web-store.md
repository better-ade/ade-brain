# BX11: ADE Browser is on the Chrome Web Store

Status: **Approved** (2026-12-19: the owner asked for the Chrome and Brave store, then said "ok" to this story on the stories page). Built after BX7. The submission is the owner's, in their own account.

Order change (owner, 2026-12-19: "we need to submit the extension to app store", "chrome store", "or brave store"): the extension repo's half (items 1 to 4, ACs 1 to 6) is built now, after BX2, so the package is ready to upload. The hub's half (items 5 to 7, ACs 7 to 9) still comes after BX7.

Risk: **high**. It publishes, to a public store, an extension that drives a signed-in browser.

After: BX1 to BX6, BX9, BX10 and BX7. The store reviews a working extension, and BX7 is the first story where
`bin/browser` uses it. BX11 can run alongside BX8.

## Today
- The epic leaves the store out:

`docs/stories/BX-ade-browser-extension-epic.md:115-116`
```
## Not in the epic
Windows. The Chrome Web Store (needs its own yes and the owner's developer account). Edge and Firefox. ...
```

- BX4 prints unpacked steps and says there is no listing:

`docs/stories/BX4-extension-install-puts-the-host-in-place.md:79-80`
```
7. **steps_printed**: The output names the extension repo's address, its `extension` folder, Developer mode and Load
   unpacked, and says there is no store listing yet.
```

- The native host takes the extension's ids from `bin/browser-extension-ids` (BX3, BX4). The store's id is one more line
  there.
- Moved 2026-12-19 (owner's yes): the extension lives in its own public repo, better-ade/ade-browser-extension. Items 1 to 4 and the manifest `key` change in
  item 5 are built there; items 5 (the hub's ids file) to 7 in ade-brain.

## Brave
Brave installs extensions from the Chrome Web Store; the button reads "Add to Brave". One listing covers both
browsers. BX4 already writes the host file to Brave's folder.

## The change
1. **`bin/pack`** in the extension repo writes `dist/ade-browser-<version>.zip`. The version comes from
   `extension/manifest.json`.
   - The zip holds only the files the extension runs. It leaves out `extension/test/`, `extension/store/` and dotfiles.
   - The zip's manifest has no `key` field, because the store keeps its own. The repo's manifest is not changed.
   - The command refuses, and writes no zip, if any `*.pem` file or "PRIVATE KEY" text is under `extension/`.
2. **Listing text** in `extension/store/listing.md`:
   - the summary (at most 132 characters) and the description;
   - the single purpose;
   - one justification per permission in the manifest (`debugger`, `storage`, `nativeMessaging`, `activeTab`, `idle`);
   - the privacy-practice answers.
   The text must say plainly that the extension does nothing without ADE on the same computer, and that it reads and
   acts only in a tab the person shares.
3. **Privacy policy** in `docs/privacy.md` in the extension repo. The listing links to its GitHub address. It
   says:
   - what the extension reads: the shared tab's text, its structure, and screenshots taken on request;
   - where that goes: only the local ADE hub, over native messaging;
   - what it never does: send anything to a server of ours, keep history, or sell or share data.
4. **Store pictures** in `extension/store/`:
   - icons at 16, 48 and 128 px, which the manifest names;
   - one to five screenshots at 1280×800;
   - a 440×280 promo tile.
   The screenshots are taken in a headless Chromium on a fixture page (BX8 is not built yet), never from a real
   signed-in site.
5. **The store's id.** After the first upload, the owner copies the public key from the dashboard's Package tab. The
   extension repo's manifest `key` is set to it, so unpacked development copies and the store copy share one id, and
   that id is added to the hub's `bin/browser-extension-ids`.
   `extension/store/listing-url` holds the listing's address.
6. **Install steps.** When `extension/store/listing-url` exists, `bin/browser extension install` prints the store link
   ("Add to Chrome" or "Add to Brave"). The unpacked steps move behind `--dev`.
7. **Versions.** The extension's hello carries `protocol: 1`. When the hub's protocol doesn't match, the host refuses,
   and `bin/browser` says "update ADE Browser" or "update the hub", whichever is behind. A store update can arrive
   before the hub's, or after it.

## Done by the owner, not by an agent
- Register as a Chrome Web Store developer with their own Google account. This means paying the one-time fee, turning
  on 2-step verification and agreeing to the developer terms.
- Upload the zip, paste the listing from `extension/store/listing.md`, and pick who can see it.
- Press Submit.
- An agent never signs in to the dashboard, never handles the account, and never submits.

## Acceptance criteria (1 to 6 in the extension repo's `tests/run.sh`; 7 to 9 in ade-brain `tests/test_browser.sh`)
1. **pack_builds_zip**: The zip is named after the manifest's version. It holds exactly the files the extension runs,
   with no `test/`, `store/` or dotfiles.
2. **pack_strips_key**: The zip's manifest has no `key`. The repo's manifest is unchanged, byte for byte.
3. **pack_refuses_secrets**: When a `*.pem` file or "PRIVATE KEY" text is placed under `extension/`, the command exits
   non-zero and writes no zip.
4. **listing_complete**:
   - `listing.md` has a summary of at most 132 characters, a single purpose, and the privacy answers;
   - it has one justification for each permission in the manifest, checked against the manifest so neither side can
     drift.
5. **privacy_policy_present**: `docs/privacy.md` names what is read, where it goes, and what is never sent.
   `listing.md` links to it.
6. **store_assets_sized**: The icons are 16, 48 and 128 px. There are one to five screenshots at 1280×800, and the
   promo tile is 440×280. The PNG headers are read in the test.
7. **store_id_flows_to_host**: Given a second id in `bin/browser-extension-ids`, the host file's `allowed_origins` holds
   both origins (BX4's `manifest_content`).
8. **install_names_the_store**: With `listing-url` present, `install` prints that link and no unpacked steps. With
   `--dev`, or with no `listing-url`, it prints the unpacked steps.
9. **protocol_mismatch_named**: A hello with `protocol: 2` is refused. `bin/browser` names which side to update.

## Decisions (coordinator defaults; the owner can change them)
- **Unlisted first.** Only people with the link can install. The owner moves it to Public after a week of their own
  use.
- **The privacy policy lives in the extension repo**, not on the website, so it ships with the code it describes.
- **Store review may be slow.** `debugger` and `nativeMessaging` can trigger a closer review. The listing explains
  why each permission is needed.
- **No store publishing API.** Upload and submit stay manual, in the owner's account, with no tokens in CI.

## Not in this story
Edge Add-ons, Firefox. Paid listing. Automatic publishing from CI. Translations of the listing.

## Verification record
(Filled by the reviewer: the real output of the verification command.)

### Extension half, fix round: reviewer, 2026-12-19, on 874c981 (PR better-ade/ade-browser-extension#3)

**Verdict: Ready.** Both material findings below are fixed. The gate is green, and CI passes on every line. The story's
hub half (items 5 to 7, ACs 7 to 9) is still to come.

Verification command, run by the reviewer in /Users/alvin-reyes/Project/ade-browser-extension-bx11a at 874c981:
```
$ bash tests/run.sh; echo "exit=$?"
ok    extension tests (26 top-level)
ok    gitleaks
ok
exit=0
```

CI on 874c981 (`gh pr checks 3 -R better-ade/ade-browser-extension`):
```
ci / verify	pass	23s	https://github.com/better-ade/ade-browser-extension/actions/runs/50496017615/job/155808863359
ci-linux / verify	pass	9s	https://github.com/better-ade/ade-browser-extension/actions/runs/50496017615/job/155808863169
```

F1 (fixed). The F1 repro was run again on a fresh clone at 874c981. bin/pack exits 1, writes no dist/ and names the file
in each of these cases:
- an untracked `local-config.json` holding a token;
- `node_modules/`, which git ignores;
- `popup.js.orig`;
- a binary DER RSA key;
- a base64 EC key without PEM lines;
- `.DS_Store`, which git ignores;
- a changed tracked file;
- a staged file that is not committed;
- a `git archive` copy, outside git;
- a copy nested inside another git repo.

A clean tree still gives the same 9 files, with the same sha256 as fae536e (5d083a4a…afdc).

Mutations of the git checks, in a scratch clone:

| Mutation | Result |
|---|---|
| The checkout check removed | caught |
| `--ignored` dropped | caught |
| `-uno` (no untracked files) | caught |
| Changed tracked files let through | caught |
| The status check removed | caught |
| The top check accepts any repo | survives: no test nests the copy in another repo, and the status check refuses it anyway |
| A failed `git status` ignored | survives, in practice equivalent |
| ls-files swapped for ls-files `--others` | survives, equivalent while the status check holds |

F2 (fixed). The owner note now reads: draft only, for the store id; then, after BX5, BX6 and the hub's item 5, bin/pack
on main, upload that zip, check the test instructions, then Submit. listing_complete checks this order.

The rest of the fix round:
- privacy.md now says that screenshots, text and structure can include frames embedded from other sites, and the
  "never reads" line is now true.
- The Test instructions match the popup's real labels ("Allow … for …", "Share this tab with …", Stop). better-ade/ade-cli
  exists, and its install is one line. `bin/browser extension install` (BX4) and the agent flow (BX7) are not built yet;
  that is honest because the note makes the owner check them before Submit.
- draw.py returns 404 for `../`, `%2e%2e`, `..%2f` and a symlink, for both GET and HEAD. Fixture paths serve 200.
- The extension's code and manifest are unchanged since fae536e.
- A stray `.DS_Store` now blocks pack, and pack names it. That is acceptable: nothing is shipped wrongly, and the fix
  is one `rm`.

Minor follow-ups (not blocking):
- A file marked with `git update-index --skip-worktree` and then edited ships its local edit, and the status stays clean.
  This needs a deliberate command. Fix: compare each file with its blob in HEAD.
- Add a test that nests the copy inside another git repo.
- For an ignored file, the refusal's hint "commit them" is the wrong advice; say "remove it".
- The open minors from the first pass still stand: the PII and personal-communications answers (the owner's call), the
  double read in pack, and the zip being byte-identical only on the same Node.js/zlib version.

### Extension half, first pass: reviewer, 2026-12-19, on fae536e (PR better-ade/ade-browser-extension#3)

**Verdict: Not ready.** The gate is green and every AC test bites, but two material findings stand (below). One fix round.

Verification command, run by the reviewer in /Users/alvin-reyes/Project/ade-browser-extension-bx11a (node v24.4.1, gitleaks installed):
```
$ bash tests/run.sh; echo "exit=$?"
ok    extension tests (26 top-level)
ok    gitleaks
ok
exit=0
```

CI on fae536e (`gh pr checks 3 -R better-ade/ade-browser-extension`):
```
ci / verify	pass	17s	https://github.com/better-ade/ade-browser-extension/actions/runs/50494225018/job/155803351129
ci-linux / verify	pass	7s	https://github.com/better-ade/ade-browser-extension/actions/runs/50494225018/job/155803350747
```

Tests. Each AC has one top-level test, and `tests/run.sh` requires each one by name: pack_builds_zip (AC1), pack_strips_key (AC2),
pack_refuses_secrets (AC3), listing_complete (AC4), privacy_policy_present (AC5), store_assets_sized (AC6). When
pack_strips_key is renamed, run.sh fails with "no passing extension test named pack_strips_key". 38 mutations were run in a
scratch clone, and all 38 were caught: key left in the zip; test/, store/, dotfiles or package.json shipped; .pem check
removed or made case-sensitive; PRIVATE KEY or base64 PKCS#8 check removed; only shipped files scanned; links followed;
zip written then exit 1; refusal with exit 0; dist/ made before the checks; refused content printed; real mtimes; unsorted
order; zip name not taken from the version; version check removed; repo manifest rewritten; a permission missing from or
added to the listing; an extra manifest permission; summary over 132; summary not equal to the description; description
missing; Web history answered No; AI-service line removed from the listing or the policy; "server of ours" removed;
privacy link changed; icon at 49x49 or 128x127; screenshot at 1280x799 or with alpha; promo tile at 440x281; six screenshots
or none.

What the review confirmed:
- `bin/pack` on a clean clone writes 9 files with no `key` in the manifest. `unzip -t` is clean, and two runs give the same
  sha256 (5d083a4a…afdc).
- Refusals write no dist/.
- A symlink is refused.
- The PNGs carry no text or EXIF chunks.
- background.js, sites.js, popup.js, popup.html, cdp-policy.js and package.json are byte-identical to 6042cfd.
- The manifest adds only `description`, `icons` and `action.default_icon`.
- The one-CDP-door test is intact; only its file list changed, and it skips the PNGs in its text scan.
- draw.py uses a throwaway `--user-data-dir` under a temp folder and serves its fixture pages on 127.0.0.1.
- The listing's claims hold for the code: the idle and lock timeouts are 300 s, Cancel ends the share through onDetach,
  the badge reads ADE, and only the popup changes the site list.
- docs/privacy.md says plainly that the agent may send what it reads on to the AI service the person set up.
- No person, email, client or account names appear. "Anthropic" appears only as an example provider.

Material findings (block):
1. **bin/pack ships any untracked or git-ignored file under extension/.** The file list is extension/ minus test/, store/,
   package.json and dotfiles (bin/pack.mjs:46-52, 140). It is not a list of the files the extension runs.
   - Repro, on a clean clone:
     - add `extension/node_modules/x/index.js`;
     - add `extension/local-config.json` holding a `ghp_…` token;
     - add `extension/popup.js.orig`;
     - run `bin/pack`. It exits 0 with 13 files, and all three are in the zip.
   - A binary DER RSA key (`extension/signing.der`) and a base64 EC key without PEM lines also ship.
   - gitleaks scans only history. no_dynamic_code_and_one_cdp_door would catch a stray file, but only if run.sh is run
     before pack.
   - Fix: pack refuses and writes nothing when `git status --porcelain --ignored extension/` is not empty, naming each file.
     It zips only `git ls-files extension/` minus the left-out paths. Add an untracked-file case and a .der case to the tests.
2. **The owner note does not say to pack again before Submit** (extension/store/listing.md:3-4).
   - Followed as written, Submit sends the draft's BX2 zip. Its code has no commands (background.js:10, `NO_COMMANDS`).
     The summary, the description, the single purpose and the debugger justification all say it reads and acts.
   - The store copy also cannot reach the host until item 5 adds its id.
   - Fix: "After BX5, BX6 and item 5 are merged, run bin/pack on main, upload that zip to the draft, then Submit."

Minor follow-ups:
- docs/privacy.md:36 says "never reads ... a site you did not allow". A screenshot of an allowed page shows its cross-site
  iframes. Reword with BX5.
- listing.md:69-74 answers "No, not as such" for PII, personal communications and authentication. A shared webmail or CRM
  tab goes on to the AI service. Consider ticking PII and personal communications (owner's call).
- Add text for the dashboard's test instructions. The store's reviewers need ADE and the host to exercise the extension.
- pack reads each file twice, once to check it and once to zip it. Check and zip the same buffer.
- The zip is byte-identical only on the same Node.js/zlib version.
- draw.py:72 checks the raw path. `/extension/../X` passes the check and serves any repo file (localhost only, for a few
  seconds).
