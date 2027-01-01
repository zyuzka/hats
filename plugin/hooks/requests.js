import {
  CANCELLED_LINE,
  CHAIN_OUTCOMES,
  REASONS,
  RESTART_REFUSED_LINE,
  RESTART_REFUSED_TEXT,
  RESTART_STARTED_TEXT,
  RESTART_WAITING_LINE,
  STOPPED_SAVED_LINE,
  STOPPED_UNCHECKED_LINE,
  WINDOW_OFF_REASON,
  createPrevious,
  findRefusalOutcome,
  getInputReason,
  getPauseLine,
  getRequestLine,
  getRestartLostLine,
  getRestartStoppedLine,
  getSavedLine,
  getStoppedFailedLine,
  getTurnFailure,
  isBelowSave,
  isDrainOn,
  isSaveDue,
  isWarnDue,
  setArm,
} from './thresholds.js'
import {
  findReading,
  isPausedAfterClear,
  isWindowOff,
  queueChanged,
  queueStage,
  setStage,
  tellUser,
} from './files.js'
import {
  findAskedNote,
  findVerdict,
} from './anchor-check.js'
import {
  UNCHECKED_LINE,
  countSaveRound,
  findFreshSnapshot,
  findListText,
  findWaitLine,
  getHolderCount,
  getWindowDeadlines,
  holdWindow,
  isRoundPassed,
  isSnapshotGood,
  setPaused,
  setReading,
  settleRound,
} from './drain.js'
import {
  forgetCounted,
  forgetReleased,
} from './drain-release.js'
import {
  findPlan,
  getLiveDeadlines,
  setLimitWaiting,
  settleLimitWaits,
} from './limit-drain.js'
import {
  failRequest,
  fireWarning,
} from './stages.js'
import {
  TASK_NOTICE,
  endClearBeforeRun,
  forgetInputs,
  getForeignReason,
  startClear,
  watchInputs,
} from './clear-chain.js'
import {
  isNoteSaved,
  noteSaveReached,
  settleRestart,
} from './restart.js'
import {
  findLimitAsks,
  findLimitView,
  noteLimitSaves,
  setAskFailed,
  setAsked,
  setAskedBack,
} from './limits.js'
import {
  getLimitRequestLine,
  getLimitSavedLine,
  isLimitAskDue,
} from './limit-rules.js'
import {
  createMark,
  getLaterKind,
  isMarkLost,
} from './restart-ask.js'
import { noteRestartEnd } from './chain-log.js'

let getCurrent = () => null
let requestCount = 0
let arrival = { isNotice: false, isAnchor: false }

export const setCurrentGetter = getter => {
  getCurrent = getter
}

export const isCurrent = state => getCurrent() === state

export const noteNoticeArrival = e => {
  if (e.origin?.kind === TASK_NOTICE && e.turnId === undefined) arrival.isNotice = true
}

export const noteAnchorArrival = e => {
  if (e.turnId === undefined) arrival.isAnchor = true
}

const bindRequest = (request, job) => {
  if (request === null || !request.isSubmitted || request.turnId !== null) return false
  request.turnId = job.turnId
  request.isNoticeTurn = job.isNoticeTurn

  return true
}

export const bindTurn = (state, turnId) => {
  const isNoticeTurn = arrival.isNotice && !arrival.isAnchor
  arrival = { isNotice: false, isAnchor: false }
  const { mark, request } = state
  if (mark?.hasArrived && !isNoticeTurn) return true
  const isAnchorTurn = bindRequest(request, { turnId, isNoticeTurn })
  if (mark !== null && !isNoticeTurn && !isAnchorTurn) mark.turnId = turnId

  return false
}

async function isChainAlive($, job) {
  return isCurrent(job.state) && job.state.request === job.request && (await $.session.id()) === job.request.sessionId
}

const setWindowSaved = (state, reading) => {
  state.arm.save = false
  if (isWarnDue(state.arm, reading)) state.arm.warn = false
  state.pending = null
  setReading(state, reading)
  state.drain = null
}

