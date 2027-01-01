#!/usr/bin/env bash
# Continuity audit of the Claude Code plugin: what must hold when a session goes on in a new process, after
# many rounds of save and /clear, and beside another session of the folder.
# Every case states what a correct product does, so a red case is a defect of the product, not of the case.
# The hooks run as Claude Code runs them: save, then `ended` (SessionEnd clear), then `start` (SessionStart clear).
#   bash plugin/tests/continuity-audit.test.sh
#   PATH="/usr/bin:$PATH" bash plugin/tests/continuity-audit.test.sh              # under the system Python
#   PLUGIN_UNDER_TEST=/path/to/copy/of/plugin bash plugin/tests/continuity-audit.test.sh
set -uo pipefail
plugin_root="${PLUGIN_UNDER_TEST:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
HANDOFF="$plugin_root/scripts/handoff.py"
unset CLAUDE_CODE_ENTRYPOINT CLAUDE_PID CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID HATS_STATE_HOME HANDOFF_OFF
unset HANDOFF_TEST HANDOFF_PROCESS HANDOFF_TEST_PROC HANDOFF_TEST_BUDGET HANDOFF_TEST_PAUSE
export CLAUDE_CODE_SESSION_ATTENDED=1 PYTHONDONTWRITEBYTECODE=1
pass=0; fail=0; failures=""
work=$(mktemp -d "${TMPDIR:-/tmp}/continuity-audit-test.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) ||
  { echo "continuity audit: no temporary folder, nothing was run"; exit 1; }  # cd "" stays in the folder of the caller
trap 'rm -rf "${work:?}"' EXIT INT TERM

home="$work/run/home"
state="$work/run/state"
proj="$work/run/proj"
projects="$home/.claude/projects/-proj"
process_a="4242:Mon Nov  9 10:00:00 2026"
process_b="5151:Mon Nov  9 11:00:00 2026"
session_1="11111111-2222-4333-8444-000000000001"
session_2="11111111-2222-4333-8444-000000000002"
session_3="11111111-2222-4333-8444-000000000003"

ok()    { pass=$((pass+1)); }
bad()   { fail=$((fail+1)); failures="$failures
  $1: $2"; }
has()   { case "$3" in *"$2"*) ok ;; *) bad "$1" "expected «$2», got: ${3:0:500}" ;; esac; }
lacks() { case "$3" in *"$2"*) bad "$1" "unexpected «$2» in: ${3:0:500}" ;; *) ok ;; esac; }
same()  { if [ "$2" = "$3" ]; then ok; else bad "$1" "expected «$2», got «${3:0:500}»"; fi; }

reset() {
  rm -rf "${work:?}/run"
  mkdir -p "$home" "$state" "$proj/.claude" "$projects"
}
run() {  # run <process> <session> <arguments of handoff.py...> — stdin goes through
  local process="$1" session="$2"; shift 2
  env HOME="$home" TMPDIR="$work" HATS_STATE_HOME="$state" HANDOFF_TEST=1 HANDOFF_PROCESS="$process" \
    CLAUDE_CODE_SESSION_ID="$session" python3 -I "$HANDOFF" "$@" 2>&1
}
new_note() {  # new_note <process> <session> <slug> — the path of a new empty note, as the anchor skill makes it
  run "$1" "$2" new --cwd "$proj" --slug "$3"
}
write_note() { printf '# Note\n\n## NOW\n\n%s\n' "$2" >"$1"; }
save() {  # save <process> <session> <note> <topic>; a save that wrote no marker is a broken fixture
  local out
  out=$(run "$1" "$2" save --cwd "$proj" --note "$3" --topic "$4")
  case "$out" in "marker: "*) ;; *) bad "fixture: save of $4" "$out" ;; esac
}
clear_window() {  # clear_window <process> <session that ends> <session that starts> — prints the output of `start`
  printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","cwd":"%s","hook_event_name":"SessionEnd","reason":"clear"}' \
    "$2" "$projects" "$2" "$proj" | run "$1" "$2" ended
  printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","cwd":"%s","hook_event_name":"SessionStart","source":"clear"}' \
    "$3" "$projects" "$3" "$proj" | run "$1" "$3" start
}
startup() {  # startup <process> <session> — a new session opened in the folder
  printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}' \
    "$2" "$projects" "$2" "$proj" | run "$1" "$2" start
}
field() {  # field <user|model> — that text of a hook's output on stdin, or what is wrong with the output
  python3 -I -c 'import json, sys
raw = sys.stdin.read()
try:
    data = json.loads(raw) if raw.strip() else {}
    text = data.get("systemMessage") if sys.argv[1] == "user" else data.get("hookSpecificOutput", {}).get("additionalContext")
    print(text or "", end="")
except Exception as error:
    print("BAD OUTPUT %s: %s" % (type(error).__name__, raw[:300]), end="")' "$1"
}
journal() {  # journal <session> — its transcript: one request typed by the user and the answer
  python3 -I -c 'import datetime, json, sys
at = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=1)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
session = sys.argv[1]
entries = [
    {"type": "user", "uuid": "u1", "parentUuid": None, "timestamp": at, "sessionId": session, "promptSource": "typed",
     "message": {"role": "user", "content": "the request of the user"}},
    {"type": "assistant", "uuid": "a1", "parentUuid": "u1", "timestamp": at, "sessionId": session,
     "message": {"role": "assistant", "model": "m", "content": [{"type": "text", "text": "the answer"}]}},
]
print("\n".join(json.dumps(entry) for entry in entries))' "$1" >"$projects/$1.jsonl"
}
wait_next_second() {  # saved_at holds whole seconds; two saves of a person are never within one
  local began; began=$(date +%s)
  while [ "$(date +%s)" = "$began" ]; do sleep 0.05; done
}

