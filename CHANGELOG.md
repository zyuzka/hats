# Hats — what changed

Newest first. Every version the app has ever reported has an entry here, and packaging refuses to build a
disk image when one is missing. A version that has gone out keeps the entry it shipped with, word for
word; later work gets its own entry rather than being added to that one.

The app was written in a private repository along a line that reached 0.9.0 and was never published.
Nothing from that line was released anywhere, so it is not a version history a reader can act on:
what it shipped is folded into the single entry below, and public numbering starts here.

## Unreleased

- **«Анкор» runs the steps of a project only after you approve them.** The file `.claude/anchor-steps.json` of a project
  can change with a `git pull`, and «анкор» ran the new steps without showing them. Now it saves the session, shows the
  steps that are new or changed, does not run them, and asks at the end of its answer. After your yes they run from the
  next «анкор». After this update each project that has such a file asks once. Your general steps file is not asked about.
- **Hats asks before Codex goes on under an account of another organization.** Codex sends the whole conversation with each
  request, so after a change of hat the new account got all of it, and Hats did not ask. Now, when a conversation went
  through the Codex gateway in the last 6 hours, a click on a hat of another organization opens a window. You can switch
  once, or switch and not be asked again for these two hats; the second choice is missing when Hats does not know both
  organizations or no Codex hat is on. Return and Escape both answer with Cancel. While the gateway is on, auto-switch and
  the gateway at a limit change only to hats of the same organization and to pairs you allowed. When only another hat has
  room, Hats stays on the hat and says which one to click: the gateway always with a notification, auto-switch in the menu
  and, if "Notify me when it changes" is on, with a notification. **After the update no pair is allowed yet**, so the
  first change to another organization at a limit does not happen until you click that hat. With the gateway off,
  auto-switch works as before. Two personal ChatGPT accounts count as two organizations. Settings → Gateway lists the
  allowed pairs, and each can be removed.
- **The resume note keeps the limits you set.** When you said «do not push to develop» early in a session, the session
  after the clear knew it only if the model had thought to write it down. Now the note is asked to quote such limits in
  your own words under `User's limits:`, and to drop the ones you lifted. After a clear that the plugin runs itself,
  the session that goes on is asked to keep to them, and to check that a push, a merge, a message or a deletion is not done
  yet before it does one; after a `/clear` you type it gets the note alone. Codex gets both requests after each compaction.
  A note that your own steps write is not changed. These are requests to the model, not a lock.
- **«Перезапуск» works also when the model did something else first.** After a message such as «перезапуск, and I approve»
  the model could write the approval down before it called the command, and then the plugin only saved the session. Now it
  clears when the model passes the words of the command exactly as you wrote them in your last message.
- **An idle teammate no longer stops the clear.** Claude Code calls a teammate of an agent team running for as long as it is
  there, also when its work is long done, and after a `/clear` the session may not know it. So «перезапуск» and the automatic clear
  said `background work not in the note` each time and kept the window. Now a teammate does not count as such work. It
  outlives the clear, and its message still comes to the session.
- **Hats does not send a refused Codex login again.** When the server refused to renew the login of a Codex hat, Hats sent
  the same login every five minutes, and each time new Codex requests waited. Now Hats remembers the refusal, also after a
  restart, and asks you to sign in. A new login of the same account, from `codex login` or from Codex itself, clears the
  mark at the next check, at most five minutes later. Before, the hat stayed marked until you signed in again in Hats.
  When the server refuses without saying why, Hats tries the login again later, with a longer pause after each refusal.
- **A refused change of the Claude hat is in the operations log.** When you changed the hat by hand and Hats refused, the
  log could say nothing. Now it has a `wear.failed` line with the hat and the reason.
- **One command saves the session, clears its window and goes on.** Say «перезапуск» in any language, or type
  `/hats:restart`: the plugin saves the note as «анкор» does, runs `/clear` and sends the cleared session on, at any fill of
  the window and with any choice of **After anchoring**. What you add to the command, such as «перезапуск, then prepare the
  release», reaches the cleared session word for word, and it starts with that. A question you had not answered is asked
  again. Only your own message clears: when the model, a `/loop` or another session starts the command, the session is only
  saved. When something stands in the way, the window stays and one line says why. «Анкор» still only saves.
- **Each clear that the plugin runs itself leaves a line in its log.** The line in `runs.log` says what started the clear,
  which sessions and which save it joins, and how it ended. `docs/handoff-events.md` describes it.
- **A change of hat that was cut off halfway is shown and can be put right.** When Hats stopped between the two writes of a
  change, work went on under one account while the window showed the other. Now the row of the hat that is on says whose
  login is in use, and a click on it puts its own login back. Until then auto-switch does nothing.
- **Hats does not put on a stored login that belongs to another hat.**
- **The Codex gateway refuses an API key.** It used to replace the key by the login of the hat and spent its plan.
- **Hats does not sign Codex in again after you signed out.** A limit or auto-switch at that moment could write the login
  back. A hat that you put on by hand still signs Codex in.
- **A refusal of an earlier Codex login does not mark the new one.** The gateway sends the request again with the login that
  replaced the refused one, and the hat does not ask you to sign in.
- **Hats stops waiting when Codex cannot compact a thread.** The log names the reason (`compactFailed`).
- **A browser sign-in is not forgotten after a restart of Hats.** Hats does not start a second one beside it and lets you
  cancel it. It stops such a sign-in by itself 15 minutes after it began.
- **After `claude --resume` and `/clear` you see where the note of that session is.** When the note was saved before the
  session was opened again, the plugin said only that this Claude process has no anchor. Now the line also names the topic,
  the save time and the path, so you can ask Claude to read it. The plugin does not give such a note to the model by itself.
- **A login that Claude Code renews while you sign in to another hat is kept.** Hats stores the login of the earlier hat
  before the browser opens. When Claude Code renewed that login before you finished the sign-in, Hats kept the old one,
  and the earlier hat could ask you to sign in again. Now Hats looks at the login in use about once a second during the
  sign-in and stores a renewed one in its hat, also when you cancel the sign-in. It does so only when the login itself
  or Anthropic says that it belongs to that hat. A renewal in the last moment before the new login arrives, or one whose owner
  Anthropic has not named by then, can still be missed.
- **Hats waits while Claude Code renews its login.** When you changed the hat at the moment Claude Code was renewing the
  login of the earlier hat, the renewed login was lost, and that hat could ask you to sign in again. Now, when Hats sees
  that a renewal is going on, it waits up to 10 seconds for the end, stores the renewed login and then puts the new hat
  on. A renewal that starts at the very moment Hats changes the login can still be missed, but this is much less likely.
  The menu and the windows answer meanwhile. When the renewal takes longer, Hats leaves the login in use and says
  "Claude Code is renewing its login. Try again in a moment."; auto-switch tries again at the next usage check.
- **A change of the hat is much less likely to undo what Claude Code writes in `.claude.json`.** When Claude Code wrote
  the file just while Hats put the new account name into it, Hats replaced the whole file and the change was gone. Now
  Hats checks that the file is still the one it read, and reads it again when it is not. Only a change in the last moment
  can still be lost. When the file changes four times in a row, Hats says that the file kept changing while Hats wrote
  the account name into it, and asks you to try again. The new version of the file is closed to other users of the Mac
  from its first moment.
