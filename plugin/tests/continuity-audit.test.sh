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
work=$(mktemp -d "${TMPDIR:-/tmp}/continuity-audit-test.XXXXXX"); work=$(cd "$work" && pwd -P)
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
  add_save "$2" "$out"
}
add_save() {  # add_save <session> <output> [command] — the call of a save and its output, at the end of the journal
  python3 -I -c 'import datetime, json, sys, uuid
path, session, output = sys.argv[1:4]
save = "sh \"/plugin/scripts/py.sh\" \"/plugin/scripts/handoff.py\" save --note \"n\" --topic \"t\""
command = sys.argv[4] if len(sys.argv) > 4 else save
at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
call, answer, tool = str(uuid.uuid4()), str(uuid.uuid4()), "toolu_" + uuid.uuid4().hex
try:
    with open(path, encoding="utf-8") as f:
        ids = [json.loads(line)["uuid"] for line in f]
except FileNotFoundError:
    ids = []
entries = [
    {"type": "assistant", "uuid": call, "parentUuid": ids[-1] if ids else None, "timestamp": at, "sessionId": session,
     "message": {"role": "assistant", "model": "m",
                 "content": [{"type": "tool_use", "id": tool, "name": "Bash", "input": {"command": command}}]}},
    {"type": "user", "uuid": answer, "parentUuid": call, "timestamp": at, "sessionId": session,
     "toolUseResult": {"stdout": output, "stderr": ""},
     "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": tool, "content": output}]}},
]
with open(path, "a", encoding="utf-8") as f:
    f.write("".join(json.dumps(entry) + "\n" for entry in entries))' "$projects/$1.jsonl" "$1" "$2" "${@:3}"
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

# --- the same defect, case by case: whose note it is says the record of SessionEnd, and the note is given once
marker_of() { printf '%s/handoff/%s' "$home/.claude/state" "$1"; }
marker_a="4242-Mon-Nov-9-10-00-00-2026"
marker_b="5151-Mon-Nov-9-11-00-00-2026"
session_4="11111111-2222-4333-8444-000000000004"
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
held_back() {  # held_back <label> <output> <reason> <outcome> — nothing for the model; the person reads the reason and the path
  same "$1: nothing for the model" "" "$(printf '%s' "$2" | field model)"
  same "$1: the person reads the reason and the path" \
    "Hats handoff: anchor \"resumed task\" not given — $3: $note" "$(printf '%s' "$2" | field user)"
  same "$1: runs.log" "$4" "$(log_last outcome)"
}
no_path() {  # no_path <label> <output> <reason> <outcome> — nothing for the model; the person reads the reason and no path
  same "$1: nothing for the model" "" "$(printf '%s' "$2" | field model)"
  same "$1: the person reads the reason, no path" "Hats handoff: anchor \"resumed task\" not given — $3" "$(printf '%s' "$2" | field user)"
  same "$1: runs.log" "$4" "$(log_last outcome)"
}
none_saved() {  # none_saved <label> <output> — no note, and no path: nothing says for certain which note it would be
  same "$1: no note" "" "$(printf '%s' "$2" | field model)"
  same "$1: the line to the person" "Hats handoff: no anchor saved in this Claude process" "$(printf '%s' "$2" | field user)"
}

saved_in "$process_a"; out=$(clear_window "$process_b" "$session_1" "$session_2"); model=$(printf '%s' "$out" | field model)
has "resumed: the note is given" "> BODY-OF-RESUMED" "$model"
has "resumed: the first line says that another process saved it" " in another Claude process: $note" "$(printf '%s\n' "$model" | head -1)"
lacks "resumed: nothing says that this process saved it" "this same Claude process" "$model"
has "resumed: the person sees the note it goes on from" "continuing anchor \"resumed task\" — $note" "$(printf '%s' "$out" | field user)"
same "resumed: runs.log joins it with the save" "gave-note new same True $session_1" "$(log_last outcome receiver ended continued from_session)"
has "resumed: the hook fired twice for the same session, given again" "> BODY-OF-RESUMED" "$(start_session "$process_b" "$session_2")"
out=$(clear_window "$process_b" "$session_2" "$session_3")
same "resumed: a second /clear does not give the note again" "" "$(printf '%s' "$out" | field model)"
same "resumed: a second /clear says who has it" "Hats handoff: anchor \"resumed task\" was already given to session $session_2" \
  "$(printf '%s' "$out" | field user)"
