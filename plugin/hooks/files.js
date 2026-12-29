import {
  CLEAR_PAUSE_MS,
  DEFAULTS,
  FILE_LIMIT,
  HATS_FOLDER,
  NOTES_NAME,
  SNAPSHOT_FOLDER,
  STAGE_FOLDER,
  THRESHOLDS_FILE,
  WINDOW,
  WINDOW_BREAKDOWN,
  WINDOW_MODEL_LINE,
  WINDOW_OFF_REASON,
  WINDOW_ON_LINE,
  WINDOW_UNCHECKED_LINE,
  createStageRecord,
  findKept,
  findRounds,
  findThresholds,
  findWindowCheck,
  getHighest,
  getPercent,
  getRecordMark,
  getStamp,
  getWindowOffLine,
  getSha256,
  isSessionId,
} from './thresholds.js'
import {
  createLimits,
  findLimits,
  getLimitsRecord,
  hasLimitEvent,
} from './limit-rules.js'

const OWN_FILE_END = '-mod.json'

let writes = Promise.resolve()
let lastClear = null
const revisions = new Map()

export const setStage = (state, stage) => {
  state.stage = stage.stage
  state.reason = stage.reason ?? null
  state.marker = stage.marker ?? null
}

const queueWrite = write => {
  writes = writes.then(write).catch(() => {})

  return writes
}

const getRecord = state => ({
  ...state,
  arm: { ...state.arm },
  clearedAt: lastClear?.id === state.id ? lastClear.at : null,
  limits: getLimitsRecord(state.limits ?? createLimits()),
})

export const noteOnFile = (state, clearedAt) => {
  state.onFile = getRecordMark({ ...state, clearedAt })
}

export function queueStage($, state) {
  const record = getRecord(state)
  const mark = getRecordMark(record)

  return queueWrite(async () => {
    const isWritten = await writeStage($, record).catch(() => false)
    state.onFile = isWritten ? mark : null
  })
}

export async function queueChanged($, state) {
  if (state.onFile !== getRecordMark(getRecord(state))) await queueStage($, state)
}

export const isPausedAfterClear = (now, id) =>
  lastClear !== null &&
  lastClear.id === id &&
  now >= lastClear.at &&
  now - lastClear.at < CLEAR_PAUSE_MS

export const forgetLastClear = () => {
  lastClear = null
}

export const takeLastClear = (id, clear) => {
  const { at, now } = clear
  if (at !== null && at <= now && lastClear?.id !== id) lastClear = { id, at }
}

async function writeClear($, clear) {
  const { id, at, cwd } = clear
  const saved = await findSaved($, id)
  const blank = { id, cwd, stage: null, reason: null, marker: null, warnRound: 0, saveRound: 0, percent: null, thresholds: DEFAULTS }
  const record = saved === null ? createStageRecord(blank, at) : saved.data
  await writeRecord($, { ...record, cleared_at: getStamp(at) })
}

export function noteLastClear($, clear) {
  lastClear = { id: clear.id, at: clear.at }

  return queueWrite(() => writeClear($, clear))
}

export function tellUser($, text) {
  try {
    Promise.resolve($.ui.log(text)).catch(() => {})
  } catch {
    return
  }
}

export async function getHome($) {
  return (await $.env.get('HOME')) || null
}

const isAbsolutePath = value =>
  typeof value === 'string' &&
  value.startsWith('/') &&
  !value.includes('\0')

export async function getStateRoot($) {
  const override = await $.env.get('HATS_STATE_HOME')
  if (override) return isAbsolutePath(override) ? override : null
  const home = await getHome($)

  return home === null ? null : `${home}/${HATS_FOLDER}`
}

export async function getNotesRoot($) {
  const root = await getStateRoot($)

  return root === null ? null : `${root}/${NOTES_NAME}`
}