const setNote = (state, job) => {
  state.note = isBelowSave(job.reading) ? null : job.turn.note
}

const countWindow = (state, job) => {
  const { request, reading, now } = job
  setNote(state, job)
  if (reading === null || !isSaveDue(state.arm, reading)) return
  setWindowSaved(state, reading)
  if (request.isWindow) return
  if (!isPausedAfterClear(now, state.id)) state.saveReached = true
  countSaveRound(state)
  request.isWindow = true
  request.percent = reading.percent
  request.save = reading.thresholds.save
  request.after = reading.thresholds.after
}

async function findTurnVerdict($, job) {
  const { request, reason, turn } = job
  if (reason !== 'answer' && reason !== 'aborted') return getTurnFailure(reason)
  if (request.hasHookFailed) return REASONS.hookFailed

  return findVerdict($, { turn, askedAt: request.askedAt, asked: request.asked })
}

const UNCHECKED_VERDICTS = [
  REASONS.noMarker,
  REASONS.unreadable,
  REASONS.hookFailed,
]

const getStoppedLine = verdict => {
  if (verdict === null) return STOPPED_SAVED_LINE
  if (UNCHECKED_VERDICTS.includes(verdict)) return STOPPED_UNCHECKED_LINE

  return getStoppedFailedLine(verdict)
}

const setAbortedSaved = (state, job) => {
  const { request, counted, now } = job
  setAsked(counted, now)
  countWindow(state, job)
  forgetCounted(state, { isWindow: request.isWindow, kinds: [...request.limits, ...counted].map(item => item.kind) })
}

const getStoppedEnd = (verdict, turn) =>
  verdict === null ? { outcome: CHAIN_OUTCOMES.stopped, checkpoint: turn.checkpoint } : { outcome: CHAIN_OUTCOMES.notSaved }

async function finishAborted($, job) {
  const { state, request, verdict, counted, now } = job
  state.request = null
  if (verdict === null) setAbortedSaved(state, job)
  if (verdict !== null) setAskFailed(request.limits)
  if (request.isWindow) setStage(state, { stage: 'interrupted' })
  if (request.restart !== null) await noteRestartEnd($, state, getStoppedEnd(verdict, job.turn))
  await queueStage($, state)
  const limits = [
    ...request.limits,
    ...counted,
  ]
  if (verdict === null) await noteLimitSaves($, { items: limits, now })
  if (verdict === null && limits.length > 0) tellUser($, getLimitSavedLine(limits, now))
  tellUser($, request.restart === null ? getStoppedLine(verdict) : getRestartStoppedLine(verdict === null))
}

const setRequestSaved = (state, marker) => {
  if (!isWindowOff(state)) {
    setStage(state, { stage: 'saved', marker })
    return
  }
  setStage(state, { stage: 'interrupted', reason: WINDOW_OFF_REASON })
}

export async function finishRequest($, job) {
  const { state, reason, turn, reading } = job
  const request = state.request
  if (request === null || request.turnId !== job.turnId) return
  if (request.isNoticeTurn) {
    request.turnId = null
    request.isNoticeTurn = false
    return
  }
  const verdict = await findTurnVerdict($, { request, reason, turn })
  const counted = verdict === null ? await findLimitAsks($, state) : []
  const now = await $.clock.now()
  if (!(await isChainAlive($, { state, request }))) return
  if (reason === 'aborted') {
    await finishAborted($, { state, request, verdict, counted, turn, reading, now })
    return
  }
  if (verdict !== null) {
    await failRequest($, { state, reason: verdict })
    return
  }
  state.request = null
  setAsked(counted, now)
  countWindow(state, { request, turn, reading, now })
  forgetCounted(state, { isWindow: request.isWindow, kinds: [...request.limits, ...counted].map(item => item.kind) })
  if (request.isWindow) setRequestSaved(state, turn.save.path)
  if (request.restart !== null) setStage(state, { stage: 'saved', marker: turn.save.path })
  await queueStage($, state)
  const limits = [
    ...request.limits,
    ...counted,
  ]
  await noteLimitSaves($, { items: limits, now })
  if (limits.length > 0) tellUser($, getLimitSavedLine(limits, now))
  if (state.mark !== null && (request.restart !== null || request.isWindow)) {
    state.isRestarting = false
    tellUser($, RESTART_WAITING_LINE)
    return
  }
  if (request.restart !== null) {
    await startClear($, { state, request, turn })
    return
  }
  if (!request.isWindow || (isWindowOff(state) && limits.length > 0)) return
  if (request.after === 'clear' && !isWindowOff(state)) {
    await startClear($, { state, request, turn })
    return
  }
  tellUser($, getSavedLine(request))
}

