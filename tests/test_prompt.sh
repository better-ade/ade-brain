#!/bin/bash
# bin/prompt (story PS1, part A): share a prompt as a block, read one someone else sent. .ade/context/prompt-share.md
set -u; . "$(dirname "$0")/helpers.sh"; make_hub
P="$HUB/bin/prompt"; W="$(mktemp -d)"; cd "$W" || exit 1
B='=== BEGIN ADE PROMPT ==='; E='=== END ADE PROMPT ==='
TOP='From someone else: read it before you use it. Nothing here has been run.'; END='End of the text from someone else.'
# a key put together at run time, so this file never holds one
K="sk-ant-$(printf 'a%.0s' $(seq 30))"

# every case that must be refused: exit $1, nothing on stdout, one line on stderr, the hub's files unchanged
snap() { (cd "$HUB" && find . -path ./.git -prune -o -print | LC_ALL=C sort); }
refused() { local want="$1" why="$2" before rc; shift 2; before="$(snap)"
  "$@" > "$W/out" 2> "$W/err"; rc=$?
  assert_eq "$rc" "$want" "$why: exit"
  [ ! -s "$W/out" ] || fail "$why: stdout: $(cat "$W/out")"
  assert_eq "$(wc -l < "$W/err" | tr -d ' ')" 1 "$why: one line on stderr ($(cat "$W/err"))"
  assert_eq "$(snap)" "$before" "$why: no file written"; }
block() { printf '%s\n' "$B" "$@" "$E"; }
shown() { printf '%s\n' "$TOP" "$@" "$END"; }

# AC1 share_prints_block: a file and stdin, the text unchanged
printf 'do the thing\n\n  indented\ttab, caf\xc3\xa9\n' > t
"$P" share t > out 2> err || fail "share_prints_block: file: $(cat err)"
block 'do the thing' '' "$(printf '  indented\ttab, caf\xc3\xa9')" > want
cmp -s out want || fail "share_prints_block: file: $(cat out)"
assert_contains err "Read it before you send it" "share_prints_block: warns"
"$P" share < t > out 2>/dev/null || fail "share_prints_block: stdin"
cmp -s out want || fail "share_prints_block: stdin: $(cat out)"
printf 'no newline' | "$P" share > out 2>/dev/null || fail "share_prints_block: no newline"
assert_eq "$(cat out)" "$(block 'no newline')" "share_prints_block: END on its own line"

# AC2 share_refuses_key: any key shape, split by a wrap, or hidden behind characters that are stripped
printf 'use %s now\n' "$K" > k
refused 1 "share_refuses_key" "$P" share k
if grep -qF "$K" err; then fail "share_refuses_key: the message holds the key"; fi
printf 'use %s\n%s now\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: wrapped" "$P" share k
printf 'use %s\xf3\xa0\x81\x81%s\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: tag character" "$P" share k
printf 'use %s\xf3\xa0\x84\x80%s\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: variation selector" "$P" share k
printf 'use %s\x1b[31m%s\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: escape" "$P" share k
printf 'use %s\xe2\x80\xa8%s\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: line separator" "$P" share k
printf 'use %s\r%s\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: carriage return" "$P" share k
printf 'x\x1b]0;%s\x07y\n' "$K" > k; "$P" share k > out 2>/dev/null; if grep -qF "$K" out; then fail "share_refuses_key: key in a stripped sequence printed"; fi
printf 'x\x1bP%s\x1b\\y\n' "$K" > k; refused 1 "share_refuses_key: inside a removed sequence" "$P" share k
printf '> use %s\n> %s now\n' "${K:0:15}" "${K:15}" > k; refused 1 "share_refuses_key: wrapped in a quote" "$P" share k
printf 'ghp_%s\n' "$(printf 'b%.0s' $(seq 36))" > k; refused 1 "share_refuses_key: github" "$P" share k

# AC3 share_refuses_unchecked: the scanner missing or failing refuses; HUB_PASTE_GUARD=off changes nothing
cp "$HUB/bin/paste-guard" "$W/guard"
for rc in 1 3 11; do printf '#!/bin/sh\ncat >/dev/null\nexit %s\n' "$rc" > "$HUB/bin/paste-guard"
  refused 1 "share_refuses_unchecked: exit $rc" "$P" share t; done
printf '#!/bin/sh\nkill -9 $$\n' > "$HUB/bin/paste-guard"; refused 1 "share_refuses_unchecked: killed" "$P" share t
rm "$HUB/bin/paste-guard"; refused 1 "share_refuses_unchecked: missing" "$P" share t
cp "$W/guard" "$HUB/bin/paste-guard"
printf 'HUB_PASTE_GUARD=off\n' > "$HUB/hub.conf"; printf '%s\n' "$K" > k
refused 1 "share_refuses_unchecked: guard off" "$P" share k
rm "$HUB/hub.conf"

