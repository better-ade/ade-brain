#!/bin/bash
# bin/choose (story PK1): a brainstorm's options as one self-contained ADE page, or one numbered chat message. One
# function per acceptance criterion, named as the story names it.
# bash tests/test_choose.sh [check ...] runs only the named checks (all of them by default).
# Hermetic: stub open and xdg-open first on PATH (never a real browser), a stub bin/chat in the hub copy (never a
# real message), node for the page's reply builder when it is installed.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB" || exit 1   # never the checkout itself
export HOME="$(mktemp -d)" AGENT_STATE="$(mktemp -d)"
unset DISPLAY WAYLAND_DISPLAY
W="$(mktemp -d)"; W="$(cd "$W" && pwd -P)"; mkdir -p "$W/bin" "$W/calls"
# the stand-ins: open and xdg-open log their arguments; bin/chat logs each call's subcommand and text
for s in open xdg-open; do printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/calls/%s"\n' "$W" "$s" > "$W/bin/$s"; done
chmod +x "$W"/bin/*; export PATH="$W/bin:$PATH"
cat > bin/chat <<STUB
#!/bin/bash
n=\$(ls "$W/calls" | grep -c '^chat\.'); printf '%s' "\$1" > "$W/calls/chat.\$n.cmd"; printf '%s' "\${2:-}" > "$W/calls/chat.\$n.text"
exit 0
STUB
chmod +x bin/chat
CH="$HUB/.local/choices"
reset() { rm -rf "$CH" "$W/calls"/* "$W/out" "$W/err"; }
# run <args...>: bin/choose; RC, $W/out and $W/err
run() { bin/choose "$@" > "$W/out" 2> "$W/err"; RC=$?; }
chats() { ls "$W/calls" | grep -c '\.cmd$'; }
# opts <file> <python dict literal>: the JSON file, built from a base of three options, with the given changes
# applied by the python expression (d is the document)
opts() { python3 - "$1" "$2" <<'PY'
import json, sys
d = {"title": "Return path", "question": "How should your pick get back to the agent?", "pick": "one",
     "options": [
       {"id": "A", "title": "Copy reply", "verdict": "Paste one line", "rows": [["Opens a port", "No"]],
        "pros": ["Works on a remote hub"], "cons": ["One paste"],
        "source": [{"path": "templates/hub/CLAUDE.md:76-78", "current": "first current line\nsecond current line",
                    "diff": " first current line\n-second current line\n+an added line"}]},
       {"id": "B", "title": "Send button", "verdict": "One click", "rows": [["Opens a port", "127.0.0.1"]],
        "pros": ["No paste"], "cons": ["A listener"],
        "source": [{"path": "bin/choose:10-12", "current": "", "diff": "+  --wait) ;;"}]},
       {"id": "C", "title": "A Choices page", "verdict": "In ade web", "rows": [["Repos", "two"]],
        "pros": ["Beside the docs"], "cons": ["Large"], "code": False, "source": []}]}
exec(sys.argv[2])
open(sys.argv[1], "w").write(json.dumps(d))
PY
}
page() { cat "$CH"/*.html; }

choose_page() {   # AC1
  opts "$W/good.json" "pass"
  run --no-open "$W/good.json"; assert_eq "$RC" 0 "a valid file [$(cat "$W/err")]"
  assert_eq "$(wc -l < "$W/out" | tr -d ' ')" 1 "one line printed"
  local p; p="$(cat "$W/out")"
  assert_eq "$p" "$CH/$(date +%Y-%m-%d)-return-path.html" "the page's path"
  [ -f "$p" ] || fail "no page at $p"; assert_eq "$(ls "$CH" | wc -l | tr -d ' ')" 1 "one page"
  grep -Eqi 'https?://|//[a-z0-9.-]+\.[a-z]{2,}/' "$p" && fail "a URL in the page: $(grep -Eoi 'https?://[^ "]*' "$p" | head -3)"
  grep -Eqi '<link|<iframe|<object|<embed|<img|@import|url\(|@font-face| src=' "$p" && fail "the page loads something: $(grep -Eoi '<link|<img|@import|url\(|@font-face| src=' "$p" | head -3)"
  python3 -I - "$p" <<'PY' || fail "the CSP meta"
import re, sys
t = open(sys.argv[1]).read()
m = re.findall(r'<meta http-equiv="Content-Security-Policy" content="([^"]*)">', t)
assert len(m) == 1, m
d = {}
for part in m[0].split(";"):
    w = part.split()
    if w: d[w[0]] = w[1:]
assert d.pop("default-src") == ["'none'"], m
assert d.pop("style-src") == ["'unsafe-inline'"], m
assert d.pop("script-src") == ["'unsafe-inline'"], m
assert all(v == ["'none'"] for v in d.values()), m   # anything else only closes more
PY
  # the page is the head of the file: the CSP meta comes before any style or script
  python3 -I -c 'import sys; t = open(sys.argv[1]).read(); assert t.index("Content-Security-Policy") < t.index("<style") < t.index("<script")' "$p" || fail "the CSP meta comes first"
}

choose_escape() {   # AC2
  opts "$W/evil.json" '
E = "<script>alert(1)</script> \"q\" & </pre><x-evil>"
d["title"] = "T " + E; d["question"] = "Q " + E
for o in d["options"]:
    o["title"] += E; o["verdict"] += E; o["rows"] = [[E, E]]; o["pros"] = [E]; o["cons"] = [E]
d["options"][0]["source"] = [{"path": "p" + E + ":1-2", "current": E + "\n" + E, "diff": "-" + E + "\n+" + E}]'
  run --no-open "$W/evil.json"; assert_eq "$RC" 0 "a file with markup in it [$(cat "$W/err")]"
  local p; p="$(cat "$W/out")"
  assert_eq "$(grep -o '<script' "$p" | wc -l | tr -d ' ')" 1 "only the page's own script tag"
  grep -q '<x-evil' "$p" && fail "a tag from the JSON reached the page"
  grep -q 'alert(1)</script>' "$p" && fail "the JSON's script reached the page"
  assert_eq "$(grep -o '<pre' "$p" | wc -l | tr -d ' ')" "$(grep -o '</pre>' "$p" | wc -l | tr -d ' ')" "every </pre> is the page's own"
  python3 -I - "$p" <<'PY' || fail "the values come out as text"
import sys
t = open(sys.argv[1]).read()
e = "&lt;script&gt;alert(1)&lt;/script&gt; &quot;q&quot; &amp; &lt;/pre&gt;&lt;x-evil&gt;"
n = t.count(e)
# the title (twice: <title> and the top bar), the question, and for each of 3 options its title, verdict, row label,
# row value, pro and con; option A's path, two current lines and two diff lines
assert n >= 3 + 3 * 6 + 5, n
assert "<title>T " + e + "</title>" in t
PY
}

choose_order() {   # AC3
  opts "$W/rec.json" 'd["options"][1]["recommended"] = True'
  run --no-open "$W/rec.json"; assert_eq "$RC" 0 "one recommended [$(cat "$W/err")]"
  python3 -I - "$(cat "$W/out")" <<'PY' || fail "the recommended option is first and tagged"
import re, sys
t = open(sys.argv[1]).read()
ids = re.findall(r'id="opt-([A-Z])"', t)
assert ids == ["B", "A", "C"], ids
tags = [m.start() for m in re.finditer(r'<span class="tag">Recommended</span>', t)]
assert len(tags) == 1 and t.index('id="opt-B"') < tags[0] < t.index('id="opt-A"'), tags
PY
  reset; opts "$W/two.json" 'd["options"][1]["recommended"] = True; d["options"][2]["recommended"] = True'
  run --no-open "$W/two.json"; assert_eq "$RC" 2 "two recommended"
  grep -qi "recommended" "$W/err" || fail "the refusal names it: $(cat "$W/err")"
  [ -z "$(ls "$CH" 2>/dev/null)" ] || fail "two recommended wrote a page"
  reset; opts "$W/none.json" "pass"
  run --no-open "$W/none.json"; assert_eq "$RC" 0 "none recommended"
  python3 -I - "$(cat "$W/out")" <<'PY' || fail "no recommendation: the JSON order, no tag"
import re, sys
t = open(sys.argv[1]).read()
assert re.findall(r'id="opt-([A-Z])"', t) == ["A", "B", "C"]
assert 'class="tag"' not in t and "ecommend" not in t.split("<body", 1)[1].split("<script", 1)[0]
PY
}

choose_source() {   # AC4
  opts "$W/src.json" "pass"
  run --no-open "$W/src.json"; assert_eq "$RC" 0 "sources [$(cat "$W/err")]"
  python3 -I - "$(cat "$W/out")" <<'PY' || fail "the heading, the current lines, then the diff, marked"
import sys
t = open(sys.argv[1]).read()
a = t.index('id="opt-A"'); b = t.index('id="opt-B"')
card = t[a:b]
i = [card.index(s) for s in ('>templates/hub/CLAUDE.md:76-78<', '>first current line<', '>second current line<',
                             '<span class="d">-second current line</span>', '<span class="a">+an added line</span>')]
assert i == sorted(i), i
# the diff's context line is shown too, unmarked
assert '<span> first current line</span>' in card, card
# a new file (no current lines): only the diff
cb = t[b:t.index('id="opt-C"')]
assert '>bin/choose:10-12<' in cb and '<span class="a">+  --wait) ;;</span>' in cb, cb
PY
  reset; opts "$W/nosrc.json" 'd["options"][0]["source"] = []'
  run --no-open "$W/nosrc.json"; assert_eq "$RC" 2 "code but no source"
  grep -q "A" "$W/err" && grep -qi "source" "$W/err" || fail "the refusal names the option and its source: $(cat "$W/err")"
  [ -z "$(ls "$CH" 2>/dev/null)" ] || fail "an option with no source wrote a page"
  reset; opts "$W/nosrc2.json" 'del d["options"][1]["source"]'
  run --no-open "$W/nosrc2.json"; assert_eq "$RC" 2 "code and the source left out"
}

choose_reply() {   # AC5
  if ! command -v node >/dev/null; then echo "choose_reply: skipped, node is not installed" >&2; return 0; fi
  opts "$W/r.json" "pass"
  run --no-open "$W/r.json"; assert_eq "$RC" 0 "the page [$(cat "$W/err")]"
  # the page's own reply builder, as the page holds it, between its markers
  python3 -I - "$(cat "$W/out")" > "$W/builder.js" <<'PY' || fail "the reply builder's markers"
import sys
t = open(sys.argv[1]).read()
print(t.split("/* reply builder */", 1)[1].split("/* end reply builder */", 1)[0])
PY
  cat >> "$W/builder.js" <<'JS'