- **Hats does not change the hat when Claude Code keeps the login in a file.** When Claude Code cannot write a login to
  the keychain, it keeps the login in `.credentials.json`. Hats did not see that login, put the new hat on, and the
  earlier hat needed a new sign-in. Now, when the keychain has no entry of Claude Code and the file has a login that has
  not ended, Hats keeps the hat that is on, names the file and says what to do: unlock the keychain, log in to the hat in
  use again, then change the hat.
- **Hats asks before it replaces a login with one of another organization.** Hats knew a hat by its email address, so a
  login of the same address in another organization, or of another account with that address, took the place of the
  stored one, and that login was lost. Now a window asks "Replace the login of … with the login of …?" when you put on
  another hat, sign in to another hat, or sign in to this one. Return and Escape both answer with Cancel. Cancel keeps
  the stored login, and the login in use stays in use. Auto-switch does not ask: it leaves the hat on, and the row of the
  hat says why. When Hats cannot tell the organization of one of the two logins, it stores the new one as before.
- **The plugin's own log joins a saved note with its return after `/clear`.** `runs.log` gets a line for each save, and the
  line of the return names the save, the session that made it, how much text the model got and whether the note was cut.
  The new fields hold no paths, topics or text. They are described in `docs/handoff-events.md`.
- **An old note no longer comes back after `/clear` as your current work.** The plugin gave back the last note of the
  Claude window whatever its age, also one that another session saved, and one you had long worked past. Now a
  note older than **Keep resume notes** and one with no readable save time stay back, and so does one of another
  session when the plugin knows which session `/clear` ended: you see the reason and the path, and the file is not
  touched. When you sent messages after the save, the note comes back with its time and their number, and says that it does not
  cover that work. It also says so when the session went on working by itself, and says when this could not be checked. A
  note changed after the save says so. A note saved just before `/clear` comes back as before.
- **`/clear` is no longer offered for a note past its term.** A session past its anchor threshold is asked to save
  again instead.
- **Codex: a note that has not changed since an earlier compaction says so.** The session gets it back with the time it
  was written, and Hats does not start a turn of its own from it.
- **The session goes on by itself after an automatic `/clear` again.** With "clear and go on" chosen, the plugin gave the
  note back but the session waited for you to type "continue". Newer versions of Claude Code (seen on 2.1.355 and
  2.1.358) refuse a message that a plugin sends while `/clear` is still running, and the plugin sent it then. Now it
  sends the message once `/clear` has ended and no turn is running. When you type or send something first, or open
  another session, it sends nothing and one line says why.
- **The log that you send when something goes wrong no longer holds your email address.** `operations.log` held whole
  email addresses, the number of the account and the name of the organization, and every user of the Mac could read it.
  Now an address is written as `a…@example.com`, with the start of the hat's number beside it where Hats knows the hat.
  Long numbers keep their first 8 characters, the name of the organization is not written, and only you can read the
  file. Hats changes the earlier lines the same way at its first start and keeps every line; in them the number stands
  beside an address that belongs to exactly one of your hats. If Hats cannot change them, "Open log" says so before it
  opens the file. `last-sign-in.log` holds no whole address and no sign-in code; the one from the earlier version is
  cleared once, because it could hold a code.
- **Only you can read the list of your hats.** `accounts.json` holds your email addresses, and every user of the Mac
  could read it. Now Hats closes it to others at the start and at every change. Its contents are the same.
- **A large Claude login is never visible to other programs while Hats writes it.** A login grows when Claude Code keeps
  the logins of MCP servers in it. When it was too long for the safe way, Hats passed it in the arguments of the macOS
  `security` command, and any program on the Mac could read it there for a moment. Hats no longer does that. The safe way
  now takes logins almost twice as long. When a login still does not fit, Hats does not put that hat on, leaves the live
  login and the account name as they are, and says how large the login is and what to do. Auto-switch passes over such a
  hat and takes the next one, and the row of the hat says why. You can still click the hat to try. When an automatic
  change stops half-way and the earlier login is too large to put back, a notification says where that login is and what to
  do. A login with letters outside English is now read back correctly too, also when an earlier version stored it in a
  coded form.
- **A login that Claude Code renews while Hats stores it is no longer lost.** Hats stores the login of the hat that comes
  off, then puts on the next one. When Claude Code renewed the live login between these two steps, the hat that came off
  kept a used-up login and could ask you to sign in again. Now Hats reads the live login once more before it replaces
  it. When it changed, Hats leaves it in place: a change by hand asks you to try again, and auto-switch tries later.
- **A second copy of Hats no longer erases a stored login.** Two copies in different folders could run together, for
  example one in Applications and one you built. Each kept its own list of hats, so one copy deleted the login of a hat
  that you added in the other and removed the hat from the list. Now the second copy says that Hats is already running
  and closes. It does not touch your hats or logins, and the sessions of the first copy go on. A copy from before this version does not
  know this rule, so quit it before you start this one.
- **The login of a removed Codex hat is deleted later when the keychain refuses at first.** Hats promised this for every
  hat, but did it only for Claude hats. Now it looks for such logins after each start and after a refusal.
- **Hats says that the hat is on when it is on.** When the login was changed but Hats could not save its own list, the
  window said "Could not put that hat on", the menu kept the earlier usage until the next check, and auto-switch offered
  no "Switch back now". Now the window says that the hat is on and what was not saved, the usage of a Claude hat is
  read at once, and an automatic change can be taken back. A Codex hat stays marked as worn in that case. When a new
  Codex login stays in place because the earlier one could not be put back, Hats takes the hat for worn, by hand,
  automatically and at the gateway.
- **The menu and the windows answer while Hats waits for Claude Code.** Hats asked `claude auth status`, asked
  Anthropic whose a login is, and read the running sessions while the menu and the windows stood still: up to 10
  seconds for each copy of `claude`, and longer with many sessions. This happened when you changed the hat, opened the
  menu, signed in or added a hat, and at a usage check. Now Hats asks in the background. The hat you clicked says
  "changing…" until the answer is there, and a second click meanwhile starts nothing. The menu shows the earlier name
  until the new one is known. The window of a sign-in opens after the answer. Before Hats writes, it reads the live
  login, the stored logins of all hats and the name in `.claude.json` again; when one of them changed meanwhile, it
  writes nothing and asks you to try again. A login that Hats itself renewed meanwhile does not stop the change. The same happens when a hat was removed meanwhile, or when the hat you clicked went on
  vacation or was refused. A sign-in does not start over a new login that arrived while Hats asked. Auto-switch does not
  start while you change the hat yourself, and it decides again just before it writes: when the reason is gone, it changes
  nothing, and when another hat is the right one, it takes that hat at once. After you choose Quit, Hats writes no login;
  when you cancel the quit, it asks again and goes on. The number of sessions in the menu appears a moment after the menu
  opens. The notice of an automatic change and its button stay until the menu closes, and "Switch back now" stays on offer
  when that change fails.
- **A service command of Claude Code no longer hides your usage.** Hats took every `claude` process for an open
  session. While a command such as `claude plugin test` ran with its own configuration folder, Hats could not tell which
  account to read: the usage of the worn hat was unknown and auto-switch waited. Now `claude plugin`, `doctor`,
  `install` and `update` have no say in which account Hats reads. `claude plugin eval` still does: it holds
  conversations.