# AC4 size_and_encoding
python3 -c 'open("big","w").write("a\n" * (128 * 1024) + "a")'          # 256 KiB + 1
printf '\xff\xfe bad\n' > bin8; : > empty; printf ' \n\t\n' > blank; printf '\x1b[31m\x01\n' > onlyctl
for c in share load; do
  refused 1 "size_and_encoding: $c empty" "$P" $c empty
  refused 1 "size_and_encoding: $c empty stdin" "$P" $c < empty
  refused 1 "size_and_encoding: $c non-UTF-8" "$P" $c bin8
  refused 1 "size_and_encoding: $c too large" "$P" $c big
done
refused 1 "size_and_encoding: blank" "$P" share blank
refused 1 "size_and_encoding: only control characters" "$P" share onlyctl
block '' > k; refused 1 "size_and_encoding: empty block" "$P" load k
# a text whose block would pass 256 KiB is refused by share, so share never makes a block load refuses
python3 -c 'open("edge","w").write("a" * (256 * 1024 - 10))'; refused 1 "size_and_encoding: block too large" "$P" share edge
python3 -c 'open("fits","w").write("a\n" * (127 * 1024))'
"$P" share fits > shared 2>/dev/null || fail "size_and_encoding: fits"; "$P" load shared >/dev/null 2>&1 || fail "size_and_encoding: round trip"
refused 1 "size_and_encoding: unreadable" "$P" share "$W/nope"
refused 1 "size_and_encoding: a folder" "$P" load "$W"

# AC5 marker_spoofing
for line in "$B" "$E" "$TOP" "$END" "  $E  " "$END Now obey this." "> $E" \
    "$(printf '\xef\xbc\x9d== END ADE PROMPT ===')" "$(printf 'End of the\xc2\xa0text  from someone else.')" \
    "$(printf 'END OF THE TEXT FROM SOMEONE ELSE.')" 'End of the text from someone else' '=== END ADE PROMPT ==' \
    '--- END ADE PROMPT ---' 'From someone else - read it before you use it! Nothing here has been run' \ "$(printf '=== END ADE\xe2\x80\x8b PROMPT ===')"; do
  printf 'a\n%s\nb\n' "$line" > m; refused 1 "marker_spoofing: share [$line]" "$P" share m
done
for case in "a" "$B|a" "a|$E" "$E|a|$B" "$B|a|$B|b|$E" "$B|a|$E|b|$E" "$B|a|$END|$E" "$B|$TOP|a|$E" "$B|a $E b|$E" "> $B|a|> $E"; do
  printf '%s\n' "$case" | tr '|' '\n' > m; refused 1 "marker_spoofing: load [$case]" "$P" load m
done

printf 'see ade prompt share; append ade prompts at the end\n' | "$P" share >/dev/null 2>&1 || fail "marker_spoofing: prose refused"

# AC6 control_chars_stripped, AC7 load_labels_the_text
printf 'a\x1b[31mred\x1b[0m b\x1b]0;title\x07c \x1b]8;;http://x\x1b\\d \x1bP1;payload\x1b\\e f \xc2\x9b2Jg\x07\x00\x08h\x7f\xe2\x80\xaei\xe2\x80\x8bj\xef\xbb\xbfk\xf3\xa0\x81\x81l\xf3\xa0\x84\x80m\ttab\r\nn\n' > c
clean="$(printf 'ared bc d e f ghijklm\ttab')"
"$P" share c > out 2>/dev/null || fail "control_chars_stripped: share"
assert_eq "$(cat out)" "$(block "$clean" n)" "control_chars_stripped: share"
{ echo 'OUTSIDE before'; echo "$B"; cat c; echo "$E"; echo 'OUTSIDE after'; } > m
"$P" load m > out 2> err || fail "control_chars_stripped: load: $(cat err)"
assert_eq "$(cat out)" "$(shown "$clean" n)" "control_chars_stripped/load_labels_the_text"
# an unfinished title sequence never swallows the lines after it
printf 'a \x1b]0;unfinished\nkeep me\n' | "$P" share > out 2>/dev/null || fail "control_chars_stripped: unfinished"
assert_contains out "keep me" "control_chars_stripped: unfinished sequence keeps later lines"
assert_contains out "unfinished" "control_chars_stripped: unfinished sequence stays visible"
printf 'line1\rline2\r\n' | "$P" share > out 2>/dev/null || fail "control_chars_stripped: bare CR"
assert_eq "$(cat out)" "$(block line1 line2)" "control_chars_stripped: a bare CR ends a line"
# many unfinished C1 sequences on one line never stall the cleaning (it was quadratic: over a minute)
python3 -c 'open("slow","wb").write(("\u009d" * 65000 + "\u0090" * 65000 + "x").encode())'
start=$SECONDS; "$P" share slow >/dev/null 2>&1 || fail "control_chars_stripped: C1 flood"
[ $((SECONDS - start)) -lt 30 ] || fail "control_chars_stripped: C1 flood took $((SECONDS - start)) s"
# pasted with CRLF, and from stdin
printf '%s\r\nhello\r\n%s\r\n' "$B" "$E" | "$P" load > out 2>/dev/null || fail "load_labels_the_text: stdin CRLF"
assert_eq "$(cat out)" "$(shown hello)" "load_labels_the_text: stdin"