const eq = (a, b, what) => { if (JSON.stringify(a) !== JSON.stringify(b)) { console.error(what + ": got " + JSON.stringify(a) + " want " + JSON.stringify(b)); process.exit(1); } };
eq(reply(["B"], ""), "pick B", "one");
eq(reply(["C", "B"], ""), "pick B, C", "many, in letter order");
eq(reply(["B"], "  keep \n\t it   small  "), "pick B. Notes: keep it small", "the note's whitespace folded");
eq(reply(["B"], "   "), "pick B", "a blank note");
eq(reply([], "a note"), "", "nothing picked");
eq(choose(choose([], "A", false), "B", false), ["B"], "pick one: a second pick replaces the first");
eq(choose(["B"], "B", false), ["B"], "pick one: the same pick again stays");
eq(choose(choose([], "C", true), "B", true), ["B", "C"], "pick many: both");
eq(choose(["B", "C"], "B", true), ["C"], "pick many: again takes it back");
eq(reply(choose(choose([], "C", true), "B", true), "x"), "pick B, C. Notes: x", "many with a note");
JS
  node "$W/builder.js" 2> "$W/err" || fail "the reply builder: $(cat "$W/err")"
}

choose_bad_input() {   # AC6
  local name want
  bad() { name="$1"; want="$2"; run --no-open "$W/bad.json"; assert_eq "$RC" 2 "$name: exit"
    assert_eq "$(wc -l < "$W/err" | tr -d ' ')" 1 "$name: one line [$(cat "$W/err")]"
    grep -qi -- "$want" "$W/err" || fail "$name: the line names the problem [$(cat "$W/err")]"
    assert_eq "$(cat "$W/out")" "" "$name: nothing printed"
    [ -z "$(ls "$CH" 2>/dev/null)" ] || fail "$name: something was written"; reset; }
  printf '{"title": "x", "question": ' > "$W/bad.json"; bad "malformed JSON" "JSON"
  printf '[1, 2]' > "$W/bad.json"; bad "not an object" "JSON"
  printf '{"question": "q", "pick": "one", "options": [{"id": "A", "title": "a", "code": false, "x": NaN}, {"id": "B", "title": "b", "code": false}]}' > "$W/bad.json"; bad "NaN" "JSON"
  opts "$W/bad.json" 'del d["question"]'; bad "a missing question" "question"
  opts "$W/bad.json" 'd["question"] = "  "'; bad "a blank question" "question"
  opts "$W/bad.json" 'd["options"] = d["options"][:1]'; bad "one option" "two"
  opts "$W/bad.json" 'd["options"][2]["id"] = "A"'; bad "a duplicate id" "A"
  opts "$W/bad.json" 'd["options"][2]["id"] = "c"'; bad "a lower-case id" "id"
  opts "$W/bad.json" 'd["options"][2]["id"] = "CC"'; bad "a two-letter id" "id"
  opts "$W/bad.json" 'd["options"][2]["id"] = "3"'; bad "a digit id" "id"
  opts "$W/bad.json" '
import copy
d["options"] = [dict(copy.deepcopy(d["options"][2]), id=chr(65 + i % 26)) for i in range(27)]'; bad "27 options" "26"
  opts "$W/bad.json" 'd["pick"] = "some"'; bad "pick some" "pick"
  opts "$W/bad.json" 'del d["pick"]'; bad "no pick" "pick"
  opts "$W/bad.json" 'd["options"][0]["rows"] = "Opens a port"'; bad "rows not a list" "rows"
  bin/choose --no-open "$W/missing.json" > "$W/out" 2> "$W/err"; assert_eq "$?" 2 "a missing file"
  bin/choose > "$W/out" 2> "$W/err"; assert_eq "$?" 2 "no file"
  reset
}

