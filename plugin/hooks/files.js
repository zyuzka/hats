import {
  DEFAULTS,
  FILE_LIMIT,
  HATS_FOLDER,
  NOTES_NAME,
  STAGE_FOLDER,
  THRESHOLDS_FILE,
  WINDOW,
  WINDOW_BREAKDOWN,
  WINDOW_MODEL_LINE,
  WINDOW_OFF_REASON,
  WINDOW_ON_LINE,
  WINDOW_UNCHECKED_LINE,
  createStageRecord,
  findRounds,
  findThresholds,
  findWindowCheck,
  getHighest,
  getPercent,
  getWindowOffLine,
  getSha256,
  isSessionId,
} from './thresholds.js'
import {
  createLimits,
  findLimits,
  getLimitsRecord,
} from './limit-rules.js'

let writes = Promise.resolve()

export const setStage = (state, stage) => {
  state.stage = stage.stage
  state.reason = stage.reason ?? null
  state.marker = stage.marker ?? null
}

export function queueStage($, state) {
  const record = { ...state, limits: getLimitsRecord(state.limits ?? createLimits()) }
  writes = writes.then(() => writeStage($, record)).catch(() => {})

  return writes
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
  if (!isWaiting) return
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
  if (top === null) return { usage: await findUsage($), thresholds }
  state.window.isDue = false
  const asked = await findBreakdownUsage($)
  const usage = asked.isAnswered ? asked.usage : await findUsage($)
  const check = findWindowCheck(usage?.context, thresholds)
  const isKept = check.verdict === WINDOW.unchecked && (state.window.verdict === WINDOW.on || state.window.verdict === WINDOW.off)
  if (!isKept) await noteWindowCheck($, state, { check, top })

  return { usage, thresholds }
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
  const checked = state.window.isDue ? await checkWindow($, state) : { usage: await findUsage($), thresholds: undefined }
  if (isWindowOff(state)) return null
  const percent = getPercent(checked.usage)
  if (percent === null) return null
  const thresholds = checked.thresholds === undefined ? await findCurrentThresholds($) : checked.thresholds

  return thresholds === null ? null : { thresholds, percent }
}

export async function findStageFile($, id) {
  const root = await getStateRoot($)
  if (root === null || !isSessionId(id)) return null
  const text = await findSmallText($, `${root}/${STAGE_FOLDER}/${id}.json`)
  const rounds = text === null ? null : findRounds(text, id)

  return rounds === null ? null : { ...rounds, limits: findLimits(JSON.parse(text).limits) }
}

export async function isWritablePlace($, place) {
  const folder = await $.fs.stat(place.folder).catch(() => null)
  if (folder === null || folder.isLink || folder.kind !== 'dir') return false
  const own = await $.fs.stat(place.file).catch(() => null)

  return own === null || (!own.isLink && own.kind === 'file')
}

export async function writeStage($, record) {
  if (!isSessionId(record.id)) return
  const root = await getStateRoot($)
  if (root === null) return
  const folder = `${root}/${STAGE_FOLDER}`
  const file = `${folder}/${record.id}.json`
  if (!(await isWritablePlace($, { folder, file }))) return
  const now = await $.clock.now()
  await $.fs.write(file, `${JSON.stringify(createStageRecord(record, now), null, 1)}\n`)
}