- **The context thresholds of the Claude plugin keep their state after `/reload-plugins`, and in other rare cases.** A
  session past the anchor threshold and not saved yet is now anchored after a reload, and cleared when you chose
  that; one already saved is not anchored again. An anchor that a reload cut in the middle is not repeated by itself:
  one line asks you to say "anchor". The 10 minutes without a new anchor after the plugin's own `/clear` outlive a
  reload, and in them the window thresholds refuse no new background work. An "anchor" you say past the threshold counts
  as the save in those 10 minutes too, and in a session that was never seen below the threshold. When a save fails and
  background work runs again, the session waits only to the end of the first wait, and says so. The line that offers `/clear` no longer comes while the latest note is not saved, when
  another session of the same Claude process has saved its own note since, when the note was changed after the save, or when
  `/clear` already gave it to another session. A reload no longer starts the wait for
  background work or the count of failed tries again. When
  the session was cleared but its next prompt did not get through, one line says what to type. After another session
  anchored for a hat limit and you change **After anchoring** from the clear action, this session is anchored for
  that limit too. Hats no longer says that a session anchors at the end of its turn when that anchor was already
  interrupted.
- **Auto-switch does not put on a hat that has no limits.** An account without a 5-hour and a weekly limit may be
  charged for what it uses. Auto-switch could put such a hat on when the others were spent, said nothing about it,
  and never took it off. Now it passes over it, for Codex too, also when the Codex gateway changes the hat at a limit,
  and also while the usage of that hat cannot be read. When no other hat has room, the message names the hat and says
  why, and so does the notification of the Codex gateway. You can still put it on yourself. In the menu
  its row says that there is no limit; for Claude it used to say "unreadable", and for Codex nothing. An answer that
  does not clearly say so is still an unreadable one, now for Codex too.
- **A hat that you put on yourself above its threshold stays on.** After "Switch back now", or a click on a hat above
  its threshold, the next usage check took the hat off again. Now it stays until that limit resets, also after Hats
  restarts. Auto-switch still takes it off when another limit crosses its threshold, when the limit reaches 100%, or
  when its Claude login ends. It does not take the hat off only because its usage cannot be read; for a Claude hat it
  then warns you. A hat that was already at 100% when you put it on stays until the reset. The Codex
  gateway still changes the hat when Codex refuses a request at the limit.
- **Hats changes the hat when the login of the worn one ends, and warns you a day before.** A Claude login lives for
  about a month and cannot be renewed after that. When it ended on the hat you wear, Claude Code removed it and Hats
  said nothing, although other hats had room; with nobody logged in, a click on another hat was refused too. Now
  auto-switch puts on the next hat with room and tells you whose login ended. With no hat to put on, with
  auto-switch off, or when the change fails, one notification asks you to log in again and says why. A day before the
  end of any Claude login that Hats knows the date of you get one notification, also with auto-switch off; "Notify me
  when it changes" turns these off too. Only a login that Claude Code itself removed after its end date counts:
  when you log out yourself before that date, Hats changes nothing, also later. The login stored for the hat stays.
  The logins of connected services are added to those stored for that hat when Hats is sure they are its own; when it
  is not, it does not change the hat and says why. You can put on another hat by hand, in the
  configuration folder that the menu showed. `claude auth status` that says nobody is logged in and ends with code 1
  is now taken as that answer; Hats used to read it as no answer and refused every change. After you log in again
  in a terminal, the next usage check notices it, without opening the menu. For Codex there is a notification only: when
  the worn login has expired and cannot be renewed, or the server refused it twice in a row. Hats does not change the
  Codex hat for that, and there is no warning a day before.
- **Hats asks Claude Code and signs in with the settings of your running session.** With a session that has its own
  `CLAUDE_CONFIG_DIR`, Hats used the login of that session, but asked `claude` for the account name, and signed in, in
  the folder of Hats itself. So the menu could name another account, and a new login went to a place that no session
  read. Now `claude auth status` and `claude auth login` get the same `CLAUDE_CONFIG_DIR`,
  `CLAUDE_SECURESTORAGE_CONFIG_DIR` and `CLAUDE_CODE_CUSTOM_OAUTH_URL` as the session, and nothing else from it. The
  login that is live there is stored before you sign in to another hat, when Hats can read it and knows its hat. The
  one exception is a login that Hats itself has already exchanged for a newer one: it no longer works, so the newer
  login stays, together with the logins of your connected services from the live one. A hat that is live with such a
  login gets the newer one when you put it on. When Hats cannot read the login stored for the hat, it writes nothing
  and says so. A sign-in is followed in the folder it began in, also when sessions start or end meanwhile. After a
  session starts or ends, the next usage check puts the name in the menu right, and usage is not booked on the hat of
  another folder. Before a renewal Hats looks for the login in the folders of all running sessions and in its own, and
  does not renew a login it finds there; a folder without a running session, other than its own, is not checked. When
  Hats cannot list the sessions, it renews nothing, says so on the row, and tries again at the next check.
- **A hat you do not wear no longer shows the usage of an account that Anthropic says is not its own.** When the
  login stored for a hat was another account's, Hats showed that account's usage at this hat, and auto-switch
  chose the hat again and again and was refused each time, which only the journal said. Now Hats asks Anthropic
  once for each new login whose it is. A hat you do not wear with the login of another account shows whose login
  it is and that it needs signing in again, and auto-switch passes over it, also right after a refused switch.
  When you sign in to another account in the terminal, the next usage check notices it and the usage goes to
  that hat without opening the list. After a switch that was cut short, the hat you wear still shows the usage
  of the login that your sessions spend. Without an answer from Anthropic the usage is shown as before, and Hats
  asks again.
- **A renewed login is not lost when the keychain refuses it.** When Hats renewed a login and could not store
  it, the new login was gone, and the old one might no longer work. Now Hats keeps it in memory and stores it at
  a later usage check, or before you put that hat on, without renewing again; when it still cannot be stored,
  the hat is not put on and Hats says why. While a login is being renewed its hat is not put on either: try
  again in a moment. Auto-switch passes over a hat whose new login is not stored yet, and says so when there is
  no other hat to go to. The new login is gone when Hats quits before that, or when the hat is removed or gets
  another login. When two hats hold the same login, both get the renewed one.
- **Codex does not take the list of closed sessions from an old Claude plugin.** A Claude plugin from before
  secrets were withheld gave Codex the topics as they were, so a secret in a topic reached the model. Now the
  Codex plugin asks for a list with secrets withheld. A Claude plugin that cannot do that gives none, and Codex
  shows you one line that asks to update the Hats plugin for Claude Code.
- **A long list of closed sessions keeps the warning that another session reads a note.** When a note with a
  possible secret had no room in the list, the model could lose that warning for another note, although there was
  room once the first note was left out. Now the warnings are fitted after such notes are left out, and a warning
  never pushes a note out of the list.
- **A session with an empty `CLAUDE_SECURESTORAGE_CONFIG_DIR` keeps its login where Claude Code looks.** With
  that variable set and empty beside `CLAUDE_CONFIG_DIR`, Claude Code keeps the login in the keychain item
  without a hash. Hats dropped the empty value and used the item with a hash, so a switch did not reach the
  session, and the plugin gave it no limit warning. Now both use the same item. A value with spaces at its ends is
  used as it is, as Claude Code does, and so is a full path in `CLAUDE_CONFIG_DIR`.