choose_open() {   # AC7
  opts "$W/o.json" "pass"
  run --no-open "$W/o.json"; assert_eq "$RC" 0 "--no-open [$(cat "$W/err")]"
  [ -f "$(cat "$W/out")" ] || fail "--no-open printed no page"
  [ -z "$(ls "$W/calls")" ] || fail "--no-open opened something: $(cat "$W/calls"/*)"
  reset; run "$W/o.json"; assert_eq "$RC" 0 "open on a Mac"
  assert_eq "$(cat "$W/calls/open" 2>/dev/null)" "$(cat "$W/out")" "a Mac opens the page, once"
  reset; AGENT_PLATFORM=linux run "$W/o.json"; assert_eq "$RC" 0 "Linux, no desktop"
  [ -f "$(cat "$W/out")" ] || fail "no desktop: no page printed"
  [ -z "$(ls "$W/calls")" ] || fail "no DISPLAY on Linux, yet something opened: $(ls "$W/calls")"
  reset; DISPLAY=:0 AGENT_PLATFORM=linux run "$W/o.json"; assert_eq "$RC" 0 "Linux with a desktop"
  assert_eq "$(cat "$W/calls/xdg-open" 2>/dev/null)" "$(cat "$W/out")" "a Linux desktop opens the page"
}

