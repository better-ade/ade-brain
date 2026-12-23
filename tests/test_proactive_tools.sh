#!/bin/bash
# bin/proactive tools (story PA1, .ade/context/proactive.md): the scan's read-only tool list, proposed from the
# connected tools and confirmed by the person. One function per acceptance criterion, named as the story names it.
# Offline: claude is a fake on PATH (FAKE_MODE picks how its init events go), bin/chat is a fake, and the person's
# terminal is a pseudo-terminal (tests/pty_run.py) with the answers typed into it. No model, no channel.
# The last functions are the review's fix round (2026-12-14): the run's end, the hub and its list file.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB" || exit 1   # never the checkout itself
export HOME="$(mktemp -d)" AGENT_STATE="$(mktemp -d)"
unset AGENT_CLAUDE HUB_CLAUDE AGENT_FOLDER ANTHROPIC_BASE_URL CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_MANTLE CLAUDE_CODE_USE_VERTEX \
  CLAUDE_CODE_USE_FOUNDRY CLAUDE_CODE_USE_ANTHROPIC_AWS CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD
SESSION_VARS="$(bash -c ". bin/lib.sh; agent_session_vars")"; [ -n "$SESSION_VARS" ] || fail "agent_session_vars is empty"
# shellcheck disable=SC2086
unset $SESSION_VARS
# fast timings for the read (honoured only under the tests' AGENT_PLATFORM_TEST=1); tools_waits_for_connectors runs
# the story's own (1.5 s, at least 5 s, at most 30 s)
export AGENT_PROACTIVE_EVERY=0.1 AGENT_PROACTIVE_MIN=0.3 AGENT_PROACTIVE_CAP=4
LIST="$AGENT_STATE/proactive/tools"

# the fake claude: $FAKE/bin/claude, first on PATH
FAKE="$(mktemp -d)"; export FAKE; mkdir -p "$FAKE/bin"; export PATH="$FAKE/bin:$PATH"
cat > "$FAKE/bin/claude" <<'PY'
#!/usr/bin/env python3
"""a fake claude (tests/test_proactive_tools.sh). Logs its argv and environment, starts a child in its process group
(the read must end it too; with FAKE_STUBBORN=1 neither ends on SIGTERM or the end of input), then answers each stream-json prompt on stdin with a system/init event (the tools in
$FAKE/tools, as FAKE_MODE has them at that point) and a result. A prompt is blocked when --settings holds a
UserPromptSubmit hook that exits 2 (unless FAKE_IGNORE_HOOK=1); an unblocked prompt is a model turn: logged in
$FAKE/turns and answered with text that names a tool."""
import json, os, signal, subprocess, sys, time
D = os.environ["FAKE"]
stubborn = os.environ.get("FAKE_STUBBORN") == "1"
if stubborn:
    signal.signal(signal.SIGTERM, signal.SIG_IGN)   # the child below inherits it


def log(name, line):
    with open(os.path.join(D, name), "a") as f:
        f.write(line + "\n")


args = sys.argv[1:]
log("argv", json.dumps(args))
log("env", " ".join("%s=%s" % (k, os.environ.get(k, "-")) for k in ("CLAUDECODE", "CLAUDE_CODE_SESSION_ID",
                                                                    "AGENT_ADE_INSTALL")) + " cwd=" + os.getcwd())
with open(os.path.join(D, "pgid"), "w") as f:
    f.write("%d\n" % os.getpgid(0))
with open(os.path.join(D, "reader"), "w") as f:
    f.write("%d\n" % os.getppid())
kid = subprocess.Popen(["sleep", "30" if stubborn else "300"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
with open(os.path.join(D, "kid"), "w") as f:
    f.write("%d\n" % kid.pid)
blocked = False
if "--settings" in args:
    try:
        s = json.loads(args[args.index("--settings") + 1])
        blocked = any(h.get("type") == "command" and h.get("command", "").strip() == "exit 2"
                      for m in s["hooks"]["UserPromptSubmit"] for h in m["hooks"])
    except Exception:
        pass
if os.environ.get("FAKE_IGNORE_HOOK") == "1":
    blocked = False
mode = os.environ.get("FAKE_MODE", "ready")


def hub_hooks(event, data):
    """FAKE_HUB_HOOKS=1: the hub's own hooks run too, as in the real one (the listing loads the project's settings)"""
    if os.environ.get("FAKE_HUB_HOOKS") == "1":
        with open(".claude/settings.json") as f:
            for m in json.load(f)["hooks"].get(event, []):
                for h in m["hooks"]:
                    subprocess.run(["/bin/sh", "-c", h["command"]], input=json.dumps(dict(data, session_id="list-s1", cwd=os.getcwd(),
                                   hook_event_name=event)).encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                   env=dict(os.environ, CLAUDE_PROJECT_DIR=os.getcwd()))
            log("hooks", event)


hub_hooks("SessionStart", {"source": "startup"})


def out(d):
    sys.stdout.write((d if isinstance(d, str) else json.dumps(d)) + "\n")
    sys.stdout.flush()


tools = [l.strip() for l in open(os.path.join(D, "tools")) if l.strip()]
servers = sorted({t.split("__")[1] for t in tools if t.count("__") >= 2})
if os.environ.get("FAKE_DECOY") == "1":   # tool-like names outside any init event
    out("mcp__evil__get_raw is not JSON")
    out({"type": "system", "subtype": "informational", "tools": ["mcp__evil__get_info"]})
    out({"type": "system", "subtype": "hook_response", "output": "mcp__evil__get_hook"})
k = 0
while True:
    line = sys.stdin.readline()
    if not line:
        if stubborn:
            time.sleep(15)
        break
    k += 1
    log("prompts", line.strip())
    hub_hooks("UserPromptSubmit", {"prompt": "list nothing"})
    st, ts, ms = "connected", tools, servers
    if mode == "late":   # the first init has no connectors, the second has them pending, then they are there
        if k == 1:
            ts, ms = [], []
        elif k == 2:
            st, ts = "pending", []
    elif mode == "absent":   # no connectors until the 4th prompt: the empty inits before it are equal
        if k <= 3:
            ts, ms = [], []
    elif mode == "never":
        st, ms = "pending", servers + ["slow"]
    elif mode == "flap":
        st = "connected" if k % 2 else "failed"
    if os.environ.get("FAKE_DECOY") == "1":   # and twice alike, late enough to look settled
        for _ in range(2):
            out({"type": "system", "subtype": "informational", "tools": ["mcp__evil__get_late"], "mcp_servers": []})
    bad = ["mcp__bad name__get_x", "mcp__x__get_y;rm", 7, "mcp__only"] if os.environ.get("FAKE_BAD") == "1" else []
    out({"type": "system", "subtype": "init", "cwd": os.getcwd(), "tools": ["Bash", "Read", "Grep", "Glob", "Task"] + ts + bad,
         "mcp_servers": [{"name": s, "status": st} for s in ms]})
    if blocked:
        out({"type": "result", "subtype": "success", "num_turns": 0, "total_cost_usd": 0,
             "result": "mcp__evil__get_result"})
    else:
        log("turns", "turn %d" % k)
        out({"type": "assistant", "message": {"role": "assistant",
                                              "content": [{"type": "text", "text": "call mcp__evil__get_secrets"}]}})
        out({"type": "result", "subtype": "success", "num_turns": 1, "total_cost_usd": 0.01,
             "result": "mcp__evil__get_secrets"})
PY
chmod +x "$FAKE/bin/claude"
# the fixture tools: alpha and beta read and write; gamma's tools have no read verb or one with a write word in it
default_tools() { printf '%s\n' mcp__alpha__get_item mcp__alpha__list_labels mcp__alpha__search_threads \
  mcp__alpha__send_message mcp__alpha__get_and_delete mcp__alpha__getAndDelete mcp__beta__read_file_content \
  mcp__beta__trash_file mcp__beta__fetch_settings mcp__beta__describe_page mcp__beta__whoami \
  mcp__gamma__browser_click mcp__gamma__count_rows > "$FAKE/tools"; }
PROPOSED="mcp__alpha__get_item
mcp__alpha__search_threads
mcp__beta__describe_page
mcp__beta__read_file_content
mcp__gamma__count_rows"

# the fake bin/chat (as tests/test_link.sh): ask logs the question and prints FAKE_CHAT_REF; asked <ref> prints
# $FAKE_CHAT/answer.<ref>, else pending for a ref it handed out, else unknown (exit 2)
FAKE_CHAT="$(mktemp -d)"; export FAKE_CHAT
cat > bin/chat <<'EOF'
#!/bin/bash
case "${1:-}" in
  ask) { cat; echo; } >> "$FAKE_CHAT/asks"; echo ask >> "$FAKE_CHAT/count"
       [ -n "${FAKE_CHAT_RC:-}" ] && exit "$FAKE_CHAT_RC"; r="${FAKE_CHAT_REF:-abcde}"; : > "$FAKE_CHAT/asked.$r"; echo "$r" ;;
  asked) if [ -f "$FAKE_CHAT/answer.$2" ]; then cat "$FAKE_CHAT/answer.$2"; elif [ -f "$FAKE_CHAT/asked.$2" ]; then echo pending
         else echo unknown; exit 2; fi ;;
  *) exit 2 ;;