# --- T-01 (SC-13, SC-19, CF-01): the session that saved goes on in a new process (claude --resume), then /clear
reset; journal "$session_1"
note=$(new_note "$process_a" "$session_1" resumed); write_note "$note" "BODY-OF-RESUMED"
save "$process_a" "$session_1" "$note" "resumed task"
out=$(clear_window "$process_a" "$session_1" "$session_2")
has "T-01 control: /clear in the process that saved gives the note" "> BODY-OF-RESUMED" "$(printf '%s' "$out" | field model)"
reset; journal "$session_1"
note=$(new_note "$process_a" "$session_1" resumed); write_note "$note" "BODY-OF-RESUMED"
save "$process_a" "$session_1" "$note" "resumed task"
out=$(clear_window "$process_b" "$session_1" "$session_2")
model=$(printf '%s' "$out" | field model); user=$(printf '%s' "$out" | field user)
case "$model|$user" in
  *"> BODY-OF-RESUMED"*"|"*|*"|"*"$note"*) ok ;;
  *) bad "T-01: session resumed in a new process, /clear: the note is given, or the line to the person names its path" \
    "no note for the model (model text: «${model:0:200}»), no path «${note}» in the line to the person: «${user}»" ;;
esac

# --- the same defect, case by case: nothing is given by itself, and the line names the save of the session that ended
marker_of() { printf '%s/handoff/%s' "$home/.claude/state" "$1"; }
marker_a="4242-Mon-Nov-9-10-00-00-2026"
marker_b="5151-Mon-Nov-9-11-00-00-2026"
plain="Hats handoff: no anchor saved in this Claude process"
log_last() {  # log_last <field...> — these fields of the last line of runs.log
  python3 -I -c 'import json, sys
entry = json.loads(open(sys.argv[1], encoding="utf-8").read().splitlines()[-1])
print(" ".join(str(entry.get(name)) for name in sys.argv[2:]))' "$(marker_of runs.log)" "$@" 2>&1
}
end_session() {  # end_session <process> <session> — SessionEnd of /clear alone
  printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","cwd":"%s","hook_event_name":"SessionEnd","reason":"clear"}' \
    "$2" "$projects" "$2" "$proj" | run "$1" "$2" ended
}
start_session() {  # start_session <process> <session> — SessionStart after /clear alone
  printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","cwd":"%s","hook_event_name":"SessionStart","source":"clear"}' \
    "$2" "$projects" "$2" "$proj" | run "$1" "$2" start
}
saved_in() {  # saved_in <process> — S1 saved BODY-OF-RESUMED there; sets note
  reset; journal "$session_1"
  note=$(new_note "$1" "$session_1" resumed); write_note "$note" "BODY-OF-RESUMED"
  save "$1" "$session_1" "$note" "resumed task"
}
get_field() { python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8"))[sys.argv[2]])' "$@"; }
set_field() {  # set_field <file> <field> <JSON value>
  python3 -I -c 'import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
data[sys.argv[2]] = json.loads(sys.argv[3])
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(data, f)' "$@"
}
ago() { python3 -I -c 'import datetime, sys
at = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=int(sys.argv[1]))
print(at.strftime("\"%Y-%m-%dT%H:%M:%SZ\""))' "$1"; }
named() {  # named <label> <output> <topic> <marker> <note> [words about who has it]
  same "$1: nothing for the model" "" "$(printf '%s' "$2" | field model)"
  same "$1: the person reads the topic, the time and the path" \
    "$plain; the cleared session has anchor \"$3\", saved in another one at $(get_field "$(marker_of "$4.json")" saved_at)${6:-} — to go on from it, ask Claude to read $5" \
    "$(printf '%s' "$2" | field user)"
  same "$1: runs.log" "no-own-marker True" "$(log_last outcome named)"
}
none_named() {  # none_named <label> <output>
  same "$1: nothing for the model" "" "$(printf '%s' "$2" | field model)"
  same "$1: the line of before" "$plain" "$(printf '%s' "$2" | field user)"
  same "$1: runs.log" "no-own-marker None" "$(log_last outcome named)"
}

saved_in "$process_a"; named "resumed" "$(clear_window "$process_b" "$session_1" "$session_2")" "resumed task" "$marker_a" "$note"
same "resumed: nothing is recorded as handed over" no "$([ -e "$(marker_of "$marker_a.handed")" ] && echo yes || echo no)"
same "resumed: the record of the end is gone once it is read" no "$([ -e "$(marker_of "$marker_b.ended")" ] && echo yes || echo no)"
none_named "resumed: a later session whose end was not recorded is not told of it" \
  "$(start_session "$process_b" "$session_3")"
none_named "resumed: the next session saved nothing" "$(clear_window "$process_b" "$session_2" "$session_3")"
has "resumed: the process that saved still gives it at its own /clear" "> BODY-OF-RESUMED" \
  "$(clear_window "$process_a" "$session_1" "$session_3")"
named "resumed after the note was given" "$(clear_window "$process_b" "$session_1" "$session_2")" "resumed task" "$marker_a" "$note" \
  " and already given to session $session_3"

# the newest save of the session, whichever file name comes first
for newest in "$process_a" "3131:Mon Nov  9 09:00:00 2026"; do
  if [ "$newest" = "$process_a" ]; then older="3131:Mon Nov  9 09:00:00 2026"; newest_marker="$marker_a"
  else older="$process_a"; newest_marker="3131-Mon-Nov-9-09-00-00-2026"; fi
  saved_in "$older"; wait_next_second
  second=$(new_note "$newest" "$session_1" newer); write_note "$second" "BODY-OF-NEWEST"; save "$newest" "$session_1" "$second" "newer task"
  named "two saves, the newest in ${newest%%:*}" "$(clear_window "$process_b" "$session_1" "$session_2")" "newer task" "$newest_marker" "$second"
done

# never the note of another session
saved_in "$process_a"; none_named "another session ended in the new process" "$(clear_window "$process_b" "$session_3" "$session_2")"
end_session "$process_b" "$session_3"
same "another session ended: no record is written" no "$([ -e "$(marker_of "$marker_b.ended")" ] && echo yes || echo no)"
saved_in "$process_a"; end_session "$process_b" "$session_1"; end_session "$process_b" "$session_2"
none_named "S1 ended, then S2 that saved nothing" "$(start_session "$process_b" "$session_3")"

# a process with a marker of its own goes by that one, also when it cannot be read
saved_in "$process_a"
own=$(new_note "$process_b" "$session_1" own); write_note "$own" "BODY-OF-OWN"; save "$process_b" "$session_1" "$own" "own task"
out=$(clear_window "$process_b" "$session_1" "$session_2")
has "own marker: its note is given" "> BODY-OF-OWN" "$(printf '%s' "$out" | field model)"
lacks "own marker: the other save is not named" "$note" "$out"
saved_in "$process_a"; end_session "$process_b" "$session_1"; printf 'not json' >"$(marker_of "$marker_b.json")"
none_named "own marker, damaged" "$(start_session "$process_b" "$session_2")"

# without a good record of this /clear nothing says which session ended
saved_in "$process_a"; none_named "no record of the end" "$(start_session "$process_b" "$session_2")"
for record in 'not json' '{"session":["x"],"at":"2026-11-09T10:00:00Z"}' "{\"session\":\"$session_1\",\"at\":5}" '[]'; do
  saved_in "$process_a"; printf '%s' "$record" >"$(marker_of "$marker_b.ended")"
  none_named "a damaged record «${record}»" "$(start_session "$process_b" "$session_2")"
done
saved_in "$process_a"; end_session "$process_b" "$session_1"; set_field "$(marker_of "$marker_b.ended")" at "$(ago 3)"
none_named "the record of an earlier /clear" "$(start_session "$process_b" "$session_2")"

# a path is named only when a note may have it and it is there
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" note '"/etc/hosts"'
none_named "the marker names a file that cannot be a note" "$(clear_window "$process_b" "$session_1" "$session_2")"
saved_in "$process_a"; rm "$note"; none_named "the note is gone" "$(clear_window "$process_b" "$session_1" "$session_2")"
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" saved_at '"garbage"'
none_named "the save time cannot be read" "$(clear_window "$process_b" "$session_1" "$session_2")"
saved_in "$process_a"
same "a session without a person: nothing is printed" "" \
  "$(CLAUDE_CODE_SESSION_ATTENDED=0 clear_window "$process_b" "$session_1" "$session_2")"

# --- two sessions of one folder, each in its own process: nobody gets the note of the other
reset
note_a=$(new_note "$process_a" "$session_1" task); write_note "$note_a" "BODY-OF-A"
note_b=$(new_note "$process_b" "$session_2" task); write_note "$note_b" "BODY-OF-B"
if [ "$note_a" != "$note_b" ] && [ -f "$note_a" ] && [ -f "$note_b" ]; then ok
else bad "two sessions, one slug: two different notes" "«${note_a}» and «${note_b}»"; fi
save "$process_a" "$session_1" "$note_a" "task A"
save "$process_b" "$session_2" "$note_b" "task B"
out=$(clear_window "$process_a" "$session_1" "$session_3")
has "two sessions: A gets its own note" "> BODY-OF-A" "$out"
lacks "two sessions: A does not get the note of B" "BODY-OF-B" "$out"
out=$(clear_window "$process_b" "$session_2" "11111111-2222-4333-8444-000000000004")
has "two sessions: B gets its own note" "> BODY-OF-B" "$out"
lacks "two sessions: B does not get the note of A" "BODY-OF-A" "$out"
reset
note_a=$(new_note "$process_a" "$session_1" task); write_note "$note_a" "BODY-OF-A"
save "$process_a" "$session_1" "$note_a" "task A"
out=$(clear_window "$process_b" "$session_2" "$session_3")
lacks "two sessions, only A saved: /clear in B does not give the note of A" "BODY-OF-A" "$out"
has "two sessions, only A saved: A still gets its note afterwards" "> BODY-OF-A" "$(clear_window "$process_a" "$session_1" "$session_3")"

# --- save, /clear, again and again in one process: each time the newest note, and only once
session_of() { printf '22222222-2222-4333-8444-%012d' "$1"; }
marks_of() { python3 -I -c 'import re, sys; print(" ".join(re.findall(r"ROUND-\d+-END", sys.stdin.read())))'; }
rounds() {  # rounds <number> <new|same> — a new note each round, or one note rewritten
  local number="$1" kind="$2" k note out name="$1 round(s), $2 note"
  reset
  [ "$kind" = same ] && note=$(new_note "$process_a" "$(session_of 0)" one)
  for k in $(seq 1 "$number"); do
    if [ "$kind" = new ]; then note=$(new_note "$process_a" "$(session_of $((k-1)))" "task-$k"); else wait_next_second; fi
    write_note "$note" "ROUND-$k-END"
    save "$process_a" "$(session_of $((k-1)))" "$note" "round $k"
    out=$(clear_window "$process_a" "$(session_of $((k-1)))" "$(session_of "$k")" | field model)
    same "$name: /clear $k gives the newest note, once" "ROUND-$k-END" "$(printf '%s' "$out" | marks_of)"
  done
  out=$(clear_window "$process_a" "$(session_of "$number")" "$(session_of $((number+1)))")
  same "$name: one more /clear without a save gives no note again" "" "$(printf '%s' "$out" | marks_of)"
}
for number in 1 3 5 10; do rounds "$number" new; rounds "$number" same; done

# --- T-10 (SC-17), the Claude side: the list a new session of the folder gets
reset
note=$(new_note "$process_a" "$session_1" closed); write_note "$note" "BODY-OF-CLOSED"
save "$process_a" "$session_1" "$note" "closed task"
out=$(startup "$process_b" "$session_2"); model=$(printf '%s' "$out" | field model); user=$(printf '%s' "$out" | field user)
has "T-10, new Claude session: the person sees the topic" "closed task" "$user"
has "T-10, new Claude session: the model gets the topic" "closed task" "$model"
has "T-10, new Claude session: the model gets the path" "$note" "$model"
has "T-10, new Claude session: only the person picks a note" "Continue a note only if the user picks it" "$model"
lacks "T-10, new Claude session: the body of the note is not given" "BODY-OF-CLOSED" "$out"

total=$((pass+fail))
echo "continuity audit: $pass/$total passed, $fail failed"
if [ "$fail" -gt 0 ]; then printf '%s\n' "$failures"; exit 1; fi