export async function getConfigRoot($) {
  const custom = await $.env.get('CLAUDE_CONFIG_DIR')
  const home = await getHome($)
  if (!custom || custom.includes('\0')) return home === null ? null : `${home}/.claude`
  const isHomeRelative = (custom === '~' || custom.startsWith('~/')) && home !== null
  const path = isHomeRelative ? `${home}${custom.slice(1)}` : custom
  if (!path.startsWith('/')) return home === null ? null : `${home}/.claude`

  return path.replace(/\/+$/, '') || '/'
}

export async function findRealPath($, path) {
  const stat = await $.fs.stat(path, { resolve: true }).catch(() => null)

  return stat?.realPath ?? null
}

export async function findTargetPath($, path) {
  if (typeof path !== 'string' || !path.startsWith('/')) return null
  const own = await findRealPath($, path)
  if (own !== null) return own
  const cut = path.lastIndexOf('/')
  const folder = await findRealPath($, path.slice(0, cut) || '/')

  return folder === null ? null : `${folder.replace(/\/$/, '')}/${path.slice(cut + 1)}`
}

export async function findTextState($, path) {
  const stat = await $.fs.stat(path).catch(() => null)
  if (stat === null) return (await $.fs.exists(path).catch(() => true)) ? null : 'absent'
  const text = stat.kind === 'file' ? await $.fs.read(path).catch(() => null) : null

  return text === null ? null : getSha256(text)
}

export async function findSmallText($, path) {
  const stat = await $.fs.stat(path).catch(() => null)
  if (stat === null || stat.isLink || stat.kind !== 'file' || stat.size > FILE_LIMIT) return null

  return $.fs.read(path).catch(() => null)
}

export async function findCurrentThresholds($) {
  const root = await getStateRoot($)
  if (root === null) return { ...DEFAULTS }
  const path = `${root}/${THRESHOLDS_FILE}`
  if (!(await $.fs.exists(path).catch(() => true))) return { ...DEFAULTS }
  const text = await findSmallText($, path)

  return text === null ? null : findThresholds(text)
}

async function isOpen($, id) {
  return (await $.session.id().catch(() => null)) === id
}

async function findUsage($, state) {
  const usage = await $.session.usage().catch(() => null)

  return (await isOpen($, state.id)) ? usage : null
}

function findBreakdownUsage($) {
  return $.session.usage(WINDOW_BREAKDOWN).then(
    usage => ({ usage, isAnswered: true }),
    () => ({ usage: null, isAnswered: false }),
  )
}

function setWindowOff(state) {
  if (state.drain?.isWaiting === true) setStage(state, { stage: 'interrupted', reason: WINDOW_OFF_REASON })
  state.arm.save = false
  state.arm.warn = false
  state.pending = null
  state.drain = null
  state.isRestartOn = false
}

const getWindowLine = (check, job) => {
  if (check.verdict === WINDOW.off && check.isModelSmall === true) return WINDOW_MODEL_LINE
  if (check.verdict === WINDOW.off) return getWindowOffLine(check.compactAt, job.top)
  if (check.verdict === WINDOW.unchecked) return WINDOW_UNCHECKED_LINE

  return job.previous === WINDOW.off ? WINDOW_ON_LINE : null
}

async function noteWindowCheck($, state, job) {
  const { check } = job
  const previous = state.window.verdict
  state.window.verdict = check.verdict
  if (previous === check.verdict) return
  if (check.verdict === WINDOW.off) {
    setWindowOff(state)
    await queueChanged($, state)
  }
  const line = getWindowLine(check, { previous, top: job.top })
  if (line !== null) tellUser($, line)
}

async function checkWindow($, state) {
  const thresholds = await findCurrentThresholds($)
  const top = thresholds === null ? null : getHighest(thresholds)
  if (top === null) {
    state.window.isDue = true
    return { usage: await findUsage($, state), thresholds }
  }
  const asked = await findBreakdownUsage($)
  const usage = asked.isAnswered ? asked.usage : await findUsage($, state)
  if (!(await isOpen($, state.id))) {
    state.window.isDue = true
    return { usage: null, thresholds }
  }
  const check = findWindowCheck(usage?.context, thresholds)
  const isKept = check.verdict === WINDOW.unchecked && (state.window.verdict === WINDOW.on || state.window.verdict === WINDOW.off)
  if (!isKept) await noteWindowCheck($, state, { check, top })

  return { usage, thresholds }
}