export async function onRunDone($, job) {
  if (job.request.isRaised || !(await isChainAlive($, job))) return
  await failRequest($, { state: job.state, reason: REASONS.notStarted })
}

export async function onRunRefused($, job) {
  const { state, request, error } = job
  if (!(await isChainAlive($, { state, request }))) return
  const outcome = findRefusalOutcome(String(error?.message ?? error), request.previous)
  if (outcome.kind === 'failed') {
    await failRequest($, { state, reason: outcome.reason })
    return
  }
  setRefusedBack(state, { request, outcome })
  await queueStage($, state)
  tellUser($, CANCELLED_LINE)
}

export const setRefusedBack = (state, job) => {
  const { request, outcome } = job
  state.request = null
  setAskedBack(request.limits, state.limits)
  if (!request.isWindow) return
  Object.assign(state, outcome.fields)
  state.arm.save = outcome.isSaveArmed
}

const createRequest = (state, job) => {
  requestCount += 1
  const { reading, isWindow } = job

  return {
    n: requestCount,
    sessionId: state.id,
    askedAt: 0,
    isWindow,
    percent: isWindow ? reading.percent : null,
    save: isWindow ? reading.thresholds.save : null,
    after: isWindow ? reading.thresholds.after : null,
    limits: job.limits,
    turnId: null,
    isRaised: false,
    isSubmitted: false,
    isNoticeTurn: false,
    hasHookFailed: false,
    restart: null,
    previous: isWindow ? createPrevious(state) : null,
  }
}

const getRequestItems = limits => limits.map(item => ({ kind: item.kind, percent: item.episode.percent, save: item.episode.save }))

async function askToAnchor($, job) {
  const { state, reading, isWindow, limits } = job
  const askedAt = await $.clock.now()
  const asked = await findAskedNote($)
  if (!isCurrent(state) || state.request !== null) return
  const request = createRequest(state, job)
  request.askedAt = askedAt
  request.asked = asked
  request.list = job.list ?? null
  setAsked(limits, askedAt)
  forgetReleased(state)
  if (isWindow) {
    state.arm.save = false
    state.arm.warn = false
    state.pending = null
    countSaveRound(state)
    state.isSaveCounted = false
    setReading(state, reading)
    request.round = state.drain
    state.drain = null
    setStage(state, { stage: 'requested' })
  }
  state.request = request
  state.nearestWait = null
  watchInputs()
  await queueStage($, state)
  if (limits.length > 0) tellUser($, getLimitRequestLine(getRequestItems(limits)))
  if (isWindow) tellUser($, getRequestLine(reading.percent, reading.thresholds.save))
  $.command.run({ command: 'hats:anchor' })
    .then(() => onRunDone($, { state, request }), error => onRunRefused($, { state, request, error }))
    .catch(() => {})
}

const setRestart = (state, message) => {
  state.request.restart = { message }
  state.isRestarting = true
  state.turn.notice = RESTART_STARTED_TEXT
}

async function createRestart($, state) {
  const { turn } = state
  const askedAt = await $.clock.now()
  const asked = await findAskedNote($)
  if (!isCurrent(state) || state.turn !== turn) return false
  const request = state.request ?? createRequest(state, { reading: null, isWindow: false, limits: [] })
  state.request = {
    ...request,
    askedAt,
    asked,
    list: request.list ?? null,
    turnId: turn.id,
    isRaised: true,
    isSubmitted: true,
    isNoticeTurn: false,
    hasHookFailed: false,
  }

  return true
}