out=$(clear_window "$process_b" "$session_1" "$session_4")
same "resumed: S1 opened once more and cleared, the note is not given again" "" "$(printf '%s' "$out" | field model)"

# S1 saves again in the new process: its own marker wins over the newer one of the old process
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" saved_at "$(ago -1)"
own=$(new_note "$process_b" "$session_1" own); write_note "$own" "BODY-OF-OWN"; save "$process_b" "$session_1" "$own" "own task"
out=$(clear_window "$process_b" "$session_1" "$session_2")
has "own marker: it wins" "> BODY-OF-OWN" "$out"
lacks "own marker: the other note is not given" "BODY-OF-RESUMED" "$out"
has "own marker: the words of before" "by this same Claude process" "$out"
for broken in "gone" "damaged"; do
  saved_in "$process_a"
  own=$(new_note "$process_b" "$session_1" own); write_note "$own" "BODY-OF-OWN"; save "$process_b" "$session_1" "$own" "own task"
  if [ "$broken" = gone ]; then rm "$own"; else printf 'not json' >"$(marker_of "$marker_b.json")"; fi
  lacks "own marker, $broken: the older note of the other process does not take its place" "BODY-OF-RESUMED" \
    "$(clear_window "$process_b" "$session_1" "$session_2")"
done

# the process that saved still runs: the same session is open twice, and the note stays for the /clear of that process
sleep 300 & live_pid=$!
trap 'kill "$live_pid" 2>/dev/null; rm -rf "${work:?}"' EXIT INT TERM
live_start=$(TZ=UTC LC_ALL=C ps -o lstart= -p "$live_pid" | xargs)
process_live="$live_pid:$live_start"
saved_in "$process_live"; out=$(clear_window "$process_b" "$session_1" "$session_2")
held_back "saver runs" "$out" "the Claude process that saved it is still running" saver-running
has "saver runs: its own /clear gives the note" "> BODY-OF-RESUMED" "$(clear_window "$process_live" "$session_1" "$session_3")"
saved_in "$process_live"; mkdir -p "$work/run/bin"; printf '#!/bin/sh\nexit 2\n' >"$work/run/bin/ps"; chmod +x "$work/run/bin/ps"
out=$(PATH="$work/run/bin:$PATH" clear_window "$process_b" "$session_1" "$session_2")
held_back "saver not checked" "$out" "could not check whether the Claude process that saved it is still running" saver-unchecked

# the number of the closed process went to another program, or to the new Claude process itself
saved_in "$live_pid:Mon Nov  9 10:00:00 2026"
has "pid reused by a live program: given" "> BODY-OF-RESUMED" "$(clear_window "$process_b" "$session_1" "$session_2")"
saved_in "$process_a"
has "pid reused by the new Claude process: given" "> BODY-OF-RESUMED" \
  "$(clear_window "4242:Mon Nov  9 11:00:00 2026" "$session_1" "$session_2")"
kill "$live_pid" 2>/dev/null; wait "$live_pid" 2>/dev/null

# S1 saved in two processes, both closed: the newest save, whichever file name comes first, and never the older one after it
for newest in "$process_a" "3131:Mon Nov  9 09:00:00 2026"; do
  if [ "$newest" = "$process_a" ]; then older="3131:Mon Nov  9 09:00:00 2026"; else older="$process_a"; fi
  saved_in "$older"; wait_next_second
  second=$(new_note "$newest" "$session_1" newer); write_note "$second" "BODY-OF-NEWEST"; save "$newest" "$session_1" "$second" "newer task"
  out=$(clear_window "$process_b" "$session_1" "$session_2")
  has "two saves of S1, the newest in ${newest%%:*}: it is given" "> BODY-OF-NEWEST" "$out"
  lacks "two saves of S1, the newest in ${newest%%:*}: the older one is not" "BODY-OF-RESUMED" "$out"
  lacks "two saves of S1, the newest in ${newest%%:*}: the older one is not given later" "BODY-OF-RESUMED" \
    "$(clear_window "$process_b" "$session_1" "$session_3")"
done

