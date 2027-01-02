export const DEFAULTS = {
  warn: 80,
  save: 90,
  after: 'offer_clear',
  drain: false,
  drainMinutes: 10,
}
export const ACTIONS = [
  'tell',
  'offer_clear',
  'offer_exit',
  'clear',
]
export const FILE_LIMIT = 64 * 1024
export const THRESHOLDS_FILE = 'window-thresholds.json'
export const STAGE_FOLDER = 'session-thresholds'
export const HATS_FOLDER = 'Library/Application Support/Hats'
export const NOTES_NAME = 'notes'
export const SNAPSHOT_FOLDER = 'stop-snapshots'
export const LIMIT_SAVE_PREFIX = 'limit-save-'
export const CHAIN_FILE_END = '.chain'
export const STOPPED = 'the session was stopped and nobody has sent input since'
export const REMOVED = 'the command was removed from the queue before it ran'
export const CLEAR_PAUSE_MS = 10 * 60 * 1000
export const SNAPSHOT_WAIT_MS = 2000
export const SNAPSHOT_STEP_MS = 100
export const HANDED_WAIT_MS = 5000
export const HANDED_STEP_MS = 200
export const IDLE_STEP_MS = 500
export const KEPT = {
  hookFailed: 'a plugin hook failed',
  draft: 'a draft is in the prompt',
  unexpected: 'unexpected input from Claude Code',
  afterSteps: 'own after-steps ran',
  stepsUnread: 'own steps could not be read',
  noSnapshot: 'background work could not be checked',
  noteUnread: 'the note could not be read',
  noteChanged: 'the note changed after this session wrote it',
  noteGiven: 'the note was already given to another session',
  noteExpired: 'the note is older than the term of the resume notes',
  noPlugin: 'the plugin files are not in place',
  handoffOff: 'HANDOFF_OFF=1 keeps the note from coming back after /clear',
  sessionChanged: 'the session changed',
  notCleared: 'the session did not change after /clear',
  windowOff: 'context thresholds are off in this session',
}
export const OTHER_INPUT_LINE = 'other input came after /clear, so the session does not go on by itself'
export const HOOK_FAILED_LINE =
  'a plugin hook failed, so the session does not go on by itself; the note is in context — type "continue"'
export const OTHER_SESSION_LINE =
  'another session is open, so the cleared one does not go on by itself; open it with /resume and type "continue"'
export const REASONS = {
  off: 'handoff is off',
  noMarker: 'no marker this turn',
  stale: 'stale marker',
  unreadable: 'unreadable marker',
  notRewritten: 'the note was not rewritten in this anchor',
  changed: 'the note changed after this session wrote it',
  hookFailed: 'a plugin hook failed',
  manual: 'manual',
  reloaded: 'plugin reloaded',
  sessionChanged: 'session changed',
  notStarted: 'the anchor command did not start a turn',
}
export const TRIGGERS = {
  restart: 'restart',
  threshold: 'threshold',
}
export const CHAIN_OUTCOMES = {
  continued: 'continued',
  notContinued: 'cleared-not-continued',
  notSent: 'cleared-not-sent',
  noteNotBack: 'cleared-note-not-back',
  otherInput: 'cleared-other-input',
  otherSession: 'cleared-other-session',
  draftAfter: 'cleared-draft',
  failedAfter: 'cleared-hook-failed',
  hookFailed: 'kept-hook-failed',
  draft: 'kept-draft',
  unexpected: 'kept-unexpected-input',
  afterSteps: 'kept-after-steps',
  stepsUnread: 'kept-steps-unread',
  noSnapshot: 'kept-work-unchecked',
  noteUnread: 'kept-note-unreadable',
  noteChanged: 'kept-note-changed',
  noteGiven: 'kept-note-given',
  noteExpired: 'kept-note-expired',
  noPlugin: 'kept-no-plugin-files',
  handoffOff: 'kept-handoff-off',
  sessionChanged: 'kept-session-changed',
  notCleared: 'kept-same-session',
  windowOff: 'kept-thresholds-off',
  input: 'kept-input',
  wakeUps: 'kept-wake-ups',
  missing: 'kept-work-not-in-note',
  stopped: 'kept-stopped',
  removed: 'kept-removed-from-queue',
  refused: 'kept-clear-refused',
  reloaded: 'kept-plugin-reloaded',
  notSaved: 'kept-not-saved',
}
export const FAILED_TURN = {
  refusal: 'the anchor turn was refused',
  error: 'the anchor turn ended in an error',
}