choose_chat() {   # AC8
  opts "$W/c.json" 'd["options"][1]["recommended"] = True'
  run --chat "$W/c.json"; assert_eq "$RC" 0 "--chat [$(cat "$W/err")]"
  assert_eq "$(chats)" 1 "bin/chat called once"; assert_eq "$(cat "$W/calls/chat.0.cmd")" say "as bin/chat say"
  [ -z "$(ls "$CH" 2>/dev/null)" ] || fail "--chat wrote a page"
  local t="$W/calls/chat.0.text"; [ "$(wc -l < "$t")" -lt 15 ] || fail "more than 15 lines: $(cat "$t")"
  python3 -I - "$t" <<'PY' || fail "the message: $(cat "$t")"
import sys
l = open(sys.argv[1]).read().split("\n")
assert l[0] == "How should your pick get back to the agent?", l
assert l[1].startswith("B. Send button (recommended)"), l
assert l[2].startswith("A. Copy reply") and "recommended" not in l[2], l
assert l[3].startswith("C. A Choices page"), l
assert l[4].lower().startswith("reply with a letter"), l
assert len(l) == 5, l
t = "\n".join(l)
assert "<" not in t and "second current line" not in t and "CLAUDE.md" not in t, "HTML or source in the message"
PY
  # pick many: the reply line asks for letters
  reset; opts "$W/m.json" 'd["pick"] = "many"'; run --chat "$W/m.json"; assert_eq "$RC" 0 "--chat, many"
  tail -n 1 "$W/calls/chat.0.text" | grep -qi "letter" || fail "the many reply line: $(cat "$W/calls/chat.0.text")"
  # a secret-looking value, in the question or in a source the message never holds: nothing sent
  local v; v="$(printf 'pass%s: %s' word "$(printf 'zq%s' 9x8w7v6)")"
  reset; opts "$W/s.json" "d['question'] = 'Which one? $v'"; run --chat "$W/s.json"; assert_eq "$RC" 2 "a secret in the question"
  grep -qi "secret" "$W/err" || fail "the refusal says why: $(cat "$W/err")"; assert_eq "$(chats)" 0 "a secret: bin/chat never called"
  reset; opts "$W/s2.json" "d['options'][0]['source'][0]['diff'] = '+$v'"; run --chat "$W/s2.json"; assert_eq "$RC" 2 "a secret in a diff"
  assert_eq "$(chats)" 0 "a secret in a diff: bin/chat never called"
  # the secret check itself breaks (Python exits 1 on a crash, as it does for "no secret"): refused, nothing sent
  cp bin/events.py "$W/events.py.keep"; printf 'raise RuntimeError("broken")\n' > bin/events.py
  reset; opts "$W/k.json" "pass"; run --chat "$W/k.json"; cp "$W/events.py.keep" bin/events.py
  assert_eq "$RC" 2 "a broken secret check"; assert_eq "$(chats)" 0 "a broken secret check: bin/chat never called"
  # one message of at most 15 lines: 14 options do not fit, and nothing is sent
  reset; opts "$W/14.json" '
import copy
d["options"] = [dict(copy.deepcopy(d["options"][2]), id=chr(65 + i)) for i in range(14)]'
  run --chat "$W/14.json"; assert_eq "$RC" 2 "14 options in one message"; assert_eq "$(chats)" 0 "14 options: nothing sent"
  reset; opts "$W/13.json" '
import copy
d["options"] = [dict(copy.deepcopy(d["options"][2]), id=chr(65 + i)) for i in range(13)]'
  run --chat "$W/13.json"; assert_eq "$RC" 0 "13 options [$(cat "$W/err")]"; assert_eq "$(wc -l < "$W/calls/chat.0.text" | tr -d ' ')" 14 "15 lines"
  # bad input: the same refusal as the page, nothing sent
  reset; opts "$W/b.json" 'del d["question"]'; run --chat "$W/b.json"; assert_eq "$RC" 2 "--chat, bad input"; assert_eq "$(chats)" 0 "bad input: nothing sent"
}

