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
