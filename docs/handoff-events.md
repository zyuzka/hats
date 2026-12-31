# hats-handoff-events, version 1

What the Hats plugin for Claude Code writes about one resume note: that it was saved, and what happened to it after
`/clear`. It is for a tool that measures hand-overs, such as TMK Eval. Hats does not judge its own hand-overs.

The lines are in `<config>/state/handoff/runs.log` and in `runs.log.1`, where the older ones go past 256 KB;
`<config>` is `~/.claude` unless `CLAUDE_CONFIG_DIR` gives another folder. Each line is one JSON object. Lines of this
contract have `"v": 1`; pass over every other line.

Join a save with its hand-overs by `checkpoint_id`, and the two session journals of Claude Code by `from_session` and
`session`. A sample made by the plugin from made-up data is in `plugin/tests/fixtures/handoff-events-v1/`: `runs.jsonl`, the
two notes and the two texts the model got. The paths in the texts were replaced and `given_units` counted again after that.

## The line of a save

| Field | Value |
|---|---|
| `v` | 1 |
| `command` | `save` |
| `at` | when the line was written, UTC, whole seconds |
| `outcome` | `saved` |
| `session` | the session that saved; absent when Claude Code did not name it |
| `checkpoint_id` | 16 characters that name this save |
| `note_sha256` | the sha256 of the note's bytes |
| `note_units` | the length of the note in UTF-16 units |
| `now_heading` | whether the note has a `## NOW` heading |

A save that failed leaves no line.

## The line of a hand-over

Written at `/clear` when this Claude process has a save.

| Field | Value |
|---|---|
| `v` | 1 |
| `command` | `start` |
| `at`, `ms` | when the line was written; how long the hook ran |
| `source` | `clear` |
| `outcome` | `gave-note`, or why the note was not given: `handed-elsewhere`, `note-expired`, `note-undated`, `other-session`, `cleared-again`, `note-unreadable`, `not-printed` |
| `session` | the new session |
| `from_session` | the session that saved; absent when the save has none |
| `checkpoint_id` | the one of the save |

Only with `gave-note`:

| Field | Value |
|---|---|
| `note_sha256` | the sha256 of the note as it was read; another value than in the save means that the note was changed in between |
| `given_units` | the length of the whole text the model got, in UTF-16 units |
| `cut` | whether the note did not fit whole: `## NOW` alone counts, the rest of the note is never given |
| `receiver` | `new`, or `same` when the same session got it again |
| `requests` | how many of the user's last messages went with it, or the reason why none did |
| `after` | how many messages the user sent after the save, or the reason why that is not known |

## Rules for a reader

- **A missing line means "not known", never "did not happen".** The hook writes the log last and drops the line when it cannot.
- Take fields by the names above and pass over the rest. Other fields of these lines, such as `cwd`, `note`, `message`
  and `handed_to`, can hold paths and names: do not copy them out of the machine.
- The fields above hold no path, no topic, no address, no text of a note and no login.
- New fields can appear in version 1. A field that changes its meaning gets a new `v`.
- The text the model got is in the journal of the new session, as the hook's context. It is not in this log.
- Codex is not covered: its hooks write a log of their own.
