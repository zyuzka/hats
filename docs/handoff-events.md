# hats-handoff-events, version 1

What the Hats plugin for Claude Code writes about one resume note: that it was saved, what happened to it after
`/clear`, and how each clear that the plugin ran by itself ended. It is for a tool that measures hand-overs, such as TMK Eval. Hats does not judge its own hand-overs.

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
| `checkpoint_id` | 16 characters that name this save; two saves of one note in one second have two |
| `note_sha256` | the sha256 of the note's bytes |
| `note_units` | the length of the note in UTF-16 units, after every line break became one character and every byte that is not UTF-8 became U+FFFD |
| `now_heading` | whether the note has a `## NOW` or `## СЕЙЧАС` heading after its front matter |

A save that failed leaves no line.

## The line of a hand-over

Written at `/clear` when this Claude process has a save.

A process without a save of its own writes a line without `v`, also when it names to the user the note that the cleared
session saved in another process (`outcome` `no-own-marker`, `named` `true`). That is not a hand-over: the model got nothing.

| Field | Value |
|---|---|
| `v` | 1 |
| `command` | `start` |
| `at`, `ms` | when the line was written; how long the hook ran |
| `source` | `clear` |
| `outcome` | `gave-note`, or why the note was not given: `handed-elsewhere`, `note-expired`, `note-undated`, `other-session`, `cleared-again`, `note-gone`, `note-unreadable`; `not-printed` and `error` mean that it is not known whether the model got the note |
| `session` | the new session; `null` when Claude Code did not name it, and then the line cannot be joined with a journal |
| `from_session` | the session that saved; absent when the save has none |
| `checkpoint_id` | the one of the save |

Read these only with `gave-note`. Some of them stand beside `not-printed` and `error` too, and there they say what was
prepared, not what the model got:

| Field | Value |
|---|---|
| `note_sha256` | the sha256 of the note as it was read; another value than in the save means that the note was changed in between |
| `given_units` | the length of the whole text the model got, in UTF-16 units |
| `cut` | whether the part of the note that is given was cut: that part is the `## NOW` section, or the start of the note when it has none |
| `receiver` | `new`; `same` when the same session got it again; `none` when `session` is `null` |
| `branch_session` | only for a session made with `/branch` after the save: the branch that `/clear` ended. `requests` and `after` are of its journal, not of the one of `from_session` |
| `requests` | how many of the user's last messages went with it, or the reason why none did |
| `after` | how many messages the user sent after the save, or the reason why that is not known |
| `after_end` | when it is there, `after` is the least number: the journal was not read back to the save, and this says why |

## The line of a clear chain

A clear chain is the plugin clearing the session by itself after a save and sending it on: by the command `/hats:restart`, or
at the anchor threshold with **After anchoring** set to clear and go on. Each chain has one line, also when the plugin left
the session uncleared. A command `/hats:restart` whose turn did not save has one too; a save at the threshold that did not pass
the plugin's check has none.

| Field | Value |
|---|---|
| `v` | 1 |
| `command` | `clear-chain` |
| `at`, `ms` | when the chain ended, UTC, whole seconds; how long the hook took to move this line into the log, not how long the chain ran |
| `trigger` | `restart` for the command, `threshold` for the anchor threshold |
| `from_session` | the session that saved |
| `session` | the new session; `null` when there is none |
| `checkpoint_id` | the one of the save; absent when it could not be read, and with `kept-not-saved` |
| `outcome` | one of the words below |

- The plugin's message went to the new session: `continued`.
- Cleared, but the plugin did not send the session on: `cleared-note-not-back` the note did not come back in time,
  `cleared-other-input` something else was sent first, `cleared-draft` a draft was in the prompt, `cleared-other-session`
  another session was opened, `cleared-hook-failed` a hook of the plugin failed after `/clear`, `cleared-not-sent` Claude Code did not take
  the plugin's message, `cleared-not-continued` any other failure after the clear.
- Not cleared: `kept-not-saved` the command did not save the session, `kept-input` something was sent while the session saved, `kept-draft` a draft was in the prompt,
  `kept-unexpected-input` Claude Code answered in a form the plugin does not know, `kept-work-not-in-note` the note does not
  name a background task, `kept-work-unchecked` the background work could not be checked, `kept-wake-ups` a wake-up is
  scheduled, `kept-after-steps` the user's own steps ran after the save, `kept-steps-unread` those steps could not be read,
  `kept-note-changed`, `kept-note-unreadable`, `kept-note-given` another session has the note, `kept-note-expired`,
  `kept-handoff-off` the session runs with `HANDOFF_OFF=1`, `kept-no-plugin-files`, `kept-thresholds-off`,
  `kept-session-changed` another session was opened, or the user cleared this one, before the plugin did, `kept-same-session` `/clear` ran and the session stayed
  the same, `kept-stopped` the user pressed Esc, `kept-removed-from-queue`, `kept-clear-refused` Claude Code refused `/clear`,
  `kept-hook-failed`, `kept-plugin-reloaded`.

The line comes late: the part of the plugin that clears leaves a small file, and the hook at the end of the next turn, or at
the next start or `/clear`, moves it into the log. So the lines are not in the order of `at`. When Claude Code exits before the
chain ends, or there is no Hats folder (`~/Library/Application Support/Hats`, or `HATS_STATE_HOME`), there is no line.

## Rules for a reader

- **A missing line means "not known", never "did not happen".** The hook writes the log last and drops the line when it cannot.
- Take fields by the names above and pass over the rest. Other fields of these lines, such as `cwd`, `note`, `message`
  and `handed_to`, can hold paths and names: do not copy them out of the machine.
- The fields above hold no path, no topic, no address, no text of a note and no login.
- New fields can appear in version 1. A field that changes its meaning gets a new `v`.
- The text the model got is in the journal of the new session, as the hook's context. It is not in this log.
- Codex is not covered: its hooks write a log of their own.