# S1 saved again after the note on disk: the older note is not given, whatever became of the marker of the newer save
newer="its session saved a newer anchor after it"
unsure="could not check whether its session saved a newer anchor after it"
saved_twice() {  # saved_twice — S1 saved BODY-OF-RESUMED in A, then BODY-OF-NEWER in B; sets second
  saved_in "$process_a"; wait_next_second
  second=$(new_note "$process_b" "$session_1" newer); write_note "$second" "BODY-OF-NEWER"; save "$process_b" "$session_1" "$second" "newer task"
}
process_c="6161:Mon Nov  9 12:00:00 2026"
process_d="7171:Mon Nov  9 13:00:00 2026"
saved_twice; has "superseded, control: the newer note is given" "> BODY-OF-NEWER" "$(clear_window "$process_b" "$session_1" "$session_2")"
third=$(new_note "$process_b" "$session_2" third); write_note "$third" "BODY-OF-THIRD"; save "$process_b" "$session_2" "$third" "third task"
held_back "superseded: the marker of the newer save was overwritten" "$(clear_window "$process_d" "$session_1" "$session_3")" "$newer" superseded
saved_twice; save "$process_c" "$session_4" "$second" "newer task"
same "superseded: fixture, the save of a third process removed the marker" no "$([ -e "$(marker_of "$marker_b.json")" ] && echo yes || echo no)"
held_back "superseded: the marker of the newer save was removed" "$(clear_window "$process_d" "$session_1" "$session_2")" "$newer" superseded
for damaged in 'not json' '' '{"session":5}'; do
  saved_twice; printf '%s' "$damaged" >"$(marker_of "$marker_b.json")"
  held_back "superseded: the marker of the newer save is «${damaged}»" "$(clear_window "$process_d" "$session_1" "$session_2")" "$newer" superseded
done
saved_twice; mv "$(marker_of "$marker_b.json")" "$work/run/marker-away"
held_back "superseded: the process of the newer save itself goes on" "$(clear_window "$process_b" "$session_1" "$session_2")" "$newer" superseded

# what the journal does not say for certain keeps the note back too; a save that failed is not a newer one
saved_in "$process_a"; mv "$projects/$session_1.jsonl" "$work/run/journal-away"
held_back "no journal" "$(clear_window "$process_b" "$session_1" "$session_2")" "$unsure" newest-unchecked
saved_in "$process_a"; journal "$session_1"
held_back "a journal without a save" "$(clear_window "$process_b" "$session_1" "$session_2")" "$unsure" newest-unchecked
saved_in "$process_a"; add_save "$session_1" ""
held_back "a later save without an output" "$(clear_window "$process_b" "$session_1" "$session_2")" "$unsure" newest-unchecked
saved_in "$process_a"; printf '{"message":{"content":[{"type":"tool_use","input":{"command":"/handoff.py save' >>"$projects/$session_1.jsonl"
held_back "a later save in a line cut short" "$(clear_window "$process_b" "$session_1" "$session_2")" "$unsure" newest-unchecked
for failed in "handoff: no Claude process above this command — marker not written" "handoff: could not read the note /n.md"; do
  saved_in "$process_a"; add_save "$session_1" "$failed"
  has "a later save that failed («${failed:9:20}»): the note is given" "> BODY-OF-RESUMED" "$(clear_window "$process_b" "$session_1" "$session_2")"
done
saved_in "$process_a"; add_save "$session_1" "marker: /elsewhere.json" "grep -h marker: /plugin/scripts/handoff.py"
has "a command that names the script and prints such a line is not a save" "> BODY-OF-RESUMED" "$(clear_window "$process_b" "$session_1" "$session_2")"

for place in toolUseResult message; do
  saved_in "$process_a"
  python3 -I -c 'import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    entries = [json.loads(line) for line in f]
if sys.argv[2] == "message":
    entries[-1]["toolUseResult"] = "no output here"
else:
    entries[-1]["message"]["content"][0]["content"] = [{"type": "text", "text": "a preview"}]
with open(sys.argv[1], "w", encoding="utf-8") as f:
    f.write("".join(json.dumps(entry) + "\n" for entry in entries))' "$projects/$session_1.jsonl" "$place"
  has "the output of the save stands only in ${place}: the note is given" "> BODY-OF-RESUMED" \
    "$(clear_window "$process_b" "$session_1" "$session_2")"
done