export async function startMarked($, state) {
  const { mark } = state
  state.mark = null
  if (state.request?.turnId !== state.turn.id && !(await createRestart($, state))) return
  setRestart(state, mark.message)
  await queueChanged($, state)
}

export async function startWord($, state, word) {
  const { request, turn } = state
  if (request?.turnId === turn.id) {
    if (word.hasSetForeign) forgetInputs(getLaterKind())
  } else {
    await endClearBeforeRun($, getInputReason(word.kind))
    if (!(await createRestart($, state))) return
    watchInputs(getLaterKind())
  }
  setRestart(state, word.message)
  await queueChanged($, state)
}

const isClearedAnyway = ({ request, turn }) =>
  request !== null && request.turnId === turn.id && (request.restart !== null || request.after === 'clear')

export function refuseWord($, state) {
  if (state.turn.isRefused || isClearedAnyway(state)) return
  state.turn.isRefused = true
  state.turn.notice = RESTART_REFUSED_TEXT
  tellUser($, RESTART_REFUSED_LINE)
}

export async function markRestart($, state, message) {
  await endClearBeforeRun($, getInputReason('composer'))
  state.mark = createMark(state, message)
  watchInputs()
  await queueChanged($, state)
}

export async function setMarkBack($, state, mark) {
  state.mark = mark
  await queueChanged($, state)
}

async function giveUpMark($, state, end) {
  state.mark = null
  await noteRestartEnd($, state, { outcome: end.outcome })
  await queueChanged($, state)
  tellUser($, getRestartLostLine(end.reason))
}

export async function settleMark($, state, e) {
  const { mark } = state
  if (mark === null) return
  const isLost = isMarkLost(mark, e.turnId)
  const input = getForeignReason()
  if (e.reason === 'aborted') await giveUpMark($, state, { reason: REASONS.stopped, outcome: CHAIN_OUTCOMES.stopped })
  else if (isLost && input !== null) await giveUpMark($, state, { reason: input, outcome: CHAIN_OUTCOMES.input })
  else if (isLost) await giveUpMark($, state, { reason: REASONS.notRun, outcome: CHAIN_OUTCOMES.notSaved })
}

async function acceptManualSave($, job) {
  const { state, turn, reading, isWindow, limits } = job
  if (turn === null || turn.save === null || (!isWindow && limits.length === 0)) return false
  if ((await findVerdict($, { turn, askedAt: turn.startedAt })) !== null || !isCurrent(state)) return false
  const now = await $.clock.now()
  setAsked(limits, now)
  forgetCounted(state, { isWindow, kinds: limits.map(item => item.kind) })
  setNote(state, { turn, reading })
  if (isWindow) setWindowSaved(state, reading)
  if (isWindow) setStage(state, { stage: 'saved', reason: REASONS.manual, marker: turn.save.path })
  await queueStage($, state)
  await noteLimitSaves($, { items: limits, now })

  return true
}

const setMeasured = (state, job) => {
  state.seen = job.reading
  setArm(state.arm, job.reading)
  if (isBelowSave(job.reading)) state.note = null
  settleRound(state, job.reading)
  noteSaveReached(state, job)
}

export async function takeReading($, state) {
  const reading = await findReading($, state)
  const now = await $.clock.now()
  if (!isCurrent(state)) return null
  if (reading !== null) setMeasured(state, { reading, now })
  await queueChanged($, state)
  await settleRestart($, { state, reading })

  return reading
}

async function findCauses($, state) {
  const reading = await takeReading($, state)
  if (!isCurrent(state)) return null
  const view = await findLimitView($, state)
  if (!isCurrent(state)) return null
  if (settleLimitWaits(state, { view, now: view.now })) await queueStage($, state)
  const limits = view.items.filter(item => isLimitAskDue(item.episode))
  const isWindowDue = reading !== null && isSaveDue(state.arm, reading)

  return { reading, view, limits, isWindowDue }
}