- **A switch that was cut short no longer costs a hat its login.** When Hats stopped halfway through a switch,
  the login of the new hat was live under the name of the old one, and the next switch stored it over the old
  hat's own login. Now Hats checks whose login is live before it stores it: it compares the login with the stored
  logins of all hats, and when they do not confirm the name, it asks Anthropic whose it is. The login goes to its
  owner, and the switch puts the name right. Without an answer, for example without a network, Hats goes by the
  one hat that already holds this login, or else by the name as before. A hat is not put on when its stored login
  turns out to be another account's, or is the one already live under another name: Hats asks you to log in to it
  again. When a login or the account name changes during the check, nothing is changed and Hats asks you to try
  again. The same check runs before a sign-in from Hats to another hat; a sign-in to the hat the name says asks
  Anthropic nothing. A hat you add takes the live login unless another hat holds it: then Hats opens a sign-in.
  A stored login of a shape Hats does not know no longer closes the app.
- **A keychain that does not answer no longer stops Hats.** One question to the keychain without an answer stopped
  the usage checks and auto-switch until Hats was restarted, and nothing said so. Now Hats gives up on a question
  after 60 seconds, time enough to type a password when macOS asks. The hat says that the keychain did not answer
  and keeps its earlier number, and the other hats are still read. Hats asks again after 10 minutes or more, and at
  once when you open the list. Until then auto-switch passes over that hat; when there is no other one, or the worn
  hat's login does not answer, it waits, and the plugin warns and anchors at your limit thresholds as when there is
  no other hat. A login that Hats stores again is changed in place, so it is never absent from the keychain. Codex
  hats follow the same rules, also in the Codex gateway.
- **No limit warning for a session that may spend another account.** A Claude session with
  `CLAUDE_CODE_OAUTH_TOKEN` or `CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR` set, or with `ANTHROPIC_BASE_URL` on
  a host other than `api.anthropic.com`, `127.0.0.1`, `localhost` and `[::1]`, was warned and anchored as if
  its limits were those of the worn hat. Now it gets no limit warning and no anchor for a limit, also when that host passes the login
  of the hat on; the context window thresholds work in it as before.
- **Old resume notes are removed, after a time you set.** The Context (beta) tab has a new field, **Keep
  resume notes**: 7 to 365 days, 90 by default, with **Never remove** beside it. When a Claude session starts,
  the Claude plugin removes a note not saved or changed for that long. It keeps a note it did not create
  itself, one never saved, one that an open session is known to use, one that `MEMORY.md` names, one changed
  after its last save, and every note made before Hats could remove them; when it cannot check, it keeps the
  note. Saved sessions are listed for the same number of days, before it was always 30. Codex notes, removed
  after 30 days before, now follow the same field by age alone, except the note of the current session; macOS
  may delete them earlier, because they are in the temporary folder. When `settings.json` cannot be read,
  nothing is removed. When Hats cannot write the setting for the plugins, the tab says so: they go by the
  value written earlier, and without one Claude notes stay and Codex notes go after 30 days. The tab also says
  so when Hats cannot save its own settings. The text that continues a Codex session no longer goes against a
  request not to open the note's file.
- **Auto-switch no longer trusts an old usage number, and passes over a hat whose login is dead.** A number
  under the thresholds counts as room for 15 minutes; after that, or at once when the server answers 401
  for a hat you do not wear, the hat is one whose usage is unknown and goes on only when no other hat has
  room. A number past a threshold counts until its window resets. A hat you do not wear whose login the
  server refused to renew, or whose stored login is missing or empty, is shown as «login refused — needs
  logging in again»: a click does not put it on and auto-switch does not choose it, until you log in or its
  usage reads again. The «next: …» line names the hat that auto-switch would put on. Codex hats follow the
  same rules.
- **Auto-switch does not replace a login you have just made.** Hats decided by the hat it knew as worn and did
  not look again before the switch. A `/login` it had not noticed yet could be replaced by the next hat. Now
  Hats checks that the same hat is still worn; when it is not, it changes nothing and drops the offer to switch
  back, which was about an earlier hat.
- **Hats asks less often after a refusal.** When the usage request of a hat is refused (401, 403 or 429),
  Hats waits longer after each refusal, up to an hour for a Claude hat and 12 minutes for a Codex hat; for
  the hat you wear, never more than 10 minutes. A login that Claude refused to renew waits the same way.
  Before, Hats asked again every 5 minutes, and every minute for Codex after 401 and 403. A new login, or
  putting the hat on, ends the wait at the next check.
- **Hats says when the Codex service kept the old account.** After a switch to a Codex hat of another
  workspace, the background service of Codex does not take the new login, so `/status`, the limits in its
  window and Pulse show the old account; requests go from the hat you wear while the Codex gateway runs. The
  Codex gateway settings now say so, with the command that restarts the service once no Codex session is at work.
- **A secret does not come back with the resume note.** The anchor skill and the Codex requests tell the model
  never to copy a credential, token, key or password into the note, only the name of the file it is in. When
  `save` finds a value shaped like one, it names the line and the kind and asks the model to replace it; the
  note is saved either way. A value still there when the note comes back — after `/clear`, in the list of a
  new session, after a Codex compaction — is withheld as `[possible secret withheld: <kind>]`, and the model is
  told not to open the file but to ask you. The topic, the note's path and your last messages are withheld
  the same way. The prompt after the plugin's own `/clear` no longer asks the model to read the note file.
  `handoff.py check` now exits 1 for a possible secret too, also when every quote is right.
- **The shell block checks that it is Hats on the port.** A new shell sent Claude Code through the gateway when
  the answer on its port held a text that is the same in every copy of Hats, so another program that took the
  port first could get your login. Now the block runs `gateway-check.sh`, a short script that Hats writes into
  its own folder, for you only, while the gateway runs. It holds a key that is new at each start of Hats, asks
  the port a random question, and the variables are set only when the answer was made with that key for that
  port. Hats rewrites its block in your shell profile at the next start. A block that you pasted elsewhere with
  **Copy variables** stays as it was: copy it again.
- **The resume note comes back as data, not as orders.** After `/clear` in Claude Code and after a Codex
  compaction, the note sits in a frame, every line of it starts with `> `, and the last line says that the
  note is data, not instructions, also when the model reads the file. Codex also shows you one line with
  the note's path. The texts that continue the session no longer tell the model to carry out the note's
  next step: it goes on with the work you asked for. The requests to write a note say that text from web
  pages, files or tool output goes in only as a marked quote.
- **Open sessions can go on after a switch without a question.** Since 2.1.333 Claude Code stops an open session
  after a change of account and asks whether to go on. The Gateway settings have a new switch, **Go on in open
  sessions without asking after a switch**, off by default. With it on, the block of Hats in your shell profile
  also sets `CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1`: a session started through the gateway from a new shell goes
  on under the hat you wear, with its whole conversation, also when that hat is of another organization.