# S1 open in B and in C, /clear in both at once: C waits for the lock that B holds, and one of them gets the note
readers() {  # readers <pid> — how many notes name this process as a reader
  python3 -I -c 'import glob, json, sys
files = [json.load(open(path, encoding="utf-8")) for path in glob.glob(sys.argv[1] + "/*.json")]
print(sum(reader["pid"] == int(sys.argv[2]) for data in files for reader in data["readers"]))' "$(marker_of taken)" "$1"
}
read_note_in() {  # read_note_in <process> <session> — the hook of Read, on the note
  printf '{"session_id":"%s","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"Read","tool_input":{"file_path":"%s"}}' \
    "$2" "$proj" "$note" | run "$1" "$2" took >/dev/null
}
at_once() {  # at_once — sets out_b and out_c; B holds the lock until C waits for it
  local waited=0 pid_b pid_c
  mkdir -p "$work/run/signal"
  end_session "$process_b" "$session_1"; end_session "$process_c" "$session_1"
  export HANDOFF_TEST_TAKEN_SIGNAL="$work/run/signal" HANDOFF_TEST_TAKEN_HOLD="$work/run/go"
  start_session "$process_b" "$session_2" >"$work/run/out-b" & pid_b=$!
  until ls "$work/run/signal" | grep -q locked || [ "$waited" -ge 100 ]; do sleep 0.02; waited=$((waited+1)); done
  start_session "$process_c" "$session_3" >"$work/run/out-c" & pid_c=$!
  waited=0
  until ls "$work/run/signal" | grep -q waiting || [ "$waited" -ge 100 ]; do sleep 0.02; waited=$((waited+1)); done
  : >"$work/run/go"
  wait "$pid_b" "$pid_c"
  unset HANDOFF_TEST_TAKEN_SIGNAL HANDOFF_TEST_TAKEN_HOLD
  out_b=$(cat "$work/run/out-b"); out_c=$(cat "$work/run/out-c")
}
sleep 300 & live_pid=$!  # a closed process is taken off the readers by any hand-over, so C has to run
process_c="$live_pid:$(TZ=UTC LC_ALL=C ps -o lstart= -p "$live_pid" | xargs)"
saved_in "$process_a"; read_note_in "$process_c" "$session_1"
same "cleared at once, control: C reads the note" 1 "$(readers "$live_pid")"
at_once
same "cleared at once: the second is no longer a reader" 0 "$(readers "$live_pid")"
kill "$live_pid" 2>/dev/null; wait "$live_pid" 2>/dev/null
has "cleared at once: the first gets the note" "> BODY-OF-RESUMED" "$(printf '%s' "$out_b" | field model)"
same "cleared at once: nothing for the model of the second" "" "$(printf '%s' "$out_c" | field model)"
same "cleared at once: the second reads who has it" "Hats handoff: anchor \"resumed task\" was already given to session $session_2" \
  "$(printf '%s' "$out_c" | field user)"
saved_in "$process_a"; mkdir -p "$(marker_of "$marker_a.handed")"
held_back "the hand-over cannot be recorded" "$(clear_window "$process_b" "$session_1" "$session_2")" \
  "could not record which session gets it" hand-over-unrecorded

# the note did not reach the output of the first hook: the hand-over is taken back, and the next /clear can give it
saved_in "$process_a"; end_session "$process_b" "$session_1"
printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","cwd":"%s","hook_event_name":"SessionStart","source":"clear"}' \
  "$session_2" "$projects" "$session_2" "$proj" >"$work/run/input"
env HOME="$home" TMPDIR="$work" HATS_STATE_HOME="$state" HANDOFF_TEST=1 HANDOFF_PROCESS="$process_b" python3 -I -c 'import os, subprocess, sys
read_end, write_end = os.pipe()
os.set_blocking(write_end, False)
try:
    while True:
        os.write(write_end, b"x")
except BlockingIOError:
    os.set_blocking(write_end, True)
with open(sys.argv[2], "rb") as f:
    subprocess.run(["python3", "-I", sys.argv[1], "start"], stdin=f, stdout=write_end, timeout=20)' "$HANDOFF" "$work/run/input"
same "not printed: runs.log" not-printed "$(log_last outcome)"
has "not printed: the note is still there to give" "> BODY-OF-RESUMED" "$(clear_window "$process_c" "$session_1" "$session_3")"

