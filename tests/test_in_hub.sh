#!/bin/bash
# Story H4: the suite passes inside a hub made by bin/init (bin/update runs it there, story U1), and the template-only
# checks that a hub skips still fail in the template when what they check is gone.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
W="$(mktemp -d)"
# run "<name>" <dir> <test file> [check ...]: in the background, output to $W/<name>
run() { local n="$1" d="$2" f="$3"; shift 3; (bash "$d/tests/$f" "$@" < /dev/null > "$W/$n" 2>&1; echo "$?" > "$W/$n.rc") & }
# the files whose README or model checks can run alone run only those; the others run whole
six() { local p="$1" d="$2"
  run "$p.ade_open" "$d" test_ade_open.sh readme_documents_the_ade_path
  run "$p.chat_send" "$d" test_chat_send.sh documented
  run "$p.providers" "$d" test_providers.sh meta_row_only_with_a_go readme_provider_section
  run "$p.keys" "$d" test_keys.sh; run "$p.keys_share" "$d" test_keys_share.sh; run "$p.limits" "$d" test_limits.sh; }

# a hub, as the owner makes one
H="$(mktemp -d)/hub"
bin/init --persona tech-lead --client "Acme Corp" --owner "Sam Lee" --dest "$H" > /dev/null 2>&1 || fail "bin/init"
[ -f "$H/hub.conf" ] || fail "the hub has no hub.conf"
# a template copy (no hub.conf) whose README lacks what the checks look for, with a model in the root settings
T="$(mktemp -d)/tpl"; mkdir -p "$T"; cp -R "$HUB/." "$T"; rm -f "$T/hub.conf"
grep -vF -e '## Deep work inside ADE' -e 'bin/chat send' -e 'bin/keys share' -e 'bin/keys set' \
  -e '## Providers behind Claude Code' "$HUB/README.md" > "$T/README.md"
python3 - "$T/.claude/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["model"] = "sonnet"; json.dump(d, open(p, "w"), indent=2)
PY
six hub "$H"; six tpl "$T"; wait

# AC1 six_files_pass_in_a_hub
for n in ade_open chat_send providers keys keys_share limits; do
  [ "$(cat "$W/hub.$n.rc")" = 0 ] && [ "$(tail -n 1 "$W/hub.$n")" = ok ] || fail "test_$n.sh fails in a hub: $(tail -n 3 "$W/hub.$n")"
done
# AC2 template_assertions_still_bite
want() { [ "$(cat "$W/tpl.$1.rc")" != 0 ] && grep -qF -- "$2" "$W/tpl.$1" || fail "test_$1.sh passes a template without [$2]: $(tail -n 3 "$W/tpl.$1")"; }
want ade_open "README has no 'Deep work inside ADE' section"
want chat_send "[bin/chat send] not in README.md"
want providers "README has no provider section"
want keys "[bin/keys set] not in README.md"
want keys_share "[bin/keys share] not in README.md"
want limits "the template itself names no model: got [sonnet] want [<none>]"
rm -rf "$W" "$(dirname "$H")" "$(dirname "$T")"
echo ok
