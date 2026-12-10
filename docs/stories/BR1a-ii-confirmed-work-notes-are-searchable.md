# BR1a-ii: confirmed work notes are searchable, in their folder

Status: **Approved (2026-12-10)** by the owner ("let's do it", to building it next). BR1a-i is Done (895c593, in
v1.3.0). Part two of BR1a (split 2026-12-04, `_bmad-output/review-br1a-2026-12-04.md`).

Risk: **high**. It makes agent-recorded text reachable by later sessions. Review: thorough plus one adversarial pass,
which must try to get a pending note, or altered text, into `bin/brain search`. Verification: `bash tests/run.sh`.
Builds on BR1a-i (`bin/learncheck.py`, the store and the hash) and BR2 (`bin/brain eval`, `.ade/context/brain.md`).

**Threat model:** BR1a-i's. An agent that deliberately forges files with the person's shell is out of scope.

## The change

### What can be indexed (`brain.py`, `sources()`)
- For every walk (hub, `BRAIN_PATHS`, checkouts), by realpath:
  - A file under `<hub>/memory/users/` that is another person's is never a source. Today the user filter applies only
    to the hub walk (`bin/brain.py:69-70`).
  - Under `memory/users/<user>/work/`, only top-level `<YYYYMMDD>-<8 hex>[-n].md` files can be sources, and only when
    they pass `learncheck`'s checks on read and their hash is in the confirmed file. Any other file there (another
    name, `.txt`, a subfolder) never is.
  - A file reached by two walks is indexed once.
- The confirmed file is `$(state_dir)/learn/confirmed.<user>`, passed by `bin/brain`. If it is not a readable regular
  file, no work note is indexed (fail closed). `brain.py` never writes it and never takes `learn.lock`.
- Confirming adds the note on the next incremental index; forgetting or dropping a confirmation removes it. `status`
  uses the same set.

### What a row says
- A work note is one section built from its front matter only: heading `Work note (<scope>)`, text `<note>`, then
  `Source: <source>`.
- **At query time**, `cmd_search` rebuilds a work-note row's heading and text from the file and prints those, never
  `chunks.text`, and only if its hash is in the confirmed file now. Such rows alone carry the marker
  `(work note, recorded <first>)`. A Markdown file elsewhere with a "Work note" heading has no marker.

### Folder scope
- `bin/brain` passes `BRAIN_HERE`: `AGENT_FOLDER`; else `root` when PWD's realpath is the hub root; else the hub folder
  PWD is in; else empty.
- `cmd_search` (not `search()`) returns a work note scoped `hub` or `BRAIN_HERE`. At `root` it returns all; when empty,
  `hub` notes only. It fetches more from `search()` until n rows survive the filter or the candidates run out.
- Folder scope is relevance, not a security boundary: an agent can `cd` to the root (stated).
- `bin/brain eval` scores the unfiltered ranking (`search()`). `.ade/context/brain.md` is reworded from "the same
  `search()` that `bin/brain search` prints" to say so.

## Acceptance criteria (`tests/test_brain_work.sh`; offline; keyword-only search as in `tests/test_brain_eval.sh`)
1. **br1_index_confirmed_only**: a pending note's phrase is not in search. After `confirm` and the next incremental index
   it is, marked. After `forget` and the next index it is not. Another user's note is not in search, including with
   `AGENT_BRAIN_PATHS=<hub>/memory`. With the confirmed file missing, no work note is indexed.
2. **br1_only_real_notes**: `work/x.txt`, `work/sub/x.md` and a wrongly named `.md` under `work/` are not in search. A
   note reachable through the hub walk and `BRAIN_PATHS` appears once.
3. **br1_query_rebuild**: a brain.db row with altered text under a confirmed note's path prints the file's text, not the
   row's. A note whose confirmation was dropped after indexing is not printed. A `docs/x.md` with a `# Work note (hub)`
   heading has no marker.
4. **br1_folder_scoped**: a note scoped to A is returned in A (with `AGENT_FOLDER=A`, and with cwd in A and it unset), at
   the root, and not in B. A `hub` note is returned in B. An empty `BRAIN_HERE` gets `hub` notes only. With more
   than n out-of-scope notes outranking, a folder search still returns n rows.
5. **br1_eval**: `bin/brain eval --json` on BR2's fixture gives the same scores as before. A copy with one confirmed note
   scoped to A, and an eval row asked in B that expects it, still ranks it.
6. **br1_contract_present**: `.ade/context/brain.md` has the indexing, query-time and scope rules and the eval wording.

### Fix round (finding 1, finding 2)
The reviewer's adversarial pass found two material flaws; this is the one fix round.
- **Finding 1: the hub's path in another spelling.** On a case-insensitive disk (macOS), `<parent>/HUB/memory` is the
  hub's memory, but a path compare missed it: another person's file, a pending note and a second copy got in through
  `BRAIN_PATHS`, a checkout in `ACCESS.md` or a relative link. Now identity decides: a folder above the file that is the
  same folder (device and inode) as `<hub>/memory/users`, kept alongside the old compare; a file is the person's own
  only under a folder named `<user>` that is the same folder as theirs; dedup is by device and inode. In
  **br1_index_confirmed_only** (the variant checks skip, with a note, on a case-sensitive disk such as Linux CI).
- **Finding 2: a forged marker line.** A path, heading or text with a newline, carriage return, escape or line
  separator could print a line that starts with the marker. The text output now escapes every character that is not
  printable, and a path shaped like the marker (NFKC, case ignored, past leading space, control, format character or
  combining mark) is never shown. `--json` is unchanged. In **br1_query_rebuild**.

## Contract
- `.ade/context/brain.md`:
  - Work notes are indexed from front matter only, only when confirmed and valid.
  - Other people's files are dropped from every walk; identity, not spelling, decides.
  - The text output escapes every character that is not printable.
  - `cmd_search` rebuilds work-note rows and filters them by `BRAIN_HERE`.
  - `eval` scores the unfiltered ranking.

## Out of scope
- The Stop-hook prompt (BR1a-2), sharing notes with the team, and ranking from use (BR3).