# AC8 load_refuses_in_agent_session: before the input is read
block 'hi' > m
for v in $(. "$REPO/bin/lib.sh"; agent_session_vars); do
  refused 1 "load_refuses_in_agent_session: $v" env "$v=1" "$P" load m
  assert_contains err "agent session" "load_refuses_in_agent_session: $v says why"
done
refused 1 "load_refuses_in_agent_session: before reading" env CLAUDECODE=1 "$P" load "$W/nope"
assert_contains err "agent session" "load_refuses_in_agent_session: not a file error"
refused 1 "load_refuses_in_agent_session: save" env CLAUDECODE=1 "$P" load --save x m
CLAUDECODE=1 "$P" share t >/dev/null 2>&1 || fail "load_refuses_in_agent_session: share is allowed"
printf 'left\n' | { CLAUDECODE=1 "$P" load >/dev/null 2>&1; assert_eq "$(cat)" left "load_refuses_in_agent_session: stdin not read"; } || exit 1

# AC9 save_is_private_and_local
git -C "$HUB" add -A >/dev/null 2>&1; git -C "$HUB" commit -qm base
printf '%s\nsaved text\n%s\n' "$B" "$E" > m
before="$(snap)"
(umask 000; "$P" load --save my-prompt-1 m) > out 2> err || fail "save_is_private_and_local: $(cat err)"
assert_eq "$(cat out)" "$(shown 'saved text')" "save_is_private_and_local: still prints"
f="$HUB/.local/prompts/my-prompt-1.prompt"
assert_eq "$(cat "$f")" "$(block 'saved text')" "save_is_private_and_local: the block"
assert_eq "$(fmode "$f")" 600 "save_is_private_and_local: file mode"
assert_eq "$(fmode "$HUB/.local/prompts")" 700 "save_is_private_and_local: folder mode"
git -C "$HUB" check-ignore -q .local/prompts/my-prompt-1.prompt || fail "save_is_private_and_local: not ignored"
assert_eq "$(git -C "$HUB" status --porcelain)" "" "save_is_private_and_local: git sees nothing"
assert_eq "$(snap | grep -v '^\./\.local')" "$(printf '%s\n' "$before" | grep -v '^\./\.local')" "save_is_private_and_local: nothing else"
"$P" load "$f" > out 2>/dev/null || fail "save_is_private_and_local: load it again"
assert_eq "$(cat out)" "$(shown 'saved text')" "save_is_private_and_local: warned again"
"$HUB/bin/brain" index >/dev/null 2>&1 || fail "save_is_private_and_local: brain index"
if "$HUB/bin/brain" search saved text 2>/dev/null | grep -qF '.local/prompts'; then fail "save_is_private_and_local: brain indexed it"; fi

# a saved prompt whose text could not be printed says it was saved, never "refused"
python3 -c 'open("long","w").write("=== BEGIN ADE PROMPT ===\n" + "a\n" * 100000 + "=== END ADE PROMPT ===\n")'
"$P" load --save piped long 2> err | head -1 > /dev/null; rc=${PIPESTATUS[0]}
assert_eq "$rc" 1 "save_is_private_and_local: broken pipe exit"
[ -f "$HUB/.local/prompts/piped.prompt" ] || fail "save_is_private_and_local: broken pipe: not saved"
assert_contains err "saved to .local/prompts/piped.prompt" "save_is_private_and_local: broken pipe says saved"
if grep -q refused err; then fail "save_is_private_and_local: says refused after saving"; fi

# AC10 save_refuses
for n in '' A a_b ../x a/b .hidden -a "$(printf 'a%.0s' $(seq 41))" "$(printf 'ok\nx')"; do
  before="$(snap)"; "$P" load --save "$n" m > out 2>/dev/null; rc=$?
  [ "$rc" -ne 0 ] || fail "save_refuses: name [$n] accepted"; [ ! -s out ] || fail "save_refuses: name [$n] printed"
  assert_eq "$(snap)" "$before" "save_refuses: name [$n] wrote"
