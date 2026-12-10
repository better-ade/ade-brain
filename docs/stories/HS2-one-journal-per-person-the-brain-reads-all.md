# HS2: one journal file per person, and the brain reads them all

Status: **Dropped 2026-12-09** (owner: "HS3 v5: yes, HS2 A"). HS3 gives each hub one writer, so there is no
per-person journal to separate. The brain goal ("store this somewhere so the AI (brain) knows about it") moves to
HS4, "bin/brain search reads linked hubs".

Owner, 2026-12-08:
- "the shared hub is for 2 to 3 devs sharing a hub"
- "maybe we separate the journal per folder (depending on the number of share?)"
- "but we do need to store this somewhere so the AI (brain) knows about it."
- Review (https://claude.ai/artifact/Hn7Kt7aTGVtPETQYDey6NE): "yes please", fixes folded in.

## Per person, not per folder
The clash happens when two people write the same file.
- **Per folder:** two people on the same project (the usual case for a team of 2 or 3) still share a file.
- **Per person:** each day file has one writer, so it can't clash, whether one person or three share the hub. The hub
  already names each person this way: `hub_user`, the same name as `memory/users/<user>/`.
  (`journal/delegations-YYYY-MM.md` stays shared; HS1's union rule covers it.)

The brain still sees one journal. `bin/context` merges everyone's entries by time, names who wrote each, and lists who
is in the hub. The session-start hook prints that, so every agent starts knowing what the others did.

## Today
`bin/journal:5-7`. One file per day for everyone:
```
F="$1"; shift; J="$H/journal/$(utc_today).md"; mkdir -p "$H/journal"
[ -f "$J" ] || printf '# Journal %s\n' "$(utc_today)" > "$J"
printf '\n## %s UTC · %s\n%s\n' "$(utc_now)" "$F" "$*" >> "$J"
```
`bin/lib.sh:512` and `:528-529`. The name comes from `hub.conf` or `.local/hub.conf`, else the login name:
```
unset HUB_USER   # story L1: <user> comes from hub.conf or the system user, never the environment
hub_user() { local u="${HUB_USER:-}"; [ "${AGENT_PLATFORM_TEST:-}" = 1 ] && [ -n "${AGENT_USER:-}" ] && u="$AGENT_USER"   # tests only
  [ -n "$u" ] || u="$(id -un 2>/dev/null || printf '%s' "${USER:-}")"
```
Every ADE Computer logs in as `ade` (ade-computer `image/Dockerfile:16`, `USER ade`), and many Linux servers as
`ubuntu`. Two developers on such machines would get the same name, and the same file.

`bin/context:4-16`. The "Recent journal" reads the newest 3 files, filters on the whole heading, and folds repeats by
folder and text:
```
entries() {  # [folder filter] -> journal entries, oldest first, from the newest 3 journal files
  local files; files=$(ls "$H"/journal/20*.md 2>/dev/null | tail -3)
  [ -n "$files" ] || return 0
  awk -v f="${1:-}" '/^## /{if(e!="" && (f=="" || index(h,f))) print e; h=$0; e=$0; next} {if(e!="") e=e "\n" $0}
    END{if(e!="" && (f=="" || index(h,f))) print e}' $files
}
fold_repeats() {  # consecutive entries with the same folder and body -> one "## first to last UTC · folder (n×)" entry (display only)
  awk 'function out(){if(!cn)return; print (cn>1) ? "## " t1 " to " t2 " UTC · " cf " (" cn "×)" : ch; if(cb!="")print cb; print ""}
    function take(  k){sub(/\n+$/,"",b); k=f "\034" b
      if(cn&&k==ck){cn++;t2=t;return} out(); cn=1;ck=k;cf=f;cb=b;ch=h;t1=t2=t}
    /^## /{if(h!="")take(); h=$0; f=$0; sub(/^[^·]*· /,"",f); t=$2; b=""; next} h!=""{b=b $0 "\n"}
    END{if(h!="")take(); out()}'
```
`bin/changes:52-61`. Files in name order; only an entry's text lines are kept, not its heading:
```
for j in sorted(glob.glob(os.path.join(H, "journal", "[0-9]*.md"))):
    cur = None
    for line in open(j, encoding="utf-8", errors="replace"):
        m = re.match(r"^## .* · (.+)$", line.rstrip("\n"))
        if m:
            cur = m.group(1).strip(); cur = "." if cur == "hub" else cur
            ...
            entries.setdefault(cur, []).append([]); continue
        if cur is not None and line.strip(): entries[cur][-1].append(line.strip())
```
`bin/dispatch:151`. Dispatch reads only today's shared file:
```
  awk -v f="$F" '/^## /{h=$0; sub(/^## [^·]*· /,"",h); next} /^dispatch/ && h==f {l=$0} END{print l}' "$H/journal/$(utc_today).md" 2>/dev/null
```

## Change
**1. Each person writes their own file.** The heading names them.
```diff
--- bin/journal
-F="$1"; shift; J="$H/journal/$(utc_today).md"; mkdir -p "$H/journal"
-[ -f "$J" ] || printf '# Journal %s\n' "$(utc_today)" > "$J"
-printf '\n## %s UTC · %s\n%s\n' "$(utc_now)" "$F" "$*" >> "$J"
+F="$1"; shift; U="$(hub_user)"; J="$H/journal/$(utc_today).$U.md"; mkdir -p "$H/journal"
+[ -f "$J" ] || printf '# Journal %s · %s\n' "$(utc_today)" "$U" > "$J"
+printf '\n## %s UTC (%s) · %s\n%s\n' "$(utc_now)" "$U" "$F" "$*" >> "$J"
```
**2. The name is the person's GitHub login.** `bin/setup` writes `HUB_USER=<login>` (`gh api user -q .login`) to
`.local/hub.conf` when neither conf sets it. Without `gh` or a sign-in it writes nothing and prints `set HUB_USER in
.local/hub.conf`. Two machines with the same login name then stay apart.

**3. One reader for every journal file, in `bin/lib.sh` (shell) and `bin/changes` (Python).**
- `journal_entries <days>` prints every entry from the newest `<days>` dates, from every person's file and the old
  one-file days. Each entry carries its date (from the file name: headings hold only `HH:MM`), time, person (empty
  for an old entry) and folder. Entries are sorted by date, then time; ties stay in file-name order.
- `journal_people <days>` prints the names in those files' names, sorted and comma-separated.
```diff
--- bin/context
-  local files; files=$(ls "$H"/journal/20*.md 2>/dev/null | tail -3)
-  [ -n "$files" ] || return 0
-  awk -v f="${1:-}" '/^## /{if(e!="" && (f=="" || index(h,f))) print e; h=$0; e=$0; next} {if(e!="") e=e "\n" $0}
-    END{if(e!="" && (f=="" || index(h,f))) print e}' $files
+  journal_entries 3 | awk -v f="${1:-}" 'function hit(  x){x=h; sub(/^[^·]*· /,"",x); return f=="" || index(x,f)}   # the folder part only
+    /^## /{if(e!="" && hit()) print e; h=$0; e=$0; next} {if(e!="") e=e "\n" $0}
+    END{if(e!="" && hit()) print e}'
 (fold_repeats: the writer joins the fold key and stays in the folded heading)
-    function take(  k){sub(/\n+$/,"",b); k=f "\034" b
+    function take(  k){sub(/\n+$/,"",b); k=w "\034" f "\034" b
+  echo "People in this hub: $(journal_people 3)"
--- bin/changes
-for j in sorted(glob.glob(os.path.join(H, "journal", "[0-9]*.md"))):
+for date, time, who, folder, lines in journal_entries(H):   # every file, sorted by date then time
+    # each new entry is shown as "<who>: <text>" (old entries without a person as today)
--- bin/dispatch
-  ... "$H/journal/$(utc_today).md" 2>/dev/null
+  ... "$H/journal/$(utc_today).$(hub_user).md" 2>/dev/null   # this person's own dispatch lines
```
`journal/<date>.md` files from before HS2 stay where they are and are still read. Nothing is renamed. The union rule
in HS1 stays as a backstop for one person on two machines.

**4. Tests that name the old file** change only where they do: test_adopt, test_brain_eval, test_briefing,
test_changes, test_context, test_dispatch, test_init, test_monitor, test_report, test_session_end, test_update.

**5. Context store.** A new `.ade/context/journal.md` records the file name (`journal/<date>.<user>.md`), the heading
(`## HH:MM UTC (<user>) · <folder>`), the old form still read, and `journal_entries`'s order.

## Acceptance criteria (tests/test_journal.sh, new; test_context.sh, test_changes.sh, test_dispatch.sh, test_setup.sh)
1. `hs2_one_file_per_person`: with `HUB_USER=ana` in the test hub's `.local/hub.conf` (lib.sh ignores the
   environment's), `bin/journal app "x"` writes `journal/<date>.ana.md` with the heading `## HH:MM UTC (ana) · app`.
   With `HUB_USER=ben` it writes `journal/<date>.ben.md`.
2. `hs2_user_from_github`: `bin/setup` with a fake `gh` that answers `ana-dev` writes `HUB_USER=ana-dev` to
   `.local/hub.conf`. It leaves a set `HUB_USER` alone, and with no `gh` it writes nothing and says so.
3. `hs2_brain_sees_everyone`: ana's 10:00 entry and ben's 09:00 entry show in `bin/context`'s "Recent journal" in time
   order (ben's first), each naming who. Identical lines from ana and ben are never folded together.
4. `hs2_people_listed`: `bin/context` lists "People in this hub: ana, ben" from the last 3 days' files.
5. `hs2_last_three_days`: three people over four days give the newest 3 days of all three, not the newest 3 files.
6. `hs2_folder_filter`: `bin/context app` shows only `app` entries, from everyone. A person named `app` with entries in
   other folders doesn't match.
7. `hs2_changes_reads_all`: `bin/changes` groups everyone's entries per folder, in date and time order across files
   (ben's 09:00 before ana's 10:00), each with its writer's name.
8. `hs2_dispatch_own_line`: dispatch's "same as last time" check reads only this person's file. Ben's identical line
   does not stop ana's.
9. `hs2_old_days_read`: a hub with `journal/2026-12-07.md` (the old form) and new per-person files shows both in
   order, and nothing is moved.

## Not in this story
- One `STATE.md` per person (HS1, "Not in this story").
- `memory/users/<user>/` already holds each person's profile, feedback and work notes (`bin/learn`); HS2 doesn't
  change it.
- Renaming an existing hub's journal files to the new form.