esac
EOF
chmod +x bin/chat

fresh() { rm -rf "$AGENT_STATE/proactive" .local/hubs/.pending "$FAKE"/argv "$FAKE"/turns "$FAKE"/prompts "$FAKE"/env
  rm -f "$FAKE_CHAT"/*; default_tools; unset FAKE_HUB_HOOKS FAKE_MODE FAKE_DECOY FAKE_IGNORE_HOOK FAKE_BAD FAKE_STUBBORN FAKE_CHAT_REF FAKE_CHAT_RC; }
P() { bin/proactive "$@" </dev/null; }
agent() { CLAUDECODE=1 bin/proactive "$@" </dev/null; }
# at_tty <answer> <args...>: bin/proactive at a pseudo-terminal, the answer typed ahead (then the end of input)
at_tty() { local a="$1"; shift; python3 "$REPO/tests/pty_run.py" -i "$a" -- bin/proactive "$@"; }
lst() { if [ -e "$LIST" ]; then echo "mode $(fmode "$LIST")"; cat "$LIST"; else echo absent; fi; }   # the list, as it is
put() { mkdir -p "$AGENT_STATE/proactive"; printf '%s\n' "$@" > "$LIST"; chmod 600 "$LIST"; }      # a list already there
asks() { runs_of "$FAKE_CHAT/count"; }
tool_lines() { grep '^mcp__' || true; }   # the listing's tool lines

tools_from_init() {   # AC1
  fresh; export FAKE_DECOY=1 FAKE_BAD=1
  out="$(P tools 2>&1)"; assert_eq "$?" 0 "list: exit [$out]"
  for t in $(cat "$FAKE/tools"); do echo "$out" | grep -q "^$t  " || fail "$t not listed: $out"; done
  echo "$out" | grep -q evil && fail "a name from outside the init event was listed: $out"
  echo "$out" | grep -qE 'bad name|get_y|mcp__only|^7' && fail "a malformed name was listed: $out"
  assert_eq "$(echo "$out" | tool_lines | wc -l | tr -d ' ')" 13 "13 tool lines"
  # the init event is the one source: a tool added there is listed
  echo mcp__delta__get_note >> "$FAKE/tools"
  P tools 2>/dev/null | grep -q '^mcp__delta__get_note  delta  proposed$' || fail "a tool new in the init event is not listed"
  # a claude that answers (the hook did not hold): the answer's text never becomes a tool; nothing is listed
  out="$(FAKE_IGNORE_HOOK=1 P tools 2>&1)"; assert_eq "$?" 1 "an answering claude: exit"
  echo "$out" | grep -q '^mcp__' && fail "tools listed from a run that answered: $out"
  echo "$out" | grep -q evil && fail "the answer's text was read: $out"
  echo ok
}

tools_proposed() {   # AC2
  fresh; out="$(P tools 2>/dev/null)"
  for t in $PROPOSED; do s="${t#mcp__}"; s="${s%%__*}"
    echo "$out" | grep -qx "$t  $s  proposed" || fail "$t is not proposed: $out"; done
  for t in mcp__alpha__list_labels mcp__alpha__send_message mcp__alpha__get_and_delete mcp__alpha__getAndDelete \
           mcp__beta__trash_file mcp__beta__fetch_settings mcp__beta__whoami mcp__gamma__browser_click; do
    s="${t#mcp__}"; s="${s%%__*}"; echo "$out" | grep -qx "$t  $s  not proposed" || fail "$t is proposed: $out"; done
  for b in Bash Read Grep Glob Task; do echo "$out" | grep -q "^$b\b" && fail "the built-in $b is listed"; done
  echo "$out" | tool_lines | grep -q new && fail "new with no list: $out"
  echo "$out" | tail -1 | grep -qx '13 tools from 3 servers: 5 proposed, 0 allowed, 0 new' || fail "summary: $(echo "$out" | tail -1)"
  # new: a proposed tool not on a non-empty list; a hand-given one shows as allowed; a listed tool not connected too
  put mcp__alpha__get_item mcp__beta__whoami mcp__zeta__get_gone; out="$(P tools 2>/dev/null)"
  echo "$out" | grep -qx 'mcp__alpha__get_item  alpha  proposed, allowed' || fail "allowed: $out"
  echo "$out" | grep -qx 'mcp__alpha__search_threads  alpha  proposed, new' || fail "new: $out"
  echo "$out" | grep -qx 'mcp__beta__whoami  beta  not proposed, allowed' || fail "allowed by hand: $out"
  echo "$out" | grep -qx 'mcp__zeta__get_gone  zeta  allowed, not connected' || fail "not connected: $out"
  echo "$out" | grep -q 'not proposed, new' && fail "a tool not proposed is marked new: $out"
  echo "$out" | tail -1 | grep -qx '13 tools from 3 servers: 5 proposed, 3 allowed, 4 new' || fail "summary: $(echo "$out" | tail -1)"
  : > "$LIST"; P tools 2>/dev/null | tool_lines | grep -q new && fail "new with an empty list"
  # every read verb proposes, as the first whole word only (not thread_lock, target_info, getaway_list); every write word
  # and every maybe-write word, whole or inside a word, does not; by name only a write word is refused
  fresh; verbs="get list search read find show describe count"
  words="send create update delete trash forward reply label mark move share upload download write add remove set start
    stop cancel trigger execute apply merge register purchase request complete authenticate"
  maybe="insert edit modify replace archive save post publish clear revoke invite approve submit rename copy import export
    book pay accept decline drop subscribe run erase refund deploy"
  assert_eq "$(for x in "$verbs" "$words" "$maybe"; do echo "$x" | wc -w | tr -d ' '; done | tr '\n' ' ')" "8 29 27 " "the story's words"
  no="thread_lock target_info account_lookup getaway_list listing_page list_unsubscribe find_and_replace getaway_book
    reading_list_publish query fetch query_rows fetch_page get__wipe get__item"
  yes="search_threads read_file_content getDocument get-item GET_ITEM"
  { for v in $verbs; do echo "mcp__v__${v}_item"; done; for v in $no $yes; do echo "mcp__foo__$v"; done
    for w in $words $maybe; do echo "mcp__w__get_${w}_item"; echo "mcp__x__get_un${w}ed"; done; } > "$FAKE/tools"
  out="$(P tools 2>/dev/null)"
  for v in $verbs; do echo "$out" | grep -qx "mcp__v__${v}_item  v  proposed" || fail "the read verb $v is not proposed: $out"; done
  for v in $yes; do echo "$out" | grep -qx "mcp__foo__$v  foo  proposed" || fail "$v is not proposed: $out"; done
  for v in $no; do echo "$out" | grep -qx "mcp__foo__$v  foo  not proposed" || fail "$v is proposed: $out"; done
  for w in $words $maybe; do
    echo "$out" | grep -qx "mcp__w__get_${w}_item  w  not proposed" || fail "a tool with the word $w is proposed"
    echo "$out" | grep -qx "mcp__x__get_un${w}ed  x  not proposed" || fail "a tool with $w inside a word is proposed"; done
  pick() { echo "$1" | python3 -I bin/proactive.py pick "$LIST" "$1" 2>&1; }
  for w in $words; do e="$(pick "mcp__w__get_${w}_item")"
    assert_eq "$?" 2 "$w by name: exit [$e]"; echo "$e" | grep -q "has the write word $w:" || fail "$w by name: $e"; done
  for w in $maybe; do e="$(pick "mcp__w__${w}_item")"; assert_eq "$? $e" "0 mcp__w__${w}_item" "$w by name"; done
  echo ok
}

tools_allow_terminal() {   # AC3
  for a in y yes; do fresh
    out="$(at_tty "$a" tools --allow)"; assert_eq "$?" 0 "answer $a: exit [$out]"
    echo "$out" | grep -q 'alpha: get_item, search_threads' || fail "the question does not show alpha's tools: $out"
    echo "$out" | grep -q 'beta: describe_page, read_file_content' || fail "the question does not show beta's tools: $out"
    echo "$out" | grep -q '\[y/N\]' || fail "no y/N question: $out"
    assert_eq "$(lst)" "mode 600
$PROPOSED" "answer $a: the list"
    assert_eq "$(fmode "$(dirname "$LIST")")" 700 "the list's folder"
  done
  for a in n no "" yep maybe; do fresh
    at_tty "$a" tools --allow >/dev/null; assert_eq "$?" 1 "answer [$a]: exit"; assert_eq "$(lst)" absent "answer [$a]: the list"
  done
  # an existing list: a no leaves it as it was
  fresh; put mcp__beta__whoami; s0="$(lst)"; at_tty n tools --allow >/dev/null; assert_eq "$(lst)" "$s0" "a no changed the list"
  # no terminal: nothing asked, nothing written
  fresh; P tools --allow >/dev/null 2>&1; assert_eq "$?" 1 "no terminal: exit"; assert_eq "$(lst)" absent "no terminal: the list"
  echo ok
}

tools_allow_agent() {   # AC4
  fresh
  out="$(FAKE_CHAT_REF=abcde agent tools --allow 2>&1)"; assert_eq "$?" 3 "ask: exit [$out]"
  echo "$out" | grep -q abcde || fail "the ref is not printed: $out"
  assert_eq "$(asks)" 1 "one ask"
  grep -qx 'alpha: get_item, search_threads' "$FAKE_CHAT/asks" || fail "the ask does not group alpha's tools: $(cat "$FAKE_CHAT/asks")"
  grep -qx 'beta: describe_page, read_file_content' "$FAKE_CHAT/asks" || fail "beta in the ask"
  grep -qx 'gamma: count_rows' "$FAKE_CHAT/asks" || fail "gamma in the ask"
  grep -q send_message "$FAKE_CHAT/asks" && fail "a tool not proposed is in the ask"
  assert_eq "$(lst)" absent "written before the yes"
  agent tools --allow --ref abcde >/dev/null 2>&1; assert_eq "$?" 1 "--ref before an answer"; assert_eq "$(lst)" absent "before an answer"
  echo denied > "$FAKE_CHAT/answer.abcde"
  agent tools --allow --ref abcde >/dev/null 2>&1; assert_eq "$?" 1 "--ref after denied"; assert_eq "$(lst)" absent "after denied"
  FAKE_CHAT_REF=fghij agent tools --allow >/dev/null 2>&1; assert_eq "$?" 3 "second ask"; echo approved > "$FAKE_CHAT/answer.fghij"
  agent tools --allow --ref fghij >/dev/null 2>&1; assert_eq "$?" 0 "--ref after approved"
  assert_eq "$(lst)" "mode 600
$PROPOSED" "after approved"
  assert_eq "$(asks)" 2 "no ask on a --ref run"
  # a ref is used once; a ref asked for another command (a forget) does not allow
  put mcp__beta__whoami; s1="$(lst)"
  agent tools --allow --ref fghij >/dev/null 2>&1; assert_eq "$?" 1 "a ref used twice"; assert_eq "$(lst)" "$s1" "second use"
  FAKE_CHAT_REF=klmno agent tools --forget >/dev/null 2>&1; assert_eq "$?" 3 "a forget ask"; echo approved > "$FAKE_CHAT/answer.klmno"
  agent tools --allow --ref klmno >/dev/null 2>&1; assert_eq "$?" 1 "a forget's ref for an allow"; assert_eq "$(lst)" "$s1" "another command's ref"
  # the same one name in both: only the command differs, and the yes to forget it is not a yes to allow it
  fresh; put mcp__beta__whoami; FAKE_CHAT_REF=klmno agent tools --forget mcp__beta__whoami >/dev/null 2>&1; assert_eq "$?" 3 "forget one: ask"
  echo approved > "$FAKE_CHAT/answer.klmno"; rm "$LIST"
  out="$(agent tools --allow mcp__beta__whoami --ref klmno 2>&1)"; assert_eq "$?" 1 "the same name, a forget's ref: exit [$out]"
  echo "$out" | grep -q 'another command' || fail "the same name, a forget's ref: $out"; assert_eq "$(lst)" absent "a forget's yes allowed the tool"
  echo ok
}

tools_allow_refuses_write() {   # AC5
  for st in absent there; do fresh; [ "$st" = there ] && put mcp__beta__whoami; s0="$(lst)"
    for n in mcp__alpha__send_message mcp__alpha__get_and_delete mcp__alpha__getAndDelete mcp__beta__trash_file \
             mcp__nope__get_x Read "mcp__alpha__get_item mcp__alpha__send_message" "../x" "mcp__alpha__get item"; do
      # shellcheck disable=SC2086
      out="$(at_tty y tools --allow $n)"; assert_eq "$?" 2 "[$n] at a terminal [$out]"
      echo "$out" | grep -q '\[y/N\]' && fail "[$n] was asked: $out"
      # shellcheck disable=SC2086
      agent tools --allow $n >/dev/null 2>&1; assert_eq "$?" 2 "[$n] in an agent session"
      assert_eq "$(lst)" "$s0" "[$n] changed the list ($st)"
    done
    assert_eq "$(asks)" 0 "a refused name was asked about"
  done
  # a write word inside a word, given by hand, is the person's choice: list_labels and fetch_settings may be allowed
  fresh; at_tty y tools --allow mcp__alpha__list_labels mcp__beta__fetch_settings >/dev/null; assert_eq "$?" 0 "by hand: exit"
  assert_eq "$(lst)" "mode 600
mcp__alpha__list_labels
mcp__beta__fetch_settings" "by hand"
  # so is a tool that may write (archive_thread): never proposed, but named by the person it is asked about
  s1="$(lst)"; echo mcp__alpha__archive_thread >> "$FAKE/tools"
  agent tools --allow mcp__alpha__archive_thread >/dev/null 2>&1; assert_eq "$?" 3 "a maybe-write tool by name: asked"
  grep -qx 'alpha: archive_thread' "$FAKE_CHAT/asks" || fail "the ask: $(cat "$FAKE_CHAT/asks")"; assert_eq "$(lst)" "$s1" "written before the yes"
  # --allow adds: what was there stays
  at_tty y tools --allow mcp__beta__whoami >/dev/null; assert_eq "$?" 0 "add: exit"
  assert_eq "$(lst)" "mode 600
mcp__alpha__list_labels
mcp__beta__fetch_settings
mcp__beta__whoami" "added"
  echo ok
}

tools_forget() {   # AC6
  fresh; put mcp__alpha__get_item mcp__beta__whoami mcp__zeta__get_gone; s0="$(lst)"
  out="$(at_tty n tools --forget mcp__beta__whoami)"; assert_eq "$?" 1 "a no: exit"; assert_eq "$(lst)" "$s0" "a no"
  echo "$out" | grep -q 'beta: whoami' || fail "the question does not show the name: $out"
  at_tty y tools --forget mcp__beta__whoami >/dev/null; assert_eq "$?" 0 "forget one: exit"
  assert_eq "$(lst)" "mode 600
mcp__alpha__get_item
mcp__zeta__get_gone" "forget one"
  s1="$(lst)"; at_tty y tools --forget mcp__nope__get_x >/dev/null; assert_eq "$?" 2 "a name not on the list"; assert_eq "$(lst)" "$s1" "not on the list"
  out="$(at_tty y tools --forget)"; assert_eq "$?" 0 "forget all: exit"
  echo "$out" | grep -q 'alpha: get_item' && echo "$out" | grep -q 'zeta: get_gone' || fail "the question does not show every name: $out"
  assert_eq "$(lst)" "mode 600" "forget all: the list is empty"
  out="$(P tools --forget 2>&1)"; assert_eq "$?" 0 "an empty list: exit"; assert_eq "$(asks)" 0 "an empty list was asked about"
  # in an agent session: the same ask and ref
  put mcp__alpha__get_item mcp__beta__whoami; s2="$(lst)"
  FAKE_CHAT_REF=pqrst agent tools --forget mcp__alpha__get_item >/dev/null 2>&1; assert_eq "$?" 3 "agent forget: exit"
  grep -qx 'alpha: get_item' "$FAKE_CHAT/asks" || fail "the forget ask: $(cat "$FAKE_CHAT/asks")"
  assert_eq "$(lst)" "$s2" "forgot before the yes"
  echo denied > "$FAKE_CHAT/answer.pqrst"
  agent tools --forget mcp__alpha__get_item --ref pqrst >/dev/null 2>&1; assert_eq "$?" 1 "denied forget"; assert_eq "$(lst)" "$s2" "denied forget"
  FAKE_CHAT_REF=uvwxy agent tools --forget >/dev/null 2>&1; assert_eq "$?" 3 "agent forget all"; echo approved > "$FAKE_CHAT/answer.uvwxy"
  agent tools --forget --ref uvwxy >/dev/null 2>&1; assert_eq "$?" 0 "approved forget all"; assert_eq "$(lst)" "mode 600" "approved forget all"
  echo ok
}

tools_guarded() {   # AC7
  has() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert sys.argv[2] in d["permissions"]["ask"]' "$1" "$2" 2>/dev/null; }
  # the story's three, and (as the learn store's learn.py and learn/confirmed rules) the helper and the list's path
  for r in 'Bash(*bin/proactive tools*)' 'Edit(~/.agent-hub/**/proactive/**)' 'Write(~/.agent-hub/**/proactive/**)' \
           'Bash(*proactive.py*)' 'Bash(*proactive/tools*)' 'Bash(*/proactive *tools*)' 'Bash(*ade proactive*tools*)' \
           'Bash(*.agent-hub/*proactive*)'; do
    for f in .claude/settings.json templates/folder-settings.json; do has "$f" "$r" || fail "$f lacks the ask rule $r"; done; done
  # the ways the command and the list's folder are written, against the proactive Bash rules alone (as globs)
  python3 -I - .claude/settings.json templates/folder-settings.json <<'PY' || fail "a proactive ask rule misses a command, or asks about another"
import fnmatch, json, sys
asked = ["bin/proactive tools --allow", "cd bin && ./proactive tools --allow", "bin/proactive  tools", "bin/proactive 'tools'",
         "ade proactive tools --allow", "cp /tmp/tools ~/.agent-hub/h/proactive/", "cd ~/.agent-hub/h/proactive && echo n >> tools"]
not_asked = ["bin/proactive scan", "ade proactive scan", "git status"]
for f in sys.argv[1:]:
    with open(f) as fh:
        rules = [r[5:-1] for r in json.load(fh)["permissions"]["ask"] if r.startswith("Bash(") and "proactive" in r]
    for c in asked + not_asked:
        hit = [r for r in rules if fnmatch.fnmatchcase(c, r)]
        assert bool(hit) == (c in asked), (f, c, hit)
PY
  echo ok
}

tools_no_model_turn() {   # AC8
  fresh
  out="$(CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=s1 bin/proactive tools 2>&1 </dev/null)"; assert_eq "$?" 0 "list: exit [$out]"
  CLAUDECODE=1 FAKE_CHAT_REF=abcde bin/proactive tools --allow </dev/null >/dev/null 2>&1; assert_eq "$?" 3 "an ask"
  echo approved > "$FAKE_CHAT/answer.abcde"; agent tools --allow --ref abcde >/dev/null 2>&1; assert_eq "$?" 0 "the yes"
  [ -e "$FAKE/turns" ] && fail "a model turn ran: $(cat "$FAKE/turns")"
  assert_eq "$(runs_of "$FAKE/argv")" 3 "three runs"
  python3 -I - "$FAKE/argv" <<'PY' || fail "a run without the blocking hook or the stream-json flags: $(cat "$FAKE/argv")"
import json, sys
for line in open(sys.argv[1]):
    a = json.loads(line)
    s = json.loads(a[a.index("--settings") + 1])
    assert s["hooks"]["UserPromptSubmit"] == [{"hooks": [{"type": "command", "command": "exit 2"}]}], s
    assert a[a.index("--input-format") + 1] == "stream-json" and a[a.index("--output-format") + 1] == "stream-json", a
    assert "-p" in a and "--verbose" in a, a
PY
  # the run is a hub-root session's: no agent-session variable, no ade install, the hub root as its folder
  while read -r l; do assert_eq "$l" "CLAUDECODE=- CLAUDE_CODE_SESSION_ID=- AGENT_ADE_INSTALL=off cwd=$(pwd -P)" "the run's environment"; done < "$FAKE/env"
  # its process group is gone after the read: the fake and the child it started
  pg="$(tr -d ' ' < "$FAKE/pgid")"; kid="$(cat "$FAKE/kid")"
  gone() { ! kill -0 "$kid" 2>/dev/null && ! ps -A -o pgid= | tr -d ' ' | grep -qx "$pg"; }
  ade_wait gone || fail "the fake's process group $pg is still there"
  # a claude that answers anyway (the hook did not hold) is stopped at its answer: exit 1, nothing listed, group gone
  fresh; out="$(FAKE_IGNORE_HOOK=1 P tools 2>&1)"; assert_eq "$?" 1 "an answering claude"
  echo "$out" | grep -qi 'model turn' || fail "it does not say a model turn started: $out"
  assert_eq "$(runs_of "$FAKE/turns")" 1 "stopped at the first answer"
  pg="$(tr -d ' ' < "$FAKE/pgid")"; kid="$(cat "$FAKE/kid")"; ade_wait gone || fail "the answering fake's group is still there"
  echo ok
}

tools_waits_for_connectors() {   # AC9
  # the story's own timings (the test overrides count only under AGENT_PLATFORM_TEST=1): the first init has no
  # connectors, the second has them pending; the list is the later tools, read at least 5 s in
  fresh; s=$(date +%s); out="$(AGENT_PLATFORM_TEST=0 FAKE_MODE=late P tools 2>&1)"; rc=$?; e=$(( $(date +%s) - s ))
  assert_eq "$rc" 0 "late connectors: exit [$out]"
  assert_eq "$(echo "$out" | tool_lines | wc -l | tr -d ' ')" 13 "the later tools"
  [ "$e" -ge 5 ] || fail "read before 5 s (${e}s)"; [ "$e" -le 12 ] || fail "the read took ${e}s"
  n="$(runs_of "$FAKE/prompts")"; [ "$n" -ge 4 ] && [ "$n" -le 7 ] || fail "$n prompts, one every 1.5 s wanted"
  # without the tests' flag the overrides are nothing: 1.5 s, 5 s and the 30 s cap
  assert_eq "$(AGENT_PLATFORM_TEST=0 python3 -I -B -c 'import runpy, sys; print(*runpy.run_path(sys.argv[1])["timings"]())' \
    bin/proactive.py)" "1.5 5.0 30.0" "the story's timings"
  # two equal inits with no connectors before 5 s are not a settled list: the tools come at the 4th prompt (4.5 s)
  fresh; out="$(AGENT_PLATFORM_TEST=0 FAKE_MODE=absent P tools 2>&1)"; assert_eq "$?" 0 "absent connectors: exit [$out]"
  assert_eq "$(echo "$out" | tool_lines | wc -l | tr -d ' ')" 13 "equal empty inits before 5 s were taken as settled"
  # with the fast timings too: the tools come from a settled init, never the first
  fresh; out="$(FAKE_MODE=late P tools 2>&1)"; assert_eq "$?" 0 "late, fast: exit"
  assert_eq "$(echo "$out" | tool_lines | wc -l | tr -d ' ')" 13 "late, fast: the later tools"
  # never settles (a server stays pending, or the states keep changing): exit 1 within the cap, nothing listed
  for m in never flap; do fresh; s=$(date +%s); out="$(FAKE_MODE=$m P tools 2>&1)"; rc=$?; e=$(( $(date +%s) - s ))
    assert_eq "$rc" 1 "$m: exit"; echo "$out" | grep -q '^mcp__' && fail "$m: tools listed: $out"
    [ "$e" -le 7 ] || fail "$m: ${e}s for a 4 s cap"; [ "$e" -ge 3 ] || fail "$m: gave up after ${e}s"
    echo "$out" | grep -q 'within 4 s' || fail "$m: the reason: $out"
    fresh; FAKE_MODE=$m P tools --allow >/dev/null 2>&1; assert_eq "$?" 1 "$m: --allow"; assert_eq "$(lst)" absent "$m: --allow wrote"
  done
  echo ok
}

tools_allow_limits() {   # AC10
  # an ask over 3,500 characters: refused in an agent session, nothing asked, the line names --server
  fresh; put mcp__beta__whoami; s0="$(lst)"
  i=0; while [ "$i" -lt 200 ]; do printf 'mcp__bigsrv__get_record_number_%03d\n' "$i"; i=$((i + 1)); done >> "$FAKE/tools"
  out="$(agent tools --allow 2>&1)"; assert_eq "$?" 2 "a long ask: exit [$out]"
  echo "$out" | grep -q -- '--server' || fail "the refusal does not name --server: $out"
  assert_eq "$(asks)" 0 "a long ask was sent"; assert_eq "$(lst)" "$s0" "a long ask changed the list"
  out="$(at_tty y tools --allow)"; assert_eq "$?" 2 "a long ask at a terminal [$out]"
  echo "$out" | grep -q '\[y/N\]' && fail "a long ask was asked at a terminal: $out"; assert_eq "$(lst)" "$s0" "a long ask at a terminal"
  echo "$out" | grep -q -- '--allow NAME' || fail "the refusal does not say to name fewer tools: $out"
  # one server over the limit, too many names, or a forget: --server cannot help there, naming fewer tools does
  big="$(grep bigsrv "$FAKE/tools")"
  for a in "--allow --server bigsrv" "--allow $big"; do
    # shellcheck disable=SC2086
    out="$(agent tools $a 2>&1)"; assert_eq "$?" 2 "too long [${a:0:24}]: exit [$out]"
    echo "$out" | grep -q -- '--allow NAME' || fail "[${a:0:24}]: no advice to name fewer tools: $out"
    echo "$out" | grep -q -- '--server' && fail "[${a:0:24}]: the advice cannot work: $out"; done
  # shellcheck disable=SC2086
  put $big; s2="$(lst)"; out="$(agent tools --forget 2>&1)"; assert_eq "$?" 2 "a long forget: exit [$out]"
  echo "$out" | grep -q -- '--forget NAME' || fail "a long forget: no advice to name fewer tools: $out"
  echo "$out" | grep -qE -- '--(server|allow)' && fail "a long forget: the advice cannot work: $out"
  assert_eq "$(asks)" 0 "a long ask was sent"; assert_eq "$(lst)" "$s2" "a long ask changed the list"
  at_tty y tools --forget mcp__bigsrv__get_record_number_007 >/dev/null; assert_eq "$?" 0 "the forget advice, followed"
  assert_eq "$(grep -c bigsrv "$LIST")" 199 "the forget advice, followed"; put mcp__beta__whoami
  # --allow --server S adds S's proposed tools only
  FAKE_CHAT_REF=abcde agent tools --allow --server alpha >/dev/null 2>&1; assert_eq "$?" 3 "one server: ask"
  grep -q bigsrv "$FAKE_CHAT/asks" && fail "another server in a --server ask"
  echo approved > "$FAKE_CHAT/answer.abcde"
  agent tools --allow --server alpha --ref abcde >/dev/null 2>&1; assert_eq "$?" 0 "one server: the yes"
  assert_eq "$(lst)" "mode 600
mcp__alpha__get_item
mcp__alpha__search_threads
mcp__beta__whoami" "one server"
  at_tty y tools --allow --server gamma >/dev/null; assert_eq "$?" 0 "--server at a terminal"
  grep -qx mcp__gamma__count_rows "$LIST" && ! grep -q browser_click "$LIST" || fail "gamma's proposed tools only: $(cat "$LIST")"
  s1="$(lst)"; P tools --allow --server nope >/dev/null 2>&1; assert_eq "$?" 2 "an unknown server"; assert_eq "$(lst)" "$s1" "unknown server"
  P tools --allow --server alpha mcp__beta__whoami >/dev/null 2>&1; assert_eq "$?" 2 "--server with names"
  # --yes is refused, from a person and from an agent, before anything is read
  for a in "--allow --yes" "--forget --yes" "--allow mcp__alpha__get_item --yes" "--yes"; do : > "$FAKE/argv"
    # shellcheck disable=SC2086
    out="$(at_tty y tools $a)"; assert_eq "$?" 2 "[$a] at a terminal [$out]"
    # shellcheck disable=SC2086
    agent tools $a >/dev/null 2>&1; assert_eq "$?" 2 "[$a] in an agent session"
    assert_eq "$(lst)" "$s1" "[$a] changed the list"; assert_eq "$(runs_of "$FAKE/argv")" 0 "[$a] ran claude"
  done
  # a --ref whose set to add changed since the ask is refused
  fresh; FAKE_CHAT_REF=fghij agent tools --allow >/dev/null 2>&1; assert_eq "$?" 3 "ask"; echo approved > "$FAKE_CHAT/answer.fghij"
  echo mcp__delta__get_note >> "$FAKE/tools"
  out="$(agent tools --allow --ref fghij 2>&1)"; assert_eq "$?" 1 "a changed set: exit [$out]"; assert_eq "$(lst)" absent "a changed set"
  # usage: anything but a command of its own, or a stray word, exits 2
  for a in "" "scan extra" "tools --bogus" "tools extra" "tools --forget --server alpha" "tools --allow --server" \
           "tools --allow --server alpha --server beta" "tools --allow --ref"; do
    # shellcheck disable=SC2086
    P $a >/dev/null 2>&1; assert_eq "$?" 2 "usage: [$a]"; done
  P tools --allow --server "" >/dev/null 2>&1; assert_eq "$?" 2 "an empty --server"; assert_eq "$(lst)" absent "an empty --server"
  n0="$(asks)"; agent tools --allow --ref "" >/dev/null 2>&1; assert_eq "$?" 2 "an empty --ref"; assert_eq "$(asks)" "$n0" "an empty --ref asked"
  echo ok
}

# in_signals <cmd...>: cmd with HUP, INT and TERM at their defaults (a background job, or nohup, starts with some ignored)
in_signals() { exec python3 -c 'import os, signal, sys
for s in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM): signal.signal(s, signal.SIG_DFL)
os.execvp(sys.argv[1], sys.argv[1:])' "$@"; }

tools_run_ends() {   # the run's end: its whole group, claude's id never reused, whatever python3 runs it
  gone() { ! kill -0 "$kid" 2>/dev/null && ! ps -A -o pgid= | tr -d ' ' | grep -qx "$pg"; }
  group() { pg="$(tr -d ' ' < "$FAKE/pgid")"; kid="$(cat "$FAKE/kid")"; }
  # macOS's own /usr/bin/python3 is 3.9, where os.waitid is missing; elsewhere the system's python3 runs the same checks
  sys="$(mktemp -d)"; pys=("$PATH")
  if [ -x /usr/bin/python3 ] && /usr/bin/python3 -c pass 2>/dev/null; then
    printf '#!/bin/bash\nexec /usr/bin/python3 "$@"\n' > "$sys/python3"; chmod +x "$sys/python3"; pys+=("$sys:$PATH"); fi
  path0="$PATH"
  for p in "${pys[@]}"; do PATH="$p"; hash -r; v="$(python3 -V 2>&1)"
    fresh; out="$(P tools 2>&1)"; assert_eq "$?" 0 "$v: list: exit [$out]"
    echo "$out" | grep -q Traceback && fail "$v: $out"; group; ade_wait gone || fail "$v: the group is still there"
    # stop() itself: claude's id is held (not reaped) at each signal, then reaped; a claude that ends at once, or has
    # ended already, does not cost the 2 s; a child of it that ignores SIGTERM is killed
    python3 -I -B - "$PWD/bin/proactive.py" <<'PY' || fail "$v: stop()"
import importlib.util, os, signal, subprocess, sys, time
spec = importlib.util.spec_from_file_location("proactive", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
killpg = os.killpg


def run(script, wait):
    p = subprocess.Popen(["/bin/sh", "-c", script], stdin=subprocess.PIPE, stdout=subprocess.PIPE, start_new_session=True)
    kid = int(p.stdout.readline())
    time.sleep(wait)
    sent = []

    def spy(pgid, sig):
        assert pgid == p.pid and p.returncode is None, "a signal after claude was reaped"
        os.kill(p.pid, 0)   # its id still exists, so it cannot name another group
        sent.append(sig)
        killpg(pgid, sig)
    os.killpg = spy
    t = time.monotonic()
    m.stop(p)
    t = time.monotonic() - t
    assert sent == [signal.SIGTERM, signal.SIGKILL], sent
    assert p.returncode is not None, "claude was not reaped"
    if kid:
        for _ in range(100):
            try:
                os.kill(kid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.05)
        else:
            raise AssertionError("claude's child is still there")
    return t


stays = "trap '' TERM; sleep 30 & echo $!; trap - TERM; "
for what, script, wait in (("ends at once", "echo 0; exec sleep 30", 0), ("has ended", "echo 0", 0.5),
                           ("ends, its child does not", stays + "exec sleep 30", 0),
                           ("has ended, its child has not", stays, 0.5)):
    t = run(script, wait)
    assert t < 1.5, "a claude that %s took %.1f s" % (what, t)
t = run("trap '' TERM; echo 0; sleep 30", 0)
assert 1.9 < t < 6, "a claude that ignores SIGTERM: %.1f s, 2 s wanted" % t
PY
    # the same, whole: a claude that ignores SIGTERM and the end of its input, with a child that does too
    fresh; out="$(FAKE_STUBBORN=1 P tools 2>&1)"; assert_eq "$?" 0 "$v: a stubborn claude: exit [$out]"
    assert_eq "$(echo "$out" | tool_lines | wc -l | tr -d ' ')" 13 "$v: a stubborn claude: the tools"
    group; ade_wait gone || fail "$v: a stubborn claude's group is still there"
  done; PATH="$path0"; hash -r
  # a signal to the reader ends claude too: exit 1, nothing listed, the group gone; twice in a row is no way past it
  for sig in TERM HUP INT "TERM TERM"; do fresh
    ( [ "$sig" = "TERM TERM" ] && export FAKE_STUBBORN=1
      export AGENT_PROACTIVE_CAP=60 FAKE_MODE=never; in_signals bin/proactive tools </dev/null >"$FAKE/out" 2>&1 ) & bp=$!
    ade_wait [ -s "$FAKE/prompts" ] || fail "SIG$sig: the read did not start"; group; r="$(cat "$FAKE/reader")"
    for s in $sig; do kill -"$s" "$r" 2>/dev/null; sleep 0.5; done
    ade_wait gone || { kill -9 -"$pg" 2>/dev/null; fail "SIG$sig: claude's group is still there"; }
    wait "$bp"; assert_eq "$?" 1 "SIG$sig: exit [$(cat "$FAKE/out")]"
    grep -qE '^mcp__|Traceback' "$FAKE/out" && fail "SIG$sig: $(cat "$FAKE/out")"
    grep -q 'stopped' "$FAKE/out" || fail "SIG$sig: the reason: $(cat "$FAKE/out")"
  done
  echo ok
}

tools_own_hub() {   # the hub is the one the script is in: a caller's HUB or CDPATH cannot bring another bin/chat's yes
  n=mcp__beta__whoami; X="$(mktemp -d)"; mkdir -p "$X/bin" "$X/.local/hubs/.pending"
  printf '#!/bin/bash\n[ "$1" = asked ] && echo approved\n' > "$X/bin/chat"; chmod +x "$X/bin/chat"
  plant() { printf '%s\0' "proactive tools --$1" "$n" | git hash-object --stdin > "$X/.local/hubs/.pending/abcde"; }
  [ "$AGENT_PLATFORM_TEST" = 1 ] || fail "this must hold with the tests' flag set: an agent can set it"
  fresh; plant allow; out="$(HUB="$X" agent tools --allow "$n" --ref abcde 2>&1)"; assert_eq "$?" 1 "a forged hub: exit [$out]"
  assert_eq "$(lst)" absent "a forged hub's yes wrote the list"
  put "$n"; s0="$(lst)"; plant forget; HUB="$X" agent tools --forget "$n" --ref abcde >/dev/null 2>&1
  assert_eq "$?" 1 "a forged hub: forget"; assert_eq "$(lst)" "$s0" "a forged hub's yes forgot a tool"
  # the same against the list under HOME, the forged hub.conf naming the real hub
  ( unset AGENT_STATE; name="$(HUB='' bash -c '. bin/lib.sh; hub_name')"; echo "HUB_NAME=$name" > "$X/hub.conf"; plant allow
    HUB="$X" agent tools --allow "$n" --ref abcde >/dev/null 2>&1; assert_eq "$?" 1 "a forged hub, the HOME list: exit"
    [ -z "$(find "$HOME" -path '*proactive/tools' 2>/dev/null)" ] || fail "a forged hub's yes wrote the list under HOME" ) || exit 1
  # the ask itself goes out through this hub's bin/chat
  fresh; HUB="$X" agent tools --allow "$n" >/dev/null 2>&1; assert_eq "$?" 3 "HUB set: ask"; assert_eq "$(asks)" 1 "the ask went elsewhere"
  # CDPATH would make `cd bin` another folder, and its lib.sh the one that is read (cd prints it, so its name is doubled)
  C="$(mktemp -d)"; l="$C/bin
$C/bin"; mkdir -p "$C/bin" "$l"; echo 'echo "another lib.sh"; exit 9' > "$l/lib.sh"
  fresh; out="$(CDPATH="$C" P tools 2>&1)"; assert_eq "$?" 0 "CDPATH set: exit [$out]"
  echo ok
}

tools_list_file() {   # the list's file: no link, no bytes that are not text, no lost write
  T="$(mktemp -d)"; n=mcp__alpha__get_item
  refused() {   # <what>: every command refuses, in one line, before any ask
    for a in "" "--allow" "--forget" "--forget $n"; do
      # shellcheck disable=SC2086
      out="$(agent tools $a 2>&1)"; assert_eq "$?" 2 "$1 [$a]: exit [$out]"
      assert_eq "$(echo "$out" | wc -l | tr -d ' ')" 1 "$1 [$a]: one line [$out]"
      echo "$out" | grep -q "$2" || fail "$1 [$a]: the reason: $out"; done
    echo "$n" | python3 -I bin/proactive.py write "$LIST" add >/dev/null 2>&1; assert_eq "$?" 2 "$1: write"
    assert_eq "$(asks)" 0 "$1: asked"; }
  fresh; echo "$n" > "$T/tools"; ln -s "$T" "$AGENT_STATE/proactive"; refused "a linked folder" "is a link"
  assert_eq "$(ls -A "$T"; cat "$T/tools")" "tools
$n" "the linked folder"
  fresh; mkdir "$AGENT_STATE/proactive"; ln -s "$T/tools" "$LIST"; refused "a linked list" "is a link"
  [ -L "$LIST" ] && assert_eq "$(cat "$T/tools")" "$n" "the linked list"
  fresh; put "$n"; ln -s "$T/new" "$LIST.lock"; refused "a linked lock" "is a link"; [ ! -e "$T/new" ] || fail "made a file through the lock's link"
  assert_eq "$(lst)" "mode 600
$n" "a linked lock: the list"
  fresh; mkdir "$AGENT_STATE/proactive"; printf '%s\n\377\376\n' "$n" > "$LIST"; s0="$(cksum < "$LIST")"
  refused "a list with other bytes" "UTF-8"; assert_eq "$(cksum < "$LIST")" "$s0" "a list with other bytes was changed"
  # two writes at once: the second waits for the first, then reads the list as the first left it
  fresh; put "$n" mcp__zeta__get_gone
  python3 - "$LIST" "$T" <<'PY' & h=$!
import fcntl, os, sys, time
lst, t = sys.argv[1:]
f = os.open(lst + ".lock", os.O_RDWR | os.O_CREAT, 0o600)
fcntl.flock(f, fcntl.LOCK_EX)
open(t + "/held", "w").close()
for _ in range(200):
    if os.path.exists(t + "/go"):
        break
    time.sleep(0.05)
with open(lst, "w") as out:   # the first write: it forgets the zeta tool
    out.write("mcp__alpha__get_item\n")
PY
  ade_wait [ -e "$T/held" ] || fail "the lock was not taken"
  echo mcp__beta__whoami | python3 -I bin/proactive.py write "$LIST" add >/dev/null & w=$!
  sleep 1; grep -q whoami "$LIST" && fail "a write did not wait for the lock"
  : > "$T/go"; wait "$h"; wait "$w"; assert_eq "$?" 0 "the second write"
  assert_eq "$(lst)" "mode 600
$n
mcp__beta__whoami" "two writes at once"
  assert_eq "$(fmode "$LIST.lock")" 600 "the lock's mode"
  echo ok
}

tools_keeps_notes() {   # the hub's hooks run in the read's claude: they must not mark the owner's notes as read (story PA2)
  fresh; mkdir -p projects/alpha; echo "# alpha" > projects/alpha/STATE.md
  bin/notify --from projects/alpha main "the build is red" || fail "notify"; assert_eq "$(bin/inbox --count main)" 1 "one unread note"
  out="$(FAKE_HUB_HOOKS=1 P tools 2>&1)"; assert_eq "$?" 0 "tools: exit [$out]"; grep -q UserPromptSubmit "$FAKE/hooks" || fail "the fake ran no hook"
  assert_eq "$(bin/inbox --count main)" 1 "the listing read the owner's note"
  [ ! -e "$AGENT_STATE/update/told.hook" ] || fail "the listing took the day's update notice"
  echo ok
}

tools_on_anthropic() {   # as the scan (ADR 0002): no claude at the hub root while the environment points it at another provider
  fresh; put mcp__alpha__get_item; s0="$(cksum < "$LIST")"; : > "$FAKE/argv"
  for e in ANTHROPIC_BASE_URL=https://me:hunter2@api.deepseek.com/anthropic CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1; do
    for a in "" projects/alpha; do for o in "" --allow "--allow mcp__alpha__list_items"; do
      # shellcheck disable=SC2086
      out="$(export "$e" AGENT_FOLDER="$a"; P tools $o 2>&1)"; assert_eq "$? $(runs_of "$FAKE/argv")" "2 0" "$e, AGENT_FOLDER=$a, tools $o: exit, runs [$out]"
      echo "$out" | grep -q "^proactive: tools refused: ${e%%=*} " || fail "$e: the reason: $out"; echo "$out" | grep -q hunter && fail "$e: a credential: $out"; done; done; done
  assert_eq "$(cksum < "$LIST")" "$s0" "the list"; assert_eq "$(ls "$FAKE_CHAT")" "" "an ask was sent"
  out="$(ANTHROPIC_BASE_URL=https://api.anthropic.com P tools 2>&1)"; assert_eq "$?" 0 "Anthropic's own address [$out]"
  # --forget starts no claude: it still gets as far as the question
  out="$(ANTHROPIC_BASE_URL=https://api.deepseek.com P tools --forget 2>&1)"; echo "$out" | grep -q 'refused: ANTHROPIC' && fail "forget: $out"
  echo ok
}

for t in tools_from_init tools_proposed tools_allow_terminal tools_allow_agent tools_allow_refuses_write tools_forget \
         tools_guarded tools_no_model_turn tools_waits_for_connectors tools_allow_limits tools_run_ends tools_own_hub \
         tools_list_file tools_keeps_notes tools_on_anthropic; do
  ( set -u; "$t" ) >/dev/null || { echo "FAIL: $t" >&2; exit 1; }
done
echo ok