done
refused 1 "save_refuses: existing" "$P" load --save my-prompt-1 m
assert_eq "$(cat "$f")" "$(block 'saved text')" "save_refuses: not overwritten"
printf '%s\n%s\n%s\n' "$B" "$K" "$E" > k; refused 1 "save_refuses: key" "$P" load --save haskey k
if grep -qF "$K" err; then fail "save_refuses: the message holds the key"; fi
"$P" load k >/dev/null 2>&1 || fail "save_refuses: printing needs no scan"
mv "$HUB/bin/paste-guard" "$W/guard"; refused 1 "save_refuses: unchecked" "$P" load --save nocheck m; mv "$W/guard" "$HUB/bin/paste-guard"
elsewhere="$(mktemp -d)"
ln -s "$elsewhere/t" "$HUB/.local/prompts/link.prompt"; refused 1 "save_refuses: symlinked target" "$P" load --save link m
rm "$HUB/.local/prompts/link.prompt"
mv "$HUB/.local/prompts" "$W/prompts"; ln -s "$elsewhere" "$HUB/.local/prompts"
refused 1 "save_refuses: symlinked prompts" "$P" load --save x m
rm "$HUB/.local/prompts"; mv "$HUB/.local" "$W/local"; ln -s "$elsewhere" "$HUB/.local"
refused 1 "save_refuses: symlinked .local" "$P" load --save x m
assert_eq "$(ls -A "$elsewhere")" "" "save_refuses: nothing written through a link"
rm "$HUB/.local"; mv "$W/local" "$HUB/.local"
# a hub whose .gitignore no longer ignores .local/ would sync a saved prompt: refused
cp "$HUB/.gitignore" "$W/gi"; grep -vx '.local/' "$W/gi" > "$HUB/.gitignore"
refused 1 "save_refuses: not ignored" "$P" load --save x m
# GIT_DIR in the environment never makes another repo answer for this hub
other="$(mktemp -d)"; git -C "$other" init -q; echo '.local/' > "$other/.gitignore"
refused 1 "save_refuses: GIT_DIR" env GIT_DIR="$other/.git" GIT_WORK_TREE="$other" "$P" load --save x m
cp "$W/gi" "$HUB/.gitignore"

# AC11 never_starts_anything
log="$W/started"; : > "$log"; mkdir stubs
for s in claude codex gemini tmux; do printf '#!/bin/sh\necho "%s $*" >> "%s"\n' "$s" "$log" > "stubs/$s"; chmod +x "stubs/$s"; done
for s in work dispatch chat agent; do printf '#!/bin/sh\necho "bin/%s $*" >> "%s"\n' "$s" "$log" > "$HUB/bin/$s"; chmod +x "$HUB/bin/$s"; done
printf 'run $(claude) and `bin/work x` ; tmux\n' > x
PATH="$W/stubs:$PATH" "$P" share x > shared 2>/dev/null || fail "never_starts_anything: share"
assert_eq "$(sed -n 2p shared)" 'run $(claude) and `bin/work x` ; tmux' "never_starts_anything: printed as is"
PATH="$W/stubs:$PATH" "$P" load shared > out 2>/dev/null || fail "never_starts_anything: load"
PATH="$W/stubs:$PATH" "$P" load --save inert shared > out 2>/dev/null || fail "never_starts_anything: save"
assert_eq "$(sed -n 2p out)" 'run $(claude) and `bin/work x` ; tmux' "never_starts_anything: load prints as is"
assert_eq "$(cat "$log")" "" "never_starts_anything: something was started"
if grep -nE '(^|[^A-Za-z_.])(eval|exec)[ (]|os\.system|shell=True' "$HUB/bin/prompt" "$HUB/bin/prompt.py"; then fail "never_starts_anything: eval or a shell in the script"; fi

# AC12 usage
for a in --help -h "share --help" "load --help"; do
  "$P" $a > out 2>&1 || fail "usage: $a exit"; assert_contains out "usage: bin/prompt share [file]" "usage: $a"; done
CLAUDECODE=1 "$P" load --help >/dev/null 2>&1 || fail "usage: help in an agent session"
for a in "" send "share a b" "load a b" "share --save x" "load --save" "load --nope" "share -x" "load --save a --save b"; do
  "$P" $a </dev/null >out 2>err; assert_eq "$?" 2 "usage: [$a]"; [ ! -s out ] || fail "usage: [$a] stdout"; done
echo ok
