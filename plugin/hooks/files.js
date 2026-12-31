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
  findKeepDays,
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
export const UNREAD = Symbol('unread')

let writes = Promise.resolve()
let lastClear = null

export const setStage = (state, stage) => {
  state.stage = stage.stage
  state.reason = stage.reason ?? null
  state.marker = stage.marker ?? null
}

const queueWrite = write => {
  writes = writes.then(write).catch(() => {})

  return writes
}

const createRecord = (state, clearedAt) =>
  createStageRecord({ ...state, clearedAt, limits: getLimitsRecord(state.limits ?? createLimits()) }, 0)

const findRecord = state => createRecord(state, lastClear?.id === state.id ? lastClear.at : null)

const isStillPastSave = ({ saveReached, seen }) =>
  saveReached === true &&
  seen.percent !== null &&
  seen.thresholds.save !== null &&
  seen.percent >= seen.thresholds.save

const getMark = (state, record) => `${isStillPastSave(state)}|${getRecordMark(record)}`

export async function queueStage($, state) {
  if (state.isUnread) return
  const record = findRecord(state)
  const mark = getMark(state, record)
  state.queued = mark
  await queueWrite(async () => {
    const isWhole = await writeRecord($, record).catch(() => false)
    if (!isWhole && state.queued === mark) state.queued = null
  })
}

export async function queueChanged($, state) {
  if (state.queued !== getMark(state, findRecord(state))) await queueStage($, state)
}

export const isPausedAfterClear = (now, id) =>
  lastClear !== null &&
  lastClear.id === id &&
  now >= lastClear.at &&
  now - lastClear.at < CLEAR_PAUSE_MS

export const forgetLastClear = () => {
  lastClear = null
}

export const noteLoaded = (state, job) => {
  const { at, now } = job
  state.isUnread = false
  state.queued = getMark(state, createRecord(state, at))
  if (at !== null && at <= now && lastClear?.id !== state.id) lastClear = { id: state.id, at }
}

export function noteLastClear($, clear) {
  lastClear = clear
  const record = { session: clear.id, warn_round: 0, save_round: 0, cleared_at: getStamp(clear.at) }

  return queueWrite(async () => {
    if ((await findStageFile($, clear.id)) === null) await writeRecord($, record)
  })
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

export async function getKeepDays($) {
  const root = await getStateRoot($)

  return findKeepDays(root === null ? null : await findSmallText($, `${root}/${THRESHOLDS_FILE}`))
}

async function isOpen($, id) {
  return (await $.session.id().catch(() => null)) === id
}

export async function findUsage($, state) {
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

export async function findRecordText($, path) {
  const stat = await $.fs.stat(path).catch(() => null)
  if (stat === null) return (await $.fs.exists(path).catch(() => true)) ? UNREAD : null
  if (stat.isLink || stat.kind !== 'file' || stat.size > FILE_LIMIT) return null

  return $.fs.read(path).catch(() => UNREAD)
}

async function findSavedAt($, place, id) {
  const text = await findRecordText($, place.file)
  if (text === UNREAD) return UNREAD
  const rounds = text === null ? null : findRounds(text, id)
  if (rounds === null) return null
  const data = JSON.parse(text)

  return { ...rounds, ...findKept(data), limits: findLimits(data.limits) }
}

export async function findStageFile($, id) {
  const places = await findPlaces($, id)
  if (places === null) return null

  return (await findSavedAt($, places.own, id)) ?? findSavedAt($, places.stage, id)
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

const isForHats = record => (record.stage ?? null) !== null || hasLimitEvent(record.limits)

export async function writeRecord($, record) {
  const places = await findPlaces($, record.session)
  if (places === null) return false
  const text = `${JSON.stringify({ ...record, at: getStamp(await $.clock.now()) }, null, 1)}\n`
  const isKept = await writeAt($, places.own, text)
  const isCopied = isForHats(record) || (await $.fs.exists(places.stage.file).catch(() => true))

  return (!isCopied || (await writeAt($, places.stage, text))) && isKept
}