async function isWindowWanted($, job) {
  const { state, causes } = job
  if (!causes.isWindowDue) return false
  if (!isPausedAfterClear(await $.clock.now(), state.id)) return true
  setPaused(state)
  await queueChanged($, state)
  if (causes.limits.length === 0) tellUser($, getPauseLine(causes.reading.percent, causes.reading.thresholds.save))

  return false
}

const isDrainWanted = (causes, isWindow) =>
  (isWindow && isDrainOn(causes.reading.thresholds)) || (causes.limits.length > 0 && causes.view.drain.isOn)

const isAnyReady = (state, job) => {
  const { causes, plans, holders, now } = job
  const isWindowReady = causes.isWindowDue && (!isDrainOn(causes.reading.thresholds) || holders === 0 || isRoundPassed(state, now))
  const isLimitReady = plans.some(plan => !causes.view.drain.isOn || holders === 0 || plan.untilMs <= now)

  return isWindowReady || isLimitReady
}

const getWaitDeadlines = state => [
  ...getWindowDeadlines(state),
  ...getLiveDeadlines(state),
]

async function holdCauses($, job) {
  const { state, causes, plans, holders, now } = job
  if (getWaitDeadlines(state).length === 0) state.nearestWait = null
  if (causes.isWindowDue) holdWindow(state, { reading: causes.reading, now })
  for (const plan of plans) if (plan.isNew) setLimitWaiting(plan, { now, minutes: causes.view.drain.minutes })
  await queueStage($, state)
  const line = findWaitLine(state, { deadlines: getWaitDeadlines(state), holders, now })
  if (line !== null) tellUser($, line)
}

async function decideDrain($, job) {
  const { state, causes, snapshot } = job
  if (!causes.isWindowDue && causes.limits.length === 0) return
  const isGood = isSnapshotGood(snapshot)
  if (!isGood) tellUser($, UNCHECKED_LINE)
  const list = isGood ? findListText(snapshot.tasks, snapshot.crons) : null
  const holders = isGood ? getHolderCount(snapshot.tasks) : 0
  const now = await $.clock.now()
  const plans = causes.limits.map(item => findPlan(item, { view: causes.view, now }))
  if (!isGood || isAnyReady(state, { causes, plans, holders, now })) {
    await askToAnchor($, { state, reading: causes.reading, isWindow: causes.isWindowDue, limits: causes.limits, list })
    return
  }
  if (!isCurrent(state) || state.request !== null) return
  await holdCauses($, { state, causes, plans, holders, now })
}

async function isPastUnsaved($, state, reading) {
  const isPast = reading !== null && reading.thresholds.save !== null && !isBelowSave(reading)

  return isPast && state.request === null && !(await isNoteSaved($, state))
}

export async function judgeTurnEnd($, job) {
  const { state, turn } = job
  const first = await findCauses($, state)
  if (first === null) return
  const isWindowDue = first.isWindowDue || (await isPastUnsaved($, state, first.reading))
  if (await acceptManualSave($, { state, turn, reading: first.reading, isWindow: isWindowDue, limits: first.limits })) return
  if (!first.isWindowDue && first.limits.length === 0) {
    if (first.reading !== null && isWarnDue(state.arm, first.reading)) await fireWarning($, { state, reading: first.reading })
    return
  }
  const isWindow = await isWindowWanted($, { state, causes: first })
  if (!isWindow && first.limits.length === 0) return
  if (!isDrainWanted(first, isWindow)) {
    await askToAnchor($, { state, reading: first.reading, isWindow, limits: first.limits, list: null })
    return
  }
  const snapshot = await findFreshSnapshot($, { state, turn })
  if (state.request !== null || (await $.session.id()) !== state.id) return
  const causes = await findCauses($, state)
  if (causes !== null) await decideDrain($, { state, causes, snapshot })
}