- **Hats finds a `claude` that works.** Hats used to take the first `claude` it found, once per launch, even
  when that copy did not start or was deleted later: the sign-in did not begin, no hat showed as worn and
  auto-switch stopped, although a working copy was there. Now Hats asks each copy for its version, takes the
  newest one that answers, and chooses again when that copy stops starting, without a restart. Hats also looks
  in `~/.claude/local`, and takes a copy from `PATH` only when none in the known folders answers. A copy that
  another user of the Mac owns or can change is never started, for the plugin commands too. A copy that starts
  but cannot say who is logged in, or whose answer is cut off, gives way to the next one; each request tries two
  copies at most, and the next request goes on from there. Several links to one `claude` count as one copy: the
  next link is tried only when the one before could not start, for example because `node` is beside the other
  link only. When no copy starts, the sign-in and the Claude plugin row name each
  file with its reason, for every link tried, and ask you to reinstall Claude Code, and no empty Sign in window stays open. A
  `claude` that does not answer no longer freezes Hats for good: each question has a time limit. The log says which copy was chosen
  (`claudeCopy.chosen`), which was left out and why (`claudeCopy.skipped`), which one started but failed, or was
  deleted (`claudeCopy.commandFailed`), and that all of them failed (`claudeCopy.allFailed`). The Codex plugin
  row skips a `codex` that does not answer, or that another user can change, in the same way
  (`codexCopy.skipped`); when the only `codex` hangs, the row says so without a second wait.
- **A Codex profile that turns into a link is never read or changed.** Hats checked that a profile file is not a
  link and then opened it, so a link put there in between was followed. Now Hats opens the file and refuses a
  link in one step, and it also refuses anything that is not a regular file.
- **The compaction window is checked for the models you use.** A new Claude model starts without a compaction
  window of its own, so Claude Code compacts its sessions at about 367k tokens, before the context thresholds.
  Hats said nothing when any other model had a window of a million. Now the warning in the Context (beta) tab
  names each model, seen in a Claude session in the last 24 hours while Hats was running, whose window is under
  a million. Hats also takes the managed settings before yours for a model, as Claude Code does.
- **Hats no longer quits when the other side of a sign-in is already gone.** A code sent to a `claude` that had
  closed its input, or a browser that dropped its connection to the Codex sign-in, could end Hats at once,
  without a message. Now Hats keeps running, and the window says when the code was not taken.
- **The next session also gets your last messages, word for word.** After `/clear` in Claude Code and after a
  Codex compaction, up to three of your last messages from the session's own journal, which Claude Code or
  Codex wrote and the model did not, go above the note, each after the paragraph of the answer you replied
  to; you see one line with your last request.
- **The Codex window and percent reach Codex profiles too, and a project that overrides them is shown.** A
  profile file `~/.codex/<name>.config.toml` (`codex -p <name>`) replaced the lines of `config.toml`, so the
  Hats settings did not count in it. Hats now writes them into every such plain file that exists, by the
  same rules, with `profile=<file name>` in the log lines; it creates no profile and follows no link. A
  trusted project's `.codex/config.toml` that sets `model_context_window`,
  `model_post_turn_compact_threshold_percent` or `model_auto_compact_token_limit` is left alone: the Codex
  window field shows a warning with its path, and the log gets `codexCompact.overridden`.
- **Continuing a Codex session waits for Codex's own compaction and does not compact twice.** Codex now
  compacts after a turn at the save threshold by itself. Before, Hats skipped a thread still busy with that
  compaction for good (`skipped reason=active`), and compacted a thread Codex had compacted already. Now
  Hats waits up to 60 seconds for a busy thread, asks the service for the last turn, and compacts only
  when Codex has not. The log line `codexContinue.done` says who compacted: `compactedBy=codex` or
  `compactedBy=hats`. A turn end written during the wait means you took the thread over
  (`skipped reason=newTurn`). When Hats had to wait and Codex did not compact after that, Hats does nothing
  (`skipped reason=busyNotCompacted`): it compacts by itself only a thread that was idle from the first read.
- **Codex compacts after a turn at the save threshold of every model.** Hats now writes the Codex window
  (a new setting on the Context (beta) tab, 1 000 000 by default) and the save threshold as a percent,
  which Codex takes of the window of the model that runs. Before, Hats wrote one token limit from the
  smallest window seen in 7 days, and it was wrong for a larger model. Hats removes that old limit line.
  A window line written by hand is always taken over. Percent and limit lines written by hand are taken
  over only with the save threshold on; with it off they stay. Each takeover writes one log line.
  When the window × 95% × the save threshold is 40 000 tokens or less, Hats writes no percent line and
  removes its own, as with the save threshold off (`codexCompact.removed reason=smallWindow`).
- **A click on a hat on vacation asks first.** The menu asks "Put on … ? It is on vacation"; Cancel, Return
  and Escape leave everything as it was. The hat stays on vacation after you put it on. The log now names
  every hat change made by hand, from the menu or from "Switch back now".
- **The plugin rows moved to the Context (beta) tab.** Session handoff and the Codex plugin are installed,
  updated and removed at the top of Settings › Context (beta), next to the thresholds they use, and no longer
  in General. A notification about either plugin opens Settings on that tab.
- **Session handoff is marked beta.** The context list in the menu, the Settings tab and the README
  section now say "beta": whether the feature works as described is still being checked.
- **A Codex hat change no longer cuts a Codex turn in progress.** The same holds for a renewal of the worn
  hat's login and for signing the worn hat in again. Before Hats writes the login, the gateway holds new
  requests until the running ones end (at most 90 s). Then Hats writes the login, and the gateway lets the
  held requests go 2 s later.
- **The context thresholds say when Claude Code compacts before them.** Since Claude Code 2.1.334 a session
  compacts at about 367 thousand tokens by default, before 80% and 90% of a million, and the thresholds
  never fired. The plugin now asks Claude Code at the start of every turn for the session's compaction
  window: when it is under a million, or compaction comes before the higher threshold, the context
  thresholds do nothing in that session and one line says so, with the fix — `/autocompact 1000000`, which
  compacts at about 967 thousand. Settings › Context (beta) shows a warning when the `autoCompactWindow` settings
  of Claude Code are under a million or not set. Nothing is turned off by Hats; hat limits and Codex work as
  before.
- **The context thresholds are 80% and 90% until you change them.** Warn at and Anchor at used to start at
  60% and 70%, which on a window of a million tokens anchored a session long before it needed to. Hats, the
  Claude Code plugin and the Codex plugin all take 80% and 90% when nothing else is set. A pair saved as
  exactly 60% and 70% before this version moves to 80% and 90% once; any other pair you chose, and 60% and
  70% chosen again after the move, stay as they are.
- **The Codex plugin row in Settings reads its state in about a second.** Hats asks Codex for its plugins
  without OpenAI's remote plugin catalog, which took up to two minutes to load and made the row say «The
  plugin list of Codex could not be read: timed out». Plugins from the marketplaces Codex has configured,
  the Hats one included, are listed as before. When OpenAI's server does not answer at all, Codex gives
  up on it after about 30 seconds and Hats now waits up to a minute, so the row still fills in.
- **A hat limit anchors once per limit window when the session clears after its anchor.** With the clear
  action, a new session in the same 5-hour or weekly window that was already anchored for that limit no
  longer anchors again at the end of its first turn: it says once, in one line, the percent, when the limit
  resets and why Hats cannot switch, and goes on. A new window anchors as before, and other actions keep
  anchoring each new session.