function startCheck($, state) {
  const { window } = state
  window.isDue = false
  const check = Promise.resolve(window.running)
    .catch(() => {})
    .then(() => checkWindow($, state))
  const setEnded = () => {
    if (window.running === check) window.running = null
  }
  window.running = check
  check.then(setEnded, () => {
    window.isDue = true
    setEnded()
  })

  return check
}

async function findChecked($, state) {
  if (state.window.isDue) return startCheck($, state)

  return state.window.running ?? { usage: await findUsage($, state), thresholds: undefined }
}

export const isWindowOff = state => state?.window?.verdict === WINDOW.off

export const markWindowDue = state => {
  state.window.isDue = true
  state.window.isFresh = true
}

export const markTurnStart = state => {
  if (!state.window.isFresh) state.window.isDue = true
  state.window.isFresh = false
}

export async function findReading($, state) {
  const checked = await findChecked($, state)
  if (isWindowOff(state)) return null
  const percent = getPercent(checked.usage)
  if (percent === null) return null
  const thresholds = checked.thresholds === undefined ? await findCurrentThresholds($) : checked.thresholds

  return thresholds === null ? null : { thresholds, percent }
}

async function findPlaces($, id) {
  const root = await getStateRoot($)
  if (root === null || !isSessionId(id)) return null
  const stages = `${root}/${STAGE_FOLDER}`
  const own = `${root}/${SNAPSHOT_FOLDER}`

  return {
    stage: { folder: stages, file: `${stages}/${id}.json` },
    own: { folder: own, file: `${own}/${id}${OWN_FILE_END}` },
  }
}

async function findSavedAt($, place, id) {
  const text = await findSmallText($, place.file)
  const rounds = text === null ? null : findRounds(text, id)
  if (rounds === null) return null
  const data = JSON.parse(text)

  return { data, rounds, kept: findKept(data) }
}

const isNewer = (own, stage) => stage === null || (stage.kept.revision !== null && (own.kept.revision ?? 0) > stage.kept.revision)

async function findSaved($, id) {
  const places = await findPlaces($, id)
  if (places === null) return null
  const stage = await findSavedAt($, places.stage, id)
  const own = await findSavedAt($, places.own, id)

  return own !== null && isNewer(own, stage) ? own : stage
}

const noteRevision = (id, revision) => {
  revisions.set(id, Math.max(revisions.get(id) ?? 0, revision ?? 0))
}

export async function findStageFile($, id) {
  const saved = await findSaved($, id)
  if (saved === null) return null
  noteRevision(id, saved.kept.revision)

  return { ...saved.rounds, ...saved.kept, limits: findLimits(saved.data.limits) }
}

export async function isWritablePlace($, place) {
  const folder = await $.fs.stat(place.folder).catch(() => null)
  if (folder === null || folder.isLink || folder.kind !== 'dir') return false
  const own = await $.fs.stat(place.file).catch(() => null)

  return own === null || (!own.isLink && own.kind === 'file')
}

async function writeAt($, place, text) {
  if (!(await isWritablePlace($, place))) return false

  return $.fs.write(place.file, text).then(() => true, () => false)
}

const isForHats = record => record.stage !== null || hasLimitEvent(record.limits)

async function writeRecord($, record) {
  const id = record.session
  const places = await findPlaces($, id)
  if (places === null) return false
  noteRevision(id, record.revision)
  const revision = revisions.get(id) + 1
  revisions.set(id, revision)
  const text = `${JSON.stringify({ ...record, revision }, null, 1)}\n`
  const isStageFirst = isForHats(record) || (await $.fs.exists(places.stage.file).catch(() => true))
  if (isStageFirst && (await writeAt($, places.stage, text))) return true

  return writeAt($, places.own, text)
}

export async function writeStage($, record) {
  return writeRecord($, createStageRecord(record, await $.clock.now()))
}