choose_rule() {   # AC9
  assert_contains templates/hub/CLAUDE.md "**Brainstorms end in a picker.** When {{OWNER}} asks to brainstorm" "the rule"
  assert_contains templates/hub/CLAUDE.md 'run `bin/choose <file>`' "the rule names the command"
  assert_contains templates/hub/CLAUDE.md '`bin/choose --chat <file>`' "the rule names --chat"
  assert_contains templates/hub/README.md '| `bin/choose <file>`, `bin/choose --chat <file>` |' "the README row"
  local D; D="$(mktemp -d)/h"
  ( stub_security; bin/init --persona devops-sre --client "Acme Corp" --owner "Sam Lee" --dest "$D" >/dev/null 2>&1 ) || fail "bin/init"
  assert_contains "$D/CLAUDE.md" "**Brainstorms end in a picker.** When Sam Lee asks to brainstorm" "the rule rendered with the owner's name"
  assert_contains "$D/README.md" '`bin/choose <file>`' "the README row in the hub"
}

choose_theme() {   # AC10
  opts "$W/t.json" "pass"
  run --no-open "$W/t.json"; assert_eq "$RC" 0 "the page [$(cat "$W/err")]"
  python3 -I - "$(cat "$W/out")" <<'PY' || fail "the theme"
import re, sys
t = open(sys.argv[1]).read()
assert "light-dark(" in t or "prefers-color-scheme" in t, "light and dark"
assert "color-scheme:light dark" in t.replace(" :", ":").replace(": ", ":"), "both schemes"
m = re.search(r"@media \(prefers-reduced-motion:\s*reduce\)\{(.*?)\}\s*\}", t, re.S)
assert m and "animation:none" in m.group(1).replace(" ", "") and ".mbody" in m.group(1), "reduced motion stops the mascot"
assert 'class="mbody"' in t, "the mascot"
assert re.search(r'<meta name="viewport" content="width=device-width, initial-scale=1">', t), "the viewport meta"
# every form field's font is 16 px or larger
fields = re.findall(r"(?:^|\})([^{}]*\b(?:input|textarea|select)\b[^{}]*)\{([^}]*)\}", t)
sizes = [int(x) for sel, body in fields for x in re.findall(r"font(?:-size)?:[^;]*?(\d+)px", body)]
assert fields and sizes and min(sizes) >= 16, (fields, sizes)
assert "<input" in t and 'id="notes"' in t, "the note field"
PY
}

ALL="choose_page choose_escape choose_order choose_source choose_reply choose_bad_input choose_open choose_chat choose_rule choose_theme"
for t in ${@:-$ALL}; do reset; "$t" || fail "$t"; done
echo ok