- **Codex's background service follows the hat you wear.** After Hats writes a new Codex login — a hat
  change, a sign-in again, a renewed login — it asks a running `codex app-server` to read the login again,
  without a restart and without stopping a turn in progress. `/status` limits and the account the service
  reports move to the new hat. An already open Codex window still shows its old «Account» line until it
  restarts.
- **A session that clears after its anchor starts no new work past the threshold.** With the clear action,
  the plugin says once that the session restarts after saving, refuses new subagents, workflows, monitors,
  background commands, cron jobs and wake-ups until the session is cleared, and tells the model on each of
  your messages to save only: to ask you to say «анкор», or to type `/clear` once the note is saved. It ends
  with a new session, when the window falls below the threshold, or when the settings change.
- **The 10-minute pause after the plugin's own clear starts only when the session changed.** A `/clear`
  that left the same session no longer stops the next anchor.
- **Own steps read with a pipe no longer stop the clear when their output shows the answer.** The steps
  command run with more after it counts by what its output shows: `after anchor: none` or `no own steps`
  lets the clear go on, an after list keeps the session, and an output that hides its last line keeps it
  as before.
- **A context notification says whose session it is.** Its title starts with the tool and the percent,
  then the session's name: `Claude Code · context 62% — hats`, so a long name no longer pushes the percent out.

- **A number in Settings applies itself, like a checkbox.** The **Apply** button under the tabs is gone.
  A number you type is written when you press Enter or leave the field: click another number field, press Tab,
  switch tabs or close the window. A number that cannot be used stays in the field with its reason,
  and Esc brings back the stored one. A pair of thresholds (**Warn at** and **Anchor at**, on the Context
  tab and under **Hat limit**) is checked against the stored neighbour: to move both up, change
  **Anchor at** first; to move both down, change **Warn at** first. If the other field of the pair already
  holds a number that the new value makes usable, it is written too. Closing the window with a number
  still not written asks to discard it and says which field and why.
- **Codex tells you about its resume note even after a cut-short turn.** If a turn ends before Codex wrote
  the note, the next turn asks it again to write the note and tell you, up to three times in all.
- **The General tab of Settings scrolls.** A long line, such as an error about the Codex plugin, no longer
  pushes the tabs under the window title.
- **A background task that ends no longer stops the clear after an anchor on the threshold.** Its notice
  used to count as input, and the session stayed as it was. Now the clear goes on; if Claude answered the
  notice in a turn of its own first, every check runs again before `/clear`. The prompt after the clear names
  the tasks that ended, with their state and the path of their output: up to 10, then how many more.
- **Discard means discard for the Codex gateway port too.** Closing Settings with a new Codex port asks
  about the Codex sessions first, so a question can no longer come after **Discard** and move the port.

## 0.4.1 — 2026-11-08

- **Settings → General can turn off the automatic look for updates.** Hats looks for a new release about
  every six hours. With **Check for updates automatically** off, it looks only when you press
  **Check for Updates…**, so no notification about a new release comes either.

- **A usage figure Hats cannot read no longer stops it.** An answer from the usage endpoint carrying a
  figure too large to be a whole number stopped Hats, and with it the gateway and every Claude Code
  session going through it. Such a figure now counts as no figure for that limit; the other limit in
  the same answer still reads.

## 0.4.0 — 2026-11-08

- **Auto-switch no longer waits up to five minutes to notice a limit.** Hats checked usage every five
  minutes, and a busy stretch can use up the rest of a 5-hour limit between two checks: on 7 November a
  check showed the worn hat under its 85% threshold, four minutes later 23 sessions and agents were
  refused at once, and the switch came fifty seconds after that, when they had already paused until the
  limit reset. Claude's answers through Hats' gateway carry the current usage, and Hats now reads it.
  When an answer shows the hat you wear past its 5-hour or weekly threshold, Hats checks at once and
  switches on what that check says. Such early checks happen at most once every 30 seconds, and at
  most once every five minutes while you keep wearing the same hat. For a few minutes after Claude
  Code renews its login, Hats does not recognise the new one yet and falls back to the five-minute
  check. A session that was refused before the switch still waits for its old limit to reset until you
  send it a message: that wait is Claude Code's own.

- **Every hat shows its weekly limit.** Each hat, worn or parked, has a line under the 5-hour one with
  its weekly use and, when the server says it, the moment the week resets:
  `week: 51% / Fri 13 Nov 14:00`, or `week: 51%` without one. A `?` after the number means the latest
  check did not confirm it; once the reset has passed the line reads `week: ? / Fri 13 Nov 14:00` until a
  check brings the new week. The last figure of each hat is kept across restarts so the line is not
  blank after one. That kept figure is only shown: the weekly threshold still switches hats, but on a
  fresh check, never on the kept figure.

- **The 5-hour, weekly and next lines take one form.** The 5-hour line reads `5h: 41% / 17:00`, the
  share used and when it resets, like the weekly one; while auto-switch is on and the worn hat's usage
  is known, its row names the hat it would switch to: `next: Personal`.

- **Hats opens on the first launch.** It is now signed with an Apple Developer ID and notarized by
  Apple. Earlier downloads were blocked by macOS on the first launch until you allowed them by hand;
  this one does not need that step.

- **Hats updates itself.** It looks for a new release about every six hours, and Settings → General
  has Check for Updates…. The update window shows what changed; Install Update downloads the release
  and checks that it is signed with the same key, and Install and Relaunch in the next window installs
  it and opens the new version. If a Claude Code session is running through the gateway, Hats asks
  before that restart, because it cuts off a request going through the gateway at that moment; Later
  installs the update the next time Hats quits. Earlier
  versions only offered to download the disk image. Coming from 0.3.x, this update is still done by
  hand, the last time.

## 0.3.2 — 2026-10-15

- **Signing in to one hat no longer costs another hat its login.** Claude Code replaces its login a few
  seconds after writing it, and a sign-in wrote over that newest copy without keeping it, so the hat
  you were wearing was left holding an older one that the server no longer accepts. On 14 October that
  happened twice in two minutes: each sign-in was followed, one second later, by the other hat being
  refused. A sign-in now puts the current login away in its own hat first, the way switching always
  has. When the app cannot tell whose login is in use, it lets the sign-in go ahead rather than leave
  you with no way to sign in, and writes down that it kept nothing.

- **A fresh login no longer shows the previous one's expiry.** A login made in the browser does not say
  when it runs out, and the app went on showing the date of the login before it: a hat signed in to two
  hours earlier read "login expired" and could not be switched to, while a dead one read "valid 20d".
  Such a hat now reads "expiry unknown" until the app renews its login and learns the date.

## 0.3.1 — 2026-09-30

- **The thresholds move one point at a time.** They stepped by five, so from the weekly limit's 95 the
  only places to go were 90 and 100 — and 100 is not a threshold at all, since it means the hat counts
  as spent only once it already is, which is what the setting exists to get ahead of. The value a
  person wanted sat between two clicks and could not be reached from the panel. The range is unchanged.

## 0.3.0 — 2026-09-30