const SESSION_ID = /^[0-9A-Za-z_-]{1,128}$/
const STAMP = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})Z$/
const NOW_HEADING = /^##\s+(?:СЕЙЧАС(?![\p{L}\p{N}_])|[Nn][Oo][Ww]\s*(?:$|[—–:(,]|-\s|\d))/u
const HANDOFF_COMMAND = /^sh "([^"]*)\/scripts\/py\.sh" "([^"]*)\/scripts\/handoff\.py" (new|save)(?:\s|$)/
const STEPS_COMMAND = /^sh "([^"]*)\/scripts\/py\.sh" "([^"]*)\/scripts\/anchor-steps\.py"/
const SERVICE_NAMES = [
  'resume-index.md',
  'memory.md',
]
const MARKER_TEXT_FIELDS = [
  'started',
  'cwd',
  'note',
  'topic',
  'saved_at',
]
const MARKER_NONEMPTY_FIELDS = [
  'started',
  'cwd',
  'note',
]

const KEEP_DAYS = 30
const KEEP_RANGE = { low: 7, high: 365 }
const DAY_S = 24 * 60 * 60
const FUTURE_SPARE_S = 5 * 60
const PERCENT_RANGE = { low: 0, high: 100 }
const WARN_RANGE = { low: 10, high: 94 }
const SAVE_RANGE = { low: 11, high: 95 }
const MINUTES_RANGE = { low: 1, high: 60 }
const ROUND_RANGE = { low: 0, high: Number.MAX_SAFE_INTEGER }

const isWholeIn = (value, range) => Number.isInteger(value) && value >= range.low && value <= range.high

const isThresholdShape = (value, range) => value === null || isWholeIn(value, range)

export const isDrainMinutes = value => isWholeIn(value, MINUTES_RANGE)

export const getDrainFields = data => ({
  drain: data.drain === true,
  drainMinutes: isDrainMinutes(data.drain_minutes) ? data.drain_minutes : DEFAULTS.drainMinutes,
})

export const getPercent = usage => {
  const percent = usage?.context?.percent

  return isWholeIn(percent, PERCENT_RANGE) ? percent : null
}

export const findThresholds = text => {
  let data
  try {
    data = JSON.parse(text)
  } catch {
    return null
  }
  if (data === null || typeof data !== 'object' || Array.isArray(data)) return null
  const warn = data.warn_percent
  const save = data.save_percent
  if (!isThresholdShape(warn, WARN_RANGE) || !isThresholdShape(save, SAVE_RANGE)) return null
  if (warn !== null && save !== null && warn >= save) return null
  const after = ACTIONS.includes(data.after_save) ? data.after_save : 'tell'

  return { warn, save, after, ...getDrainFields(data) }
}

export const WINDOW_NEEDED = 1000000
export const WINDOW_BREAKDOWN = { breakdown: 'summary' }
export const WINDOW = {
  on: 'on',
  off: 'off',
  unchecked: 'unchecked',
}

export const createWindowCheck = () => ({ verdict: null, isDue: true, isFresh: false, running: null })

export const getHighest = thresholds => thresholds.save ?? thresholds.warn

const isCount = value => typeof value === 'number' && Number.isFinite(value)

const getOffCheck = compactAt => ({ verdict: WINDOW.off, compactAt })

export const findWindowCheck = (context, thresholds) => {
  const breakdown = context?.breakdown
  if (breakdown === null || typeof breakdown !== 'object' || !isCount(breakdown.rawMaxTokens)) return { verdict: WINDOW.unchecked }
  if (breakdown.isAutoCompactEnabled === false) return { verdict: WINDOW.on }
  if (isCount(context.window) && context.window < WINDOW_NEEDED) return { verdict: WINDOW.off, isModelSmall: true }
  const at = isCount(breakdown.autoCompactThreshold) ? breakdown.autoCompactThreshold : null
  if (breakdown.rawMaxTokens < WINDOW_NEEDED) return getOffCheck(at ?? breakdown.rawMaxTokens)
  const top = getHighest(thresholds)
  const isEarly = at !== null && isCount(context.window) && at < (context.window * top) / 100

  return isEarly ? getOffCheck(at) : { verdict: WINDOW.on }
}

const getThousands = tokens => `${Math.round(tokens / 1000)}k`

export const getWindowOffLine = (compactAt, top) =>
  `context thresholds are off in this session: Claude Code compacts it at about ${getThousands(compactAt)} tokens, ` +
  `before the ${top}% threshold. Run /autocompact 1000000 to compact at about 967k and use them again.`

export const WINDOW_MODEL_LINE =
  "context thresholds are off in this session: the model's window is under 1M tokens; use a 1M model to have them."

export const WINDOW_ON_LINE = 'context thresholds work again in this session.'

export const WINDOW_UNCHECKED_LINE =
  'the compaction window was not checked: Claude Code did not report it, so context thresholds work as before.'

export const WINDOW_OFF_REASON = 'context thresholds are off in this session'

export const isDrainOn = thresholds => thresholds.drain === true && thresholds.save !== null

export const createArm = () => ({ seenBelowLowest: false, warn: false, save: false, failures: 0 })

export const getLowest = thresholds => {
  const enabled = [
    thresholds.warn,
    thresholds.save,
  ].filter(value => value !== null)

  return enabled.length === 0 ? null : Math.min(...enabled)
}

export const setArm = (arm, reading) => {
  const { thresholds, percent } = reading
  const lowest = getLowest(thresholds)
  if (lowest === null) return
  if (percent < lowest) arm.seenBelowLowest = true
  if (!arm.seenBelowLowest) return
  if (thresholds.warn !== null && percent < thresholds.warn) arm.warn = true
  if (thresholds.save === null || percent >= thresholds.save) return
  arm.save = true
  arm.failures = 0
}

export const isWarnDue = (arm, reading) =>
  reading.thresholds.warn !== null && arm.warn && reading.percent >= reading.thresholds.warn

export const isSaveDue = (arm, reading) =>
  reading.thresholds.save !== null && arm.save && reading.percent >= reading.thresholds.save

export const isBelowSave = reading => reading !== null && reading.thresholds.save !== null && reading.percent < reading.thresholds.save

const getDrainAnchorPart = ({ thresholds, percent }) => {
  const later = `, or, while its background work runs, at the end of a later turn within ${thresholds.drainMinutes} min. `
  if (percent >= thresholds.save) return `It anchors itself at the end of this turn${later}`

  return `It anchors itself once it reaches ${thresholds.save}%: at the end of that turn${later}`
}

const getAnchorPart = ({ thresholds, percent }) => {
  if (thresholds.save === null) return ''
  if (isDrainOn(thresholds)) return getDrainAnchorPart({ thresholds, percent })
  if (percent >= thresholds.save) return 'It anchors itself at the end of this turn. '

  return `It anchors itself at the end of a turn once it reaches ${thresholds.save}%. `
}

export const DRAIN_WARNING =
  ' Drain is on: do not start subagents, workflows, monitors or background commands; ' +
  'they are refused until the session is asked to anchor.'

export const getWarningText = (reading, isPaused = false) =>
  `Hats context threshold: this session's context window is at ${reading.percent}% ` +
  `(warning threshold ${reading.thresholds.warn}%). ${isPaused ? '' : getAnchorPart(reading)}` +
  'Tell the user so in one short line in your reply, in their language, and go on with the task.' +
  (isDrainOn(reading.thresholds) && !isPaused ? DRAIN_WARNING : '')

export const getRequestLine = (percent, save) => `context ${percent}% (anchor threshold ${save}%) — anchoring this session.`

export const getSavedLine = ({ percent, save, after }) => {
  const line = `anchored at ${percent}% of the context window (threshold ${save}%).`
  if (after === 'offer_clear') return `${line} Type /clear to go on from the note in an empty context: the plugin gives it back.`
  if (after === 'offer_exit') return `${line} Type /exit and start claude again in this folder: the new session lists this note.`

  return line
}

export const getFailedLine = reason => `the session was not anchored: ${reason}. Say "anchor" to try again.`

export const CANCELLED_LINE = 'anchoring was cancelled before it started; the context was not saved.'

export const STOPPED_SAVED_LINE = 'anchoring was stopped; the note was saved.'

export const STOPPED_UNCHECKED_LINE =
  'anchoring was stopped; whether the note was saved could not be checked. Say "anchor" to save.'

export const getStoppedFailedLine = reason => `anchoring was stopped; the note was not saved: ${reason}. Say "anchor" to save.`

export const RELOADED_LINE = 'anchoring was not checked: the plugin reloaded. Say "anchor" to save again.'

export const getClearingLine = percent => `anchored at ${percent}% — clearing the context; the session goes on from its note.`

const NOT_BACK_REASONS = [
  KEPT.handoffOff,
  KEPT.noteGiven,
  KEPT.noteExpired,
  KEPT.noteUnread,
  KEPT.noPlugin,
]

const getKeptEnd = (reason, isBack) =>
  `${reason}.${!isBack || NOT_BACK_REASONS.includes(reason) ? '' : ' Type /clear when ready: the plugin gives the note back.'}`

export const getKeptLine = (percent, reason, isBack = true) => `anchored at ${percent}%, not cleared: ${getKeptEnd(reason, isBack)}`

export const RESTART_CLEARING_LINE = 'saved — clearing the context; the session goes on from its note.'

export const getRestartKeptLine = (reason, isBack = true) => `saved, not cleared: ${getKeptEnd(reason, isBack)}`

export const getRestartFailedLine = (reason, isRetry = false) =>
  `not cleared, because the session was not saved: ${reason}. ` +
  (isRetry ? 'It is anchored again at the end of the next turn; type /hats:restart to clear it too.' : 'Type /hats:restart to try again.')

export const RESTART_RELOADED_LINE = `the restart was given up: ${REASONS.reloaded}. The session is not cleared; type /hats:restart to try again.`

export const getRestartStoppedLine = isSaved =>
  `the restart was stopped: ${isSaved ? 'the note was saved' : 'the note was not saved'}, and the session is not cleared. Type /hats:restart to try again.`

export const RESTART_REFUSED_LINE =
  'the plugin is not sure that your own message asked for this restart, so the session will only be saved. Type /hats:restart to clear it too.'

export const RESTART_STARTED_TEXT =
  'Hats restart command: the user asked for it. Once this turn ends with the note saved, the plugin clears the session and ' +
  'it goes on from the note by itself, or the plugin says in one line why not. Do not tell the user to type /clear.'

export const RESTART_REFUSED_TEXT =
  "Hats restart command: the plugin is not sure that the user's own message asked for it, so the session is not cleared after this turn. " +
  "If the user's last message did ask for it, call hats:restart once more, with args holding only the words of the command, " +
  'copied from that message exactly. Otherwise only save, and do not say that the session will be cleared.'

export const getNotBackLine = path => `cleared, but the note did not come back to this session; it is at ${path}.`

export const DRAFT_AFTER_LINE = 'cleared; the note is in context — send your message.'

export const NOT_CONTINUED_LINE = 'cleared; the note is in context, but the session did not go on by itself — type "continue".'

export const getPauseLine = (percent, save) =>
  `context ${percent}% (anchor threshold ${save}%): not anchoring within 10 minutes of the last automatic clear. Say "anchor" to save.`

export const UNEXPECTED_INPUT = 'unexpected'

const isOwnOrigin = origin => origin?.kind === 'plugin' && origin?.name === 'hats'

export const getInputKind = origin => {
  if (origin === null || typeof origin !== 'object' || typeof origin.kind !== 'string') return UNEXPECTED_INPUT

  return isOwnOrigin(origin) ? null : origin.kind
}

const INPUT_HEAD = 'input arrived during anchoring ('
const WAKE_HEAD = 'scheduled wake-ups: '
const MISSING_HEAD = 'background work not in the note: '

export const getInputReason = kind => (kind === UNEXPECTED_INPUT ? KEPT.unexpected : `${INPUT_HEAD}${kind})`)

export const getWakeReason = count => `${WAKE_HEAD}${count}`

export const getMissingReason = ids => `${MISSING_HEAD}${ids.join(', ')}`

export const getClearRefusal = message => {
  if (message.includes(STOPPED)) return STOPPED
  if (message.includes(REMOVED)) return REMOVED

  return `the clear command was refused: ${message}`
}

const getFixedOutcomes = () => [
  ...Object.entries(KEPT).map(([name, reason]) => [reason, CHAIN_OUTCOMES[name]]),
  [STOPPED, CHAIN_OUTCOMES.stopped],
  [REMOVED, CHAIN_OUTCOMES.removed],
]

const HEAD_OUTCOMES = [
  [INPUT_HEAD, CHAIN_OUTCOMES.input],
  [WAKE_HEAD, CHAIN_OUTCOMES.wakeUps],
  [MISSING_HEAD, CHAIN_OUTCOMES.missing],
]

export const findKeptOutcome = reason => {
  const fixed = getFixedOutcomes().find(([text]) => text === reason)
  const headed = HEAD_OUTCOMES.find(([head]) => reason.startsWith(head))

  return (fixed ?? headed)?.[1] ?? CHAIN_OUTCOMES.refused
}

const getStepsRest = command => {
  const parts = typeof command === 'string' ? STEPS_COMMAND.exec(command) : null

  return parts === null ? '' : command.slice(parts[0].length)
}

const getStepsArguments = command =>
  getStepsRest(command)
    .split(/[|<>;&]/)[0]
    .split(/\s+/)
    .map(token => token.replace(/^["'\\]+/, ''))

export const hasStepsArgument = command => getStepsArguments(command).some(token => token.startsWith('-'))

export const isStepsApproval = command =>
  getStepsArguments(command).some(token => /^--approve(?:["'=]|$)/.test(token)) && !getStepsRest(command).includes('anchor-steps.py')

export const isStepsCommand = command => {
  const parts = typeof command === 'string' ? STEPS_COMMAND.exec(command) : null

  return parts !== null && parts[1] === parts[2]
}

export const findStepsOutcome = stdout => {
  const lines = typeof stdout === 'string' ? stdout.split('\n').map(line => line.trimEnd()) : []
  if (lines.includes('after anchor:')) return 'after'
  if (lines.some(line => line.startsWith('anchor-steps:'))) return 'unread'
  if (lines.includes('after anchor: none') || lines.includes('no own steps')) return 'none'

  return 'unread'
}

export const findStepsReason = outcomes => {
  if (outcomes.includes('after')) return KEPT.afterSteps
  if (outcomes.length === 0 || outcomes.includes('unread')) return KEPT.stepsUnread

  return null
}

const isTaskShape = task => task !== null && typeof task === 'object' && typeof task.id === 'string'

const getTaskText = value => (typeof value === 'string' ? value : '')

const getTaskFields = task => ({
  id: task.id,
  type: getTaskText(task.type),
  status: getTaskText(task.status),
  description: getTaskText(task.description),
})

const TEAMMATE = 'teammate'

const isSnapshotShape = (data, id) =>
  data !== null &&
  typeof data === 'object' &&
  data.session === id &&
  Number.isInteger(data.at_ms) &&
  typeof data.ok === 'boolean' &&
  Array.isArray(data.tasks) &&
  data.tasks.every(isTaskShape) &&
  isWholeIn(data.crons, ROUND_RANGE)

export const findSnapshot = (text, id) => {
  let data
  try {
    data = JSON.parse(text)
  } catch {
    return { kind: 'bad' }
  }
  if (!isSnapshotShape(data, id)) return { kind: 'bad' }

  return {
    kind: 'snapshot',
    at: data.at_ms,
    ok: data.ok,
    ids: data.tasks.filter(task => task.type !== TEAMMATE).map(task => task.id),
    crons: data.crons,
    tasks: data.tasks.map(getTaskFields),
  }
}

const getEscaped = text => text.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')

const isNamedIn = (text, id) => id !== '' && new RegExp(`(?<![\\p{L}\\p{N}_-])${getEscaped(id)}(?![\\p{L}\\p{N}_-])`, 'u').test(text)

export const findMissingIds = (text, ids) => ids.filter(id => !isNamedIn(text, id))

export const isBoxShape = box => box !== null && typeof box === 'object' && typeof box.text === 'string'

export const getHandedPath = markerPath => `${markerPath.slice(0, -'.json'.length)}.handed`

export const getHandedKey = marker => `${marker.saved_at}|${marker.note}`

export const getKeyPath = key => key.slice(key.indexOf('|') + 1)

export const findReceiver = (text, key) => {
  let data
  try {
    data = JSON.parse(text)
  } catch {
    return null
  }

  return data !== null && typeof data === 'object' && data.key === key && typeof data.session === 'string' ? data.session : null
}

export const isHandedTo = (text, handed) => findReceiver(text, handed.key) === handed.session

export const isSessionId = id => typeof id === 'string' && SESSION_ID.test(id)

export const getStamp = ms => `${new Date(ms).toISOString().slice(0, 19)}Z`

export const getStampSeconds = text => {
  const parts = typeof text === 'string' ? STAMP.exec(text) : null
  if (parts === null) return null
  const [year, month, day, hour, minute, second] = parts.slice(1).map(Number)
  const ms = Date.UTC(
    year,
    month - 1,
    day,
    hour,
    minute,
    second,
  )

  return Number.isNaN(ms) || getStamp(ms) !== text ? null : ms / 1000
}

export const isMarkerFresh = (savedAt, askedAtMs) => {
  const seconds = getStampSeconds(savedAt)

  return seconds !== null && seconds >= Math.floor(askedAtMs / 1000)
}

export const findKeepDays = text => {
  try {
    const days = JSON.parse(text)?.keep_notes_days

    return isWholeIn(days, KEEP_RANGE) ? days : KEEP_DAYS
  } catch {
    return KEEP_DAYS
  }
}

export const isInTerm = (savedAt, term) => {
  const seconds = getStampSeconds(savedAt)
  const age = seconds === null ? null : Math.floor(term.now / 1000) - seconds

  return age !== null && age >= -FUTURE_SPARE_S && age <= term.days * DAY_S
}

const isUsableText = value => typeof value === 'string' && value !== '' && !value.includes('\0')

export const isMarkerShape = marker =>
  marker !== null &&
  typeof marker === 'object' &&
  !Array.isArray(marker) &&
  Number.isInteger(marker.pid) &&
  MARKER_TEXT_FIELDS.every(field => typeof marker[field] === 'string') &&
  MARKER_NONEMPTY_FIELDS.every(field => isUsableText(marker[field]))

export const hasNowHeading = text => text.split('\n').some(line => NOW_HEADING.test(line))

export const findHandoffCommand = command => {
  const parts = typeof command === 'string' ? HANDOFF_COMMAND.exec(command) : null
  if (parts === null || parts[1] !== parts[2]) return null

  return parts[3]
}

export const findSaveOutcome = stdout => {
  const lines = typeof stdout === 'string' ? stdout.split('\n') : []
  const markers = lines.filter(line => line.startsWith('marker: '))
  if (markers.length > 0) return { kind: 'marker', path: markers[markers.length - 1].slice('marker: '.length).trim() }
  if (lines.some(line => line.startsWith('handoff is off'))) return { kind: 'off' }

  return null
}

export const findNewNote = stdout => {
  const path = typeof stdout === 'string' ? stdout.trim() : ''
  if (path === '' || path.includes('\n') || !path.startsWith('/') || !path.endsWith('.md')) return null

  return path
}

const getParent = path => path.slice(0, path.lastIndexOf('/'))

const getName = path => path.slice(path.lastIndexOf('/') + 1)

const isMemoryNote = (folder, memoryRoot) =>
  memoryRoot !== null && getName(folder) === 'memory' && getParent(getParent(folder)) === memoryRoot

const isOwnNotesNote = (folder, notesRoot) =>
  notesRoot !== null && getParent(folder) === notesRoot && /^[0-9a-f]{16}$/.test(getName(folder))

export const isNoteCandidate = (realPath, roots) => {
  if (typeof realPath !== 'string' || !realPath.startsWith('/') || !realPath.endsWith('.md')) return false
  if (SERVICE_NAMES.includes(getName(realPath).toLowerCase())) return false
  const folder = getParent(realPath)

  return isMemoryNote(folder, roots.memoryRoot) || isOwnNotesNote(folder, roots.notesRoot)
}

const getSingleSlashed = path => path.replace(/\/{2,}/g, '/')

export const isMarkerPlace = (path, stateFolder) =>
  typeof path === 'string' &&
  path.startsWith('/') &&
  path.endsWith('.json') &&
  getParent(getSingleSlashed(path)) === getSingleSlashed(stateFolder)

export const getNormalPath = path => {
  const parts = []
  for (const part of path.split('/')) {
    if (part === '..') parts.pop()
    if (part !== '' && part !== '.' && part !== '..') parts.push(part)
  }

  return `/${parts.join('/')}`
}

export const isMemoryLinkNote = note => {
  const { lexical, real } = note
  const folder = getParent(lexical)
  if (!lexical.endsWith('.md') || !real.endsWith('.md') || getName(folder) !== 'memory') return false
  if (SERVICE_NAMES.includes(getName(lexical).toLowerCase()) || SERVICE_NAMES.includes(getName(real).toLowerCase())) return false

  return note.memoryRoot !== null && note.projectsReal === note.memoryRoot && note.folderReal === getParent(real)
}

export const getMemoryLinkPaths = lexical => {
  const folder = getParent(lexical)

  return { folder, projects: getParent(getParent(folder)) }
}

export const getTurnFailure = reason => FAILED_TURN[reason] ?? `the anchor turn ended: ${reason}`

export const getRefusedReason = message => `the anchor command was refused: ${message}`

export const createPrevious = state => ({
  stage: state.stage,
  reason: state.reason,
  marker: state.marker,
  saveRound: state.saveRound,
  percent: state.percent,
  thresholds: state.thresholds,
  drainMinutes: state.drainMinutes,
  drain: state.drain,
  isSaveCounted: state.isSaveCounted,
})

export const findRefusalOutcome = (message, previous) => {
  if (!message.includes(STOPPED)) return { kind: 'failed', reason: getRefusedReason(message) }

  return { kind: 'stopped', fields: { ...previous }, isSaveArmed: true }
}

export const getSha256 = async text => {
  const bytes = new TextEncoder().encode(text)
  const digest = await crypto.subtle.digest('SHA-256', bytes)

  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('')
}

const findUnownedVerdict = note => {
  if (note.before === undefined || note.before === note.sha) return REASONS.notRewritten

  return typeof note.saved === 'string' && note.saved !== note.sha ? REASONS.changed : null
}

export const findNoteVerdict = note => {
  const isWritten = note.kind === 'file' && note.size > 0 && note.mtimeMs >= note.askedAtMs
  if (!isWritten || typeof note.text !== 'string' || !hasNowHeading(note.text)) return REASONS.notRewritten
  if (note.own === undefined) return findUnownedVerdict(note)
  if (note.before === undefined) return REASONS.notRewritten
  if (note.sha !== note.own) return REASONS.changed
  if (note.before !== 'absent' && note.before === note.sha) return REASONS.notRewritten

  return null
}

export const HATS_SILENT_STAGE = 'interrupted'

const getIsoStamp = ms => ((ms ?? null) === null ? null : new Date(ms).toISOString())

export const createStageRecord = (state, now) => ({
  session: state.id,
  cwd: state.cwd,
  stage: state.stage,
  warn_round: state.warnRound,
  save_round: state.saveRound,
  percent: state.stage === HATS_SILENT_STAGE ? null : state.percent,
  warn_percent: state.thresholds.warn,
  save_percent: state.thresholds.save,
  after_save: state.thresholds.after,
  drain_minutes: state.drainMinutes ?? null,
  reason: state.reason,
  marker: state.marker,
  at: getStamp(now),
  limits: state.limits ?? { five_hour: null, seven_day: null },
  save_reached: state.saveReached === true,
  seen_below: state.arm?.seenBelowLowest === true,
  save_armed: state.arm?.save === true,
  save_counted: state.isSaveCounted === true,
  save_failures: state.arm?.failures ?? 0,
  wait_until: getIsoStamp(state.drain?.deadline),
  saved_note: state.note ?? null,
  last_percent: state.seen?.percent ?? null,
  cleared_at: (state.clearedAt ?? null) === null ? null : getStamp(state.clearedAt),
  clear_trigger: state.clearTrigger ?? null,
  clear_checkpoint: state.clearCheckpoint ?? null,
  restart_asked: state.isRestarting === true,
})

const VOLATILE_FIELDS = [
  'at',
  'limits',
  'last_percent',
]

export const getRecordMark = record =>
  JSON.stringify(record, (name, value) => (VOLATILE_FIELDS.includes(name) ? undefined : value))

const UNSAVED_STAGES = [
  'warned',
  'waiting',
]

const isSaveOwed = data =>
  typeof data.save_armed === 'boolean'
    ? data.save_armed
    : UNSAVED_STAGES.includes(data.stage) && isWholeIn(data.save_percent, SAVE_RANGE)

const isSaveCounted = data => (typeof data.save_counted === 'boolean' ? data.save_counted : data.stage === 'waiting')

const findText = value => (typeof value === 'string' ? value : null)

const findWhole = (value, range) => (isWholeIn(value, range) ? value : null)

const NOTE_FIELDS = [
  'marker',
  'key',
  'sha',
]

const findSavedNote = value =>
  NOTE_FIELDS.every(field => isUsableText(value?.[field])) ? Object.fromEntries(NOTE_FIELDS.map(field => [field, value[field]])) : null

const findTime = value => {
  const ms = typeof value === 'string' ? Date.parse(value) : Number.NaN

  return Number.isNaN(ms) ? null : ms
}

export const findKept = data => {
  const clearedAt = getStampSeconds(data.cleared_at)

  return {
    reason: findText(data.reason),
    marker: findText(data.marker),
    thresholds: {
      ...DEFAULTS,
      warn: findWhole(data.warn_percent, WARN_RANGE),
      save: findWhole(data.save_percent, SAVE_RANGE),
      after: ACTIONS.includes(data.after_save) ? data.after_save : DEFAULTS.after,
    },
    drainMinutes: isDrainMinutes(data.drain_minutes) ? data.drain_minutes : null,
    isSeenBelow: data.seen_below === true || isSaveOwed(data),
    isSaveOwed: isSaveOwed(data),
    isSaveCounted: isSaveCounted(data),
    failures: findWhole(data.save_failures, ROUND_RANGE) ?? 0,
    waitUntil: findTime(data.wait_until),
    note: findSavedNote(data.saved_note),
    clearedAt: clearedAt === null ? null : clearedAt * 1000,
    clearTrigger: Object.values(TRIGGERS).includes(data.clear_trigger) ? data.clear_trigger : null,
    clearCheckpoint: findText(data.clear_checkpoint),
    isRestartAsked: data.restart_asked === true,
    lastPercent: findWhole(data.last_percent ?? data.percent, PERCENT_RANGE),
  }
}

export const findRounds = (text, id) => {
  let data
  try {
    data = JSON.parse(text)
  } catch {
    return null
  }
  if (data === null || typeof data !== 'object' || data.session !== id) return null
  if (!isWholeIn(data.warn_round, ROUND_RANGE) || !isWholeIn(data.save_round, ROUND_RANGE)) return null

  const percent = findWhole(data.percent, PERCENT_RANGE)

  return { warnRound: data.warn_round, saveRound: data.save_round, stage: data.stage, percent, saveReached: data.save_reached === true }
}
