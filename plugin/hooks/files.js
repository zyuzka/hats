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

export const setStage = (state, stage) => {
  state.stage = stage.stage
  state.reason = stage.reason ?? null
  state.marker = stage.marker ?? null
}

const getArmMark = state => [state.arm?.seenBelowLowest, state.arm?.save, state.isSaveCounted].map(value => value === true).join('|')

const NO_ARM_MARK = getArmMark({})

const queueWrite = write => {
  writes = writes.then(write).catch(() => {})

  return writes
}

export function queueStage($, state) {
  const record = {
    ...state,
    arm: { ...state.arm },
    clearedAt: lastClear?.id === state.id ? lastClear.at : null,
    limits: getLimitsRecord(state.limits ?? createLimits()),
  }
  setArmOnFile(state)

  return queueWrite(() => writeStage($, record))
}

export const setArmOnFile = state => {
  state.armOnFile = getArmMark(state)
}

export async function queueArm($, state) {
  if ((state.armOnFile ?? NO_ARM_MARK) !== getArmMark(state)) await queueStage($, state)
}

export const isPausedAfterClear = (now, id) =>
  lastClear !== null &&
  lastClear.id === id &&
  now >= lastClear.at &&
  now - lastClear.at < CLEAR_PAUSE_MS

export const forgetLastClear = () => {
  lastClear = null
}

export const takeLastClear = (id, at) => {
  if (at !== null && lastClear?.id !== id) lastClear = { id, at }
}

async function writeClear($, clear) {
  const { id, at, cwd } = clear
  const places = await findPlaces($, id)
  if (places === null) return
  const { folder, file } = await findKeptPlace($, places)
  const text = await findSmallText($, file)
  if (text === null || findRounds(text, id) === null) {
    await writeStage($, { id, cwd, stage: null, reason: null, marker: null, warnRound: 0, saveRound: 0, percent: null, thresholds: DEFAULTS, clearedAt: at })
    return
  }
  if (!(await isWritablePlace($, { folder, file }))) return
  await $.fs.write(file, `${JSON.stringify({ ...JSON.parse(text), cleared_at: getStamp(at) }, null, 1)}\n`)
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

function findUsage($) {
  return $.session.usage().catch(() => null)
}

function findBreakdownUsage($) {
  return $.session.usage(WINDOW_BREAKDOWN).then(
    usage => ({ usage, isAnswered: true }),
    () => ({ usage: null, isAnswered: false }),
  )
}

async function setWindowOff($, state) {
  const isWaiting = state.drain !== null && state.drain.isWaiting
  state.arm.save = false
  state.arm.warn = false
  state.pending = null
  state.drain = null
  state.isRestartOn = false
  if (!isWaiting) {
    await queueArm($, state)
    return
  }
  setStage(state, { stage: 'interrupted', reason: WINDOW_OFF_REASON })
  await queueStage($, state)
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
  if (check.verdict === WINDOW.off) await setWindowOff($, state)
  const line = getWindowLine(check, { previous, top: job.top })
  if (line !== null) tellUser($, line)
}

async function checkWindow($, state) {
  const thresholds = await findCurrentThresholds($)
  const top = thresholds === null ? null : getHighest(thresholds)
  if (top === null) {
    state.window.isDue = true
    return { usage: await findUsage($), thresholds }
  }
  const asked = await findBreakdownUsage($)
  const usage = asked.isAnswered ? asked.usage : await findUsage($)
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

  return state.window.running ?? { usage: await findUsage($), thresholds: undefined }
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

async function findKeptPlace($, places) {
  return (await $.fs.exists(places.stage.file).catch(() => true)) ? places.stage : places.own
}

export async function findStageFile($, id) {
  const places = await findPlaces($, id)
  if (places === null) return null
  const text = await findSmallText($, (await findKeptPlace($, places)).file)
  const rounds = text === null ? null : findRounds(text, id)

  if (rounds === null) return null
  const data = JSON.parse(text)

  return { ...rounds, ...findKept(data), limits: findLimits(data.limits) }
}

export async function isWritablePlace($, place) {
  const folder = await $.fs.stat(place.folder).catch(() => null)
  if (folder === null || folder.isLink || folder.kind !== 'dir') return false
  const own = await $.fs.stat(place.file).catch(() => null)

  return own === null || (!own.isLink && own.kind === 'file')
}

const isForHats = record => record.stage !== null || hasLimitEvent(record.limits)

export async function writeStage($, record) {
  const places = await findPlaces($, record.id)
  if (places === null) return
  const place = isForHats(record) ? places.stage : await findKeptPlace($, places)
  if (!(await isWritablePlace($, place))) return
  const now = await $.clock.now()
  await $.fs.write(place.file, `${JSON.stringify(createStageRecord(record, now), null, 1)}\n`)
}