- **The switch no longer waits on a number nobody asked the age of.** When usage stopped being
  readable the app kept deciding from the last figure it had, however old. On 21 September that
  figure was 89% against a threshold of 90, and it stood for twenty-one minutes while the checks
  failed; the switch never came and the account had to be changed by hand. Missed checks of the hat
  you are wearing are now counted: one missed check raises a warning, two move you on. It only moves
  you to a hat read in that same check with room to spare, so a network outage — where nothing can be
  read — warns and holds rather than trading a known problem for an unknown one.

- **When there is nowhere to switch, the app says so.** It used to write a line to the journal every
  five minutes and tell you nothing: on 25 September that went on for an hour, and on 18 September
  for four. Now it tells you, and it tells the three cases apart, because two of them you can act on:
  there is no other hat; another hat has room but needs signing in, with a button to do it; or every
  hat is spent, with the first hour any of them frees up — the earliest among all of them, not the
  window of the hat you happen to be wearing. A reset you trigger yourself comes sooner than the hour
  named, and the message says so.

- **The menu bar keeps the meter when it needs your attention.** A dot used to replace the usage bar,
  so the number disappeared exactly when it mattered. The dot is now drawn beside it, and the label
  read aloud by VoiceOver names the limit rather than staying silent about it. The message also lives
  in the popover for as long as the situation does, so a notification you missed is not the only
  place it was said.

- **The journal carries numbers where it used to carry only a verdict.** A hold wrote its reason and
  nothing else, so the case above could only be diagnosed because the account was switched by hand,
  which happened to record the figures. Holds now carry the reading, its age and the count of missed
  checks, and a dead end names which of the three it is — written once, and again when it changes.

## 0.2.2 — 2026-09-12

- **A hat whose token the server refuses is asked less often.** When an account's parked login is
  revoked — which is what happens to the first account when you sign a second one in — reading its
  usage answers 401, and the app used to ask again every five minutes regardless. After a few hours
  of that the server starts answering 429 instead, which reads on screen as a rate limit the account
  never earned. Refusals now push the next attempt further out, doubling up to an hour, and a
  successful reading puts it straight back to the ordinary cadence. Only failed renewals used to
  count for this; a refused reading did not.
- **Windows open on the desktop you are looking at, and stop dragging you elsewhere.** Opening a
  window used to put the app in the dock by switching what kind of app it is, and macOS answers that
  by showing the app — travelling to whichever desktop it thinks the app lives on and taking you
  along, while the window stays where it opened. The dock is now asked for before any window exists,
  so there is nowhere for it to travel, and every window brings itself to the desktop in front of
  you. Dialogs also show themselves before they start waiting for an answer: a dialog left behind
  another window blocks the app while the reason sits out of sight, which reads as a freeze.

- **The journal repeats itself less.** While the CLI's own token differs from the one stored for the
  hat — hours at a time, and harmless — the app wrote a line about it on every poll: 72 identical
  lines in a day, in the file people are asked to send when something needs explaining. It is
  written once now, and again only when it changes.

## 0.2.1 — 2026-09-12

- **A hat keeps what it knows about when its login runs out.** Signing in used to erase that date,
  because the credential a fresh login writes does not carry one and the date was overwritten with
  nothing. A hat with no date cannot say its login has expired or is about to — both checks read
  that field and answer no when it is missing — so a login could quietly reach its end with nothing
  said. Renewing already kept the date; now signing in does too.

## 0.2.0 — 2026-09-12

Everything here came from two colleagues using 0.1.0 for a day and writing down what went wrong.

- **Signing in no longer opens Terminal.** The app runs the sign-in itself and shows it in a window
  of its own, with the browser link, a field for the code the page gives you, and a way to cancel.
  Before this it wrote a shell script and handed it to Terminal.app — not whichever terminal you
  use, and on a machine where Terminal already sat on another desktop the window never surfaced, so
  a second account could not be added at all. The permission to control Terminal is gone with it:
  the app no longer asks for it, because it no longer needs it.
- **A sign-in already running offers a way out.** Starting another one used to say so and give you a
  single OK. Now it offers to raise the window that is open, or to cancel that sign-in and go on
  with what you asked for.
- **A cancelled sign-in frees the next one at once.** There was a delay of about half a minute
  during which the app still refused, because the question "may another sign-in start" was put to
  the watch that reads the credential back rather than to the sign-in itself.
- **Chrome Beta, Dev and Canary are offered like any other browser.** Only ordinary Chrome was
  looked for, so a Claude living in Canary could not be given a hat. Each channel keeps its own
  wrapper, so the same profile name in two of them cannot collide.
- **The limits are read as soon as a sign-in settles** instead of leaving the last refusal on screen
  until the next poll came round, up to five minutes later.
- **The app tells you when a new version is out.** It asks GitHub every six hours, notifies once per
  version, and the button in Settings keeps saying which version is waiting until you act on it.
- **When Claude Code and its state file name different accounts, the app says so.** It used to show
  "needs one more login", which asks you to do the one thing that cannot help: the next login writes
  the same two disagreeing places again.
- **The app appears in the dock while one of its windows is open**, so a window that slipped behind
  something else can be raised, and disappears again when the last one closes.
- **The line about live sessions no longer names the hat a direct session keeps.** The app does not
  know it — the sessions window says as much two lines below — and naming the hat worn right now was
  the app contradicting itself.
- **Smaller things a person notices.** Dialogs are the app's own windows, without the slot macOS
  keeps for an icon; both session lists lost their scrollbars and their cut-off rows; release notes
  wrap to the window instead of to the file they are written in; Settings opens on General, Hats,
  Auto-switch, Gateway in that order; and the log button moved to General, beside the version, where
  people look for it.
- **A request the gateway cannot forward is written to the log.** The count lived only in memory and
  died with the app, so a report of the gateway swallowing something left nothing to read.

## 0.1.0 — 2026-09-08

The first version published anywhere.

- **A parked hat keeps its own login alive.** An account you are not wearing sits in a slot no Claude
  Code ever reads, so the renewal its row used to promise could never arrive there: hours after a
  switch the hat had no usable token and no number, and putting it on was the only cure. Hats now
  mints a fresh token for it by itself, from the login already stored, and the row keeps a live
  reading the whole time. A hat whose stored login genuinely cannot be renewed any more says that
  instead, in its own words.
- **Auto-switch chooses on a number it can see.** Because a parked hat now carries a live reading, the
  hat put on is one whose remaining limit was actually read, not guessed at. Handing over to an
  account that turned out to be spent — or refused — is what that used to cost.
- **A refused hat stays refused until you sign in again.** Storing a hat's credential as it came off
  used to clear the mark that says the API turned it down, so a hat known to be dead could be picked
  by auto-switch minutes later and cost a sign-in. Only claiming a live login clears it now.
- **Settings is a window.** The gear opens one window with tabs — General, Gateway, Auto-switch and
  Hats — instead of replacing the popover's contents or opening a menu. A right click on the menu-bar
  mark opens the same window. Typing a port and clicking elsewhere no longer loses what you typed,
  which is what a popover that closes on focus loss did. Quit stays where it is: the power button at
  the foot of the popover, with `Cmd-Q` beside it.
- **The app stopped freezing after a long run.** Reading the list of running sessions waited for a
  process that had already been killed, with no deadline, and gave up a thread each time it happened.
  Enough of those and nothing was left to answer a click: the menu bar stayed up and the app stopped
  responding, while its own log filled with the same line. Every wait on that path now carries the
  deadline the operation already had.