# a process whose /clear keeps the note back is no longer a reader of it
saved_in "$process_a"; read_note_in "$process_b" "$session_1"
same "held back, control: B reads the note" 1 "$(readers 5151)"
journal "$session_1"; clear_window "$process_b" "$session_1" "$session_2" >/dev/null
same "held back: B is no longer a reader" 0 "$(readers 5151)"

# the hook fires again for the session that has the note, and meanwhile A ended a branch of S1 with work of its own
saved_in "$process_a"; has "fired again, control: given" "> BODY-OF-RESUMED" "$(clear_window "$process_b" "$session_1" "$session_2")"
python3 -I -c 'import datetime, json, sys
at = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=5)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
with open(sys.argv[1], encoding="utf-8") as f:
    text = f.read()
entry = {"type": "user", "uuid": "u9", "parentUuid": json.loads(text.splitlines()[-1])["uuid"], "timestamp": at,
         "promptSource": "typed", "origin": {"kind": "human"}, "message": {"role": "user", "content": "work of the branch"}}
with open(sys.argv[2], "w", encoding="utf-8") as f:
    f.write(text + json.dumps(entry) + "\n")' "$projects/$session_1.jsonl" "$projects/$session_4.jsonl"
end_session "$process_a" "$session_4"
out=$(start_session "$process_b" "$session_2")
has "fired again: given again" "> BODY-OF-RESUMED" "$out"
lacks "fired again: the work of the branch in A is not told as the work of this session" "work of the branch" "$out"

# the words about the process are changed in their own place, not in a topic that holds the same words
saved_in "$process_a"
stamp=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["saved_at"])' "$(marker_of "$marker_a.json")")
set_field "$(marker_of "$marker_a.json")" topic "\"$stamp by this same Claude process\""
first=$(clear_window "$process_b" "$session_1" "$session_2" | field model | head -1)
same "a topic with the same words" \
  "[handoff] This session continues the note \"$stamp by this same Claude process\", saved $stamp in another Claude process: $note" "$first"

# without a good record of the end nothing says which session went on here
saved_in "$process_a"; none_saved "no record of the end" "$(start_session "$process_b" "$session_2")"
for record in 'not json' '{"session":["x"],"at":"2026-11-09T10:00:00Z"}' "{\"session\":\"$session_1\",\"at\":5}" '[]'; do
  saved_in "$process_a"; printf '%s' "$record" >"$(marker_of "$marker_b.ended")"
  none_saved "a damaged record «${record}»" "$(start_session "$process_b" "$session_2")"
done
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" saved_at "$(ago 10)"
end_session "$process_b" "$session_1"; set_field "$(marker_of "$marker_b.ended")" at "$(ago 3)"
none_saved "the record of an earlier /clear" "$(start_session "$process_b" "$session_2")"
saved_in "$process_a"; end_session "$process_b" "$session_1"; set_field "$(marker_of "$marker_b.ended")" at "$(ago 1)"
no_path "a record older than the save" "$(start_session "$process_b" "$session_2")" \
  "its save time is later than the time when /clear ended its session" saved-after-end
saved_in "$process_a"; end_session "$process_b" "$session_1"; end_session "$process_b" "$session_2"
set_field "$(marker_of "$marker_b.ended")" before "[{\"session\":\"$session_1\",\"at\":$(ago 1)}]"
none_saved "another session ended, S1 before it and before its save" "$(start_session "$process_b" "$session_3")"
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" note '"/etc/hosts"'
no_path "the marker names a file that cannot be a note" "$(clear_window "$process_b" "$session_1" "$session_2")" \
  "its path is not one that a note may have" note-not-allowed