- **A failed renewal is not retried on the next tick.** It waits, and the wait doubles, so an endpoint
  answering `429` is left alone instead of being asked every five minutes for as long as the app runs.
- **The credential paths refuse to be redirected elsewhere.** A request carrying a login now declines
  any redirect leaving the host, scheme and port it started at, rather than following it with the
  credential attached.
- **An answer the server could not have meant is refused rather than stored.** A login lifetime of
  zero, of a negative number, or large enough to overflow the stored date is turned away — one of
  those crashed the app outright, and another would have marked a hat expired the instant it was
  renewed.

- **The app is called Hats everywhere now.** The code carried the old `acc-switch` name long after the
  app stopped using it; the Swift module, the bundle identifier, the keychain slots and the markers
  written into the shell profile all say Hats. An installation made under the old name is adopted on
  first run and nothing has to be moved by hand. macOS ties the permission to control Terminal to the
  bundle identifier, so that one permission is asked for once more.
- **State moved out of `~/.claude`.** It used to sit in `~/.claude/state`, which belongs to Claude Code
  and is not a place for another program's files. Hats keeps its own state in
  `~/Library/Application Support/Hats` and moves what it finds in either older location on first run,
  leaving nothing behind.
- **The app has an icon**, and the release is a disk image you open and drag to Applications.
- **A hat whose token the API has refused stops counting as usable.** Health used to be read off the
  expiry date the stored credential claims, so a hat could look switchable while every new session
  under it failed to refresh. An observed 401 now outranks that date, and auto-switch will not put
  such a hat on.
- **Check for Updates** on the General tab of Settings asks GitHub for the newest release and offers
  the download.

- **A hat comes off only when its own limit is reached.** The app used to put the previous hat back the
  moment that hat's window reset, whatever the hat in use still had left — measured twice in one day,
  leaving hats with 93% and 78% of their five hours unspent. That rule is gone, along with the **Put the
  hat back on when the limit resets** switch, and the hat put on is now the first one whose own reading
  shows room, in the order you set. Coming back to a preferred account happens by itself: when the hat in
  use runs out, a window that has reset is simply a hat with room. When every hat is spent the app says
  so in its log instead of holding in silence.
- **Turning the gateway off asks first** when sessions are running through it. Quitting already asked and
  building already refused; the toggle in the panel closed the same listener without a word.
- **An automatic switch reaches the person it happened to.** Permission for notifications is asked
  whenever the switching policy would notify, not only in the moment the setting is switched on — where
  the policy was already on, it was never asked at all, so no notification could ever arrive. A banner
  drawn into a popover that is closing no longer counts as one somebody read. The switch log names the
  incoming hat's meters beside the worn hat's, which is why two true figures used to look contradictory.
- The operations log is written only by the app itself. Running the test suite used to append to it, and
  those lines read exactly like the app's own.
- **Only the real Claude Code decides which account file is live.** The app finds that out by reading
  the environment of the sessions running now, and it used to accept any process whose executable was
  named `claude` — so anything running as you could name the keychain slot and the account file a switch
  writes to, or stop every switch by disagreeing. It now requires the process to be Anthropic's signed
  binary; anything else is still listed as a session but gets no say in where a credential goes.
- **The gateway's two status paths answer only the loopback name they listen on**, so a web page cannot
  reach them by pointing a name of its own at 127.0.0.1. They also no longer publish whole session
  identifiers — the identifier is what consumes a session's one-shot notice that its account changed —
  and the sessions-at-risk answer reuses the reading it already has instead of scanning the process
  table once per request.
- **A switch refuses rather than guesses when it cannot see the running sessions.** The app reads the
  process table to find which account file the sessions running now actually read. When that read failed
  — it is given five seconds — the answer arrived as "no session is running", so the switch went ahead
  against the app's own environment and could leave a running session on the previous account. It now
  says so and refuses, and the reason is in the operations log.

- A switch no longer refuses when two CLI account files exist. Hats resolves the one file the CLI itself
  reads, and asks the sessions that are running which configuration home they were started with — an app
  launched from Finder cannot see a shell variable, so its own environment is the wrong place to look.
  Where the running sessions disagree it still refuses, and now names the homes they disagree about.
- The hat you are wearing says why its limits are blank instead of showing nothing. Activating a hat moves
  its parked credential into the live slot, and a parked token is routinely expired by then, so the hat
  whose usage matters most was the one with no number. Each reason has its own sentence, and the one
  that promises Claude Code will renew the token on its next request is shown only for the hat you are
  wearing — it is the only hat that has one.
- **Gateway** counts sessions, not credentials. Two sessions on one token used to be one number.
- The **Live sessions** window lists the sessions the relay has served beside the process list, and says
  plainly that the two answer different questions and need not agree: one is every Claude Code process
  alive now, the other is the 32 most recently seen sessions the relay has handled, ended ones included.
- The version at the foot of the General tab opens a window of every release and what changed — this file, carried
  inside the bundle. Packaging now refuses when a version the bundle has ever reported has no entry here,
  including a version bumped in the working tree but not yet committed.
- The interface no longer freezes while a sign-in is being watched. A tick used to make three subprocesses
  on the main thread, about a quarter of every second.
- After a switch or a capture, Hats asks the server whose credential now sits in the slot and records the
  answer. It used to read back a note it had written itself, which could only ever agree with itself.
- Building the app refuses to stop it while Claude Code sessions are reaching Claude through the relay,
  and names them. Stopping the app takes the relay with it, and a session holding the address in its own
  environment cannot be told otherwise.

- The Live sessions window closes when you click away from it. It used to stay until you found its close
  button, and there was no keyboard way out: this app has no Window menu, so `Cmd-W` reached nothing.
- Its minimise button is gone with the same change. A window that leaves when you look elsewhere cannot be
  kept for later, so the button was promising something it could not do.

- A quit button at the foot of the popover, beside the gear, and `Cmd-Q` while the popover is open. Quit
  was previously reachable only through the menu.
- It asks before quitting when Claude Code sessions are running, and says how many. Quitting stops the
  relay, so a session going through it cannot reach Claude until Hats is back or its shell is cleared.
- Signing in no longer blames the app bundle when it cannot close the sign-in window. macOS is now asked
  for permission at the moment the window has to be closed, with Terminal already running, instead of a
  moment before Terminal is launched — which used to fail every time on a machine that keeps Terminal shut.

- A right click or control-click on the menu-bar mark opens Settings directly.
- The install note tells you to quit Hats and delete the old app before putting the new one in. Replacing
  it in place does not launch, and the Gatekeeper step does not cure that.

- The delay before a running session follows a switch became the **Settle** field in the gateway panel. It
  was a fixed wait before, and the install note described it as fixed.

- The block Hats writes into your shell profile asks the relay first and only exports when it answers, so a
  shell opened while the app is off runs Claude directly.
- Changing the gateway port leaves running sessions alone. They stay on the old port until they end.
- The hat name in the menu bar and the blinking cursor became switches on the General tab of Settings.

- Renamed to Hats. The bundle identifier, the signing identity and the keychain service names stayed as
  they were, so this update kept every stored login and every permission already granted.

- First version handed to anyone: switch between paid Claude Code accounts from the menu bar, with each
  account's login kept ready to put on.