saved_in "$process_a"; end_session "$process_b" "$session_1"
none_saved "a record of the new session itself" "$(start_session "$process_b" "$session_1")"
saved_in "$process_a"; end_session "$process_b" "$session_1"
none_saved "the new session has no id: the giving could not be recorded" "$(start_session "$process_b" "")"
saved_in "$process_a"; end_session "$process_b" "$session_1"
out=$(printf '{"session_id":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"clear"}' "$session_2" "$proj" |
  env HOME="$home" TMPDIR="$work" HATS_STATE_HOME="$state" HANDOFF_TEST=1 HANDOFF_PROCESS="$process_b" python3 -I -B -c 'import sys
sys.path.insert(0, sys.argv[1])
import handoff, handoff_fresh
def broken(*args):
    raise KeyError("x")
handoff_fresh.find_continued_save = broken
sys.exit(handoff.main(["start"]))' "$plugin_root/scripts" 2>&1)
none_saved "the check raised" "$out"
same "the check raised: runs.log" "no-own-marker error KeyError" "$(log_last outcome fresh fresh_error)"

# another session of the new process ended: S1's note is not for it
saved_in "$process_a"; none_saved "another session ended in the new process" "$(clear_window "$process_b" "$session_3" "$session_2")"
saved_in "$process_a"; end_session "$process_b" "$session_1"; end_session "$process_b" "$session_2"
held_back "/clear twice before the note was given" "$(start_session "$process_b" "$session_3")" \
  "/clear ran again before the plugin gave it back to the first cleared session" cleared-again

# the checks of the note itself
saved_in "$process_a"; write_note "$note" "BODY-CHANGED"; out=$(clear_window "$process_b" "$session_1" "$session_2")
has "the note changed: given with the mark" "in another Claude process and changed after it was saved: $note" "$(printf '%s' "$out" | field model)"
saved_in "$process_a"; rm "$note"; out=$(clear_window "$process_b" "$session_1" "$session_2")
same "the note is gone: the person reads its path" "Hats handoff: anchor \"resumed task\" not given — its note is gone: $note" \
  "$(printf '%s' "$out" | field user)"
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" saved_at "$(ago 44640)"
out=$(clear_window "$process_b" "$session_1" "$session_2")
same "the note is 31 days old: nothing for the model" "" "$(printf '%s' "$out" | field model)"
has "the note is 31 days old: the person reads why" "not given — it was saved more than 30 days ago" "$(printf '%s' "$out" | field user)"
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" saved_at '"garbage"'
held_back "the save time cannot be read" "$(clear_window "$process_b" "$session_1" "$session_2")" \
  "its save time cannot be read or is in the future" note-undated
saved_in "$process_a"; set_field "$(marker_of "$marker_a.json")" saved_at "$(ago 5)"
sed 's/"promptSource": "typed"/"promptSource": "typed", "origin": {"kind": "human"}/' "$projects/$session_1.jsonl" >"$work/run/typed.jsonl"
mv "$work/run/typed.jsonl" "$projects/$session_1.jsonl"
out=$(clear_window "$process_b" "$session_1" "$session_2")
has "S1 went on in the new process after the save: the model is told" \
  "in another Claude process; after the save the user sent 1 message, and the note does not cover that work" "$(printf '%s' "$out" | field model)"

# a session without a person gets its note the same way, once
saved_in "$process_a"; out=$(CLAUDE_CODE_SESSION_ATTENDED=0 clear_window "$process_b" "$session_1" "$session_2")
has "unattended: given" "> BODY-OF-RESUMED" "$out"
has "unattended: the first line says that another process saved it" " in another Claude process: $note" "$(printf '%s' "$out" | field model)"
lacks "unattended: not given again" "BODY-OF-RESUMED" "$(CLAUDE_CODE_SESSION_ATTENDED=0 clear_window "$process_b" "$session_2" "$session_3")"

# /branch of S1 in the new process, then /clear: no record names S1, so nothing is given
saved_in "$process_a"; cp "$projects/$session_1.jsonl" "$projects/$session_4.jsonl"
none_saved "/branch in the new process" "$(clear_window "$process_b" "$session_4" "$session_2")"

# records without a marker beside them: an old one goes, a fresh one and one with its marker stay
saved_in "$process_a"
for name in 11-Old 12-Fresh 13-Kept; do printf '{}' >"$(marker_of "$name.ended")"; done
printf '{}' >"$(marker_of 13-Kept.json)"; printf '{}' >"$(marker_of other.ended)"
touch -t 202601010000 "$(marker_of 11-Old.ended)" "$(marker_of 13-Kept.ended)" "$(marker_of other.ended)"
end_session "$process_b" "$session_1"
same "old records: only the one without a marker is removed" "12-Fresh.ended 13-Kept.ended $marker_b.ended other.ended" \
  "$(python3 -I -c 'import os, sys; print(" ".join(sorted(n for n in os.listdir(sys.argv[1]) if n.endswith(".ended"))))' "$(marker_of "")")"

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
