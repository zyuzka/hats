import {
  CHAIN_OUTCOMES,
  DRAFT_AFTER_LINE,
  HOOK_FAILED_LINE,
  KEPT,
  NOT_CONTINUED_LINE,
  OTHER_INPUT_LINE,
  OTHER_SESSION_LINE,
  REASONS,
  RESTART_CLEARING_LINE,
  TRIGGERS,
  findKeptOutcome,
  findStepsReason,
  getClearRefusal,
  getClearingLine,
  getHandedPath,
  getInputKind,
  getInputReason,
  getKeptLine,
  getKeyPath,
  getNotBackLine,
  getRestartKeptLine,
} from './thresholds.js'
import {
  getContinueText,
  getRestartContinueText,
} from './continue-text.js'
import {
  noteChainEnd,
  noteEnd,
} from './chain-log.js'
import {
  forgetLastClear,
  isWindowOff,
  noteLastClear,
  queueStage,
  setStage,
  tellUser,
} from './files.js'
import { findNoteBack } from './anchor-check.js'
import {
  findPromptReason,
  findSessionReason,
  getSnapshotReason,
  isHandoffOff,
  isPluginInPlace,
  waitForHanded,
  waitForNextLook,
  waitForSnapshot,
} from './clear-check.js'

const NOT_SUBMITTED = 'the prompt was not submitted'
export const TASK_NOTICE = 'task-notification'
const NOTICE_BLOCK = /<task-notification>[\s\S]*?<\/task-notification>/g

let chain = null
let foreign = null
let tasks = new Map()
let taskCount = 0
let lastToolEndAt = 0
let lastMainToolEndAt = 0
let isMainTurnOpen = false

export const getTaskMark = () => taskCount

export const watchInputs = (later = null, since = taskCount) => {
  foreign = later
  tasks = new Map([...tasks].filter(([, task]) => task.n > since))
}

const findTag = (text, tag) => {
  const found = new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`).exec(text)

  return found === null ? null : found[1].replace(/\s+/g, ' ').trim()
}

const TASK_ID_SHAPE = /^[A-Za-z0-9_-]{1,64}$/
const TASK_STATUS_SHAPE = /^[a-z_]{1,32}$/
const TASK_OUTPUT_SHAPE = /^\/[^\s<>"'`]{1,299}$/

const findShaped = (block, tag, shape) => {
  const value = findTag(block, tag)

  return value !== null && shape.test(value) ? value : null
}

const noteTasks = text => {
  for (const block of text.match(NOTICE_BLOCK) ?? []) {
    const id = findShaped(block, 'task-id', TASK_ID_SHAPE)
    const status = findShaped(block, 'status', TASK_STATUS_SHAPE)
    if (id === null || status === null) continue
    taskCount += 1
    tasks.set(id, { id, status, output: findShaped(block, 'output-file', TASK_OUTPUT_SHAPE), n: taskCount })
  }
}

export const noteInput = (origin, text) => {
  if (origin?.kind === TASK_NOTICE) {
    noteTasks(text)
    return
  }
  const kind = getInputKind(origin)
  if (kind === null) return
  if (foreign === null) foreign = kind
  if (chain !== null && chain.isCleared && chain.foreignAfter === null) chain.foreignAfter = kind
}

export const noteToolEnd = at => {
  if (at > lastToolEndAt) lastToolEndAt = at
}

export const noteMainToolEnd = at => {
  if (at > lastMainToolEndAt) lastMainToolEndAt = at
}

export const getLastMainToolEnd = () => lastMainToolEndAt

export const noteMainTurnOpen = () => {
  isMainTurnOpen = true
}

export const noteMainTurnEnd = () => {
  isMainTurnOpen = false
}

export const noteSessionEnd = () => {
  if (chain !== null && chain.newId !== null) chain.isSessionOver = true
}

export const noteMainTurnStart = at => {
  if (chain !== null && isBeforeClear(chain)) chain.turnAfterAt = at
}

export async function passAgentCall($, e, next) {
  const out = await next(e)
  noteToolEnd(await $.clock.now())

  return out
}

export const forgetClear = () => {
  chain = null
  forgetLastClear()
}

export const isClearOpen = () => chain !== null

export const isClearBeforeRun = () => chain !== null && isBeforeClear(chain)

export const markChainFailed = () => {
  if (chain !== null) chain.hasHookFailed = true
}

export const isOwnClear = (e, next) => e.command === 'clear' && next.origin?.plugin === 'hats'

const isBeforeClear = current => current.stage === 'checking' || current.stage === 'queued'

const finish = current => {
  current.stage = 'done'
  if (chain === current) chain = null
}

const isRestart = current => current.trigger === TRIGGERS.restart

async function isNoteComingBack($) {
  return !(await isHandoffOff($).catch(() => false)) && (await isPluginInPlace($))
}

async function keep($, current, reason) {
  if (current.stage === 'done') return
  finish(current)
  current.state.isRestarting = false
  setStage(current.state, { stage: 'kept', reason, marker: current.state.marker })
  await queueStage($, current.state)
  const isBack = await isNoteComingBack($)
  tellUser($, isRestart(current) ? getRestartKeptLine(reason, isBack) : getKeptLine(current.request.percent, reason, isBack))
  await noteChainEnd($, current, findKeptOutcome(reason))
}

const findEarlyReason = current => {
  if (current.hasHookFailed) return KEPT.hookFailed
  if (foreign !== null) return getInputReason(foreign)

  return findStepsReason(current.turn.steps)
}

async function findKeptReason($, current) {
  const { request, turn } = current
  const early = findEarlyReason(current)
  if (early !== null) return early
  if (!(await isPluginInPlace($))) return KEPT.noPlugin
  if (await isHandoffOff($)) return KEPT.handoffOff
  const snapshot = await waitForSnapshot($, { id: request.sessionId, getAfter: () => Math.max(current.turnAfterAt ?? 0, lastToolEndAt) })
  const note = await findNoteBack($, turn.note)
  if (note.reason !== null) return note.reason
  const background = getSnapshotReason(snapshot, note.text)
  if (background !== null) return background
  const late = (await findPromptReason($)) ?? (await findSessionReason($, request.sessionId))

  return late ?? findEarlyReason(current)
}

const getHanded = current => ({
  path: getHandedPath(current.turn.note.marker),
  key: current.turn.note.key,
  session: current.newId,
})

async function tellCleared($, current, outcome) {
  const isBack = current.newId !== null && (await waitForHanded($, getHanded(current)))
  finish(current)
  tellUser($, isBack ? DRAFT_AFTER_LINE : getNotBackLine(getKeyPath(current.turn.note.key)))
  await noteChainEnd($, current, isBack || outcome === CHAIN_OUTCOMES.failedAfter ? outcome : CHAIN_OUTCOMES.noteNotBack)
}

function noteOwnClear($, current, at) {
  return noteLastClear($, { id: current.newId, at })
}

async function tellAfterFailure($, current) {
  const id = await $.session.id().catch(() => null)
  current.newId = typeof id === 'string' && id !== current.request.sessionId ? id : null
  if (current.newId !== null) await noteOwnClear($, current, current.ranAt ?? (await $.clock.now()))
  await tellCleared($, current, CHAIN_OUTCOMES.failedAfter)
}

async function endFailedGoOn($, current) {
  if (current.stage !== 'clearing') return
  finish(current)
  await tellCleared($, current, CHAIN_OUTCOMES.failedAfter)
}

async function onClearDone($, current) {
  if (chain !== current) return
  if (current.stage === 'clearing') {
    await goOn($, current).catch(() => endFailedGoOn($, current))
    return
  }
  if (current.stage !== 'queued') return
  const id = await $.session.id().catch(() => null)
  if (current.stage !== 'queued') return
  if (typeof id !== 'string' || id === current.request.sessionId) {
    await keep($, current, KEPT.notCleared)
    return
  }
  current.stage = 'clearing'
  current.newId = id
  await noteOwnClear($, current, await $.clock.now())
  await tellCleared($, current, CHAIN_OUTCOMES.notContinued)
}

export async function startClear($, job) {
  const { state, request, turn } = job
  const current = {
    state,
    request,
    turn,
    stage: 'checking',
    hasHookFailed: false,
    isCleared: false,
    foreignAfter: null,
    turnAfterAt: null,
    tasks: [],
    newId: null,
    isSessionOver: false,
    trigger: request.restart === null ? TRIGGERS.threshold : TRIGGERS.restart,
    isNoted: false,
  }
  chain = current
  const reason = await findKeptReason($, current)
  if (current.stage !== 'checking') return
  if (reason !== null) {
    await keep($, current, reason)
    return
  }
  current.stage = 'queued'
  state.clearTrigger = current.trigger
  state.clearCheckpoint = turn.checkpoint
  state.isRestarting = false
  setStage(state, { stage: 'cleared', marker: state.marker })
  await queueStage($, state)
  if (current.stage !== 'queued') return
  tellUser($, isRestart(current) ? RESTART_CLEARING_LINE : getClearingLine(request.percent))
  $.command.run({ command: 'clear' })
    .then(() => onClearDone($, current), error => keep($, current, getClearRefusal(String(error?.message ?? error))))
    .catch(() => {})
}

export async function endClearBeforeRun($, reason) {
  const current = chain
  if (current !== null && isBeforeClear(current)) await keep($, current, reason)
}

export async function endClearOnSessionEnd($, reason) {
  const isQueuedClearLanding = reason === 'clear' && chain?.stage === 'queued'
  if (!isQueuedClearLanding) await endClearBeforeRun($, KEPT.sessionChanged)
}

export async function refuseLostClear($, state) {
  if (state.stage !== 'cleared') return {}
  if (state.clearTrigger !== null) {
    await noteEnd($, { trigger: state.clearTrigger, from: state.id, checkpoint: state.clearCheckpoint, outcome: CHAIN_OUTCOMES.reloaded })
  }
  setStage(state, { stage: 'kept', reason: REASONS.reloaded })
  await queueStage($, state)
  if (state.clearTrigger === TRIGGERS.restart) tellUser($, getRestartKeptLine(REASONS.reloaded))
  else if (state.percent !== null) tellUser($, getKeptLine(state.percent, REASONS.reloaded))

  return {}
}

async function findRunReason($, current) {
  if (isWindowOff(current.state) && !isRestart(current)) return KEPT.windowOff
  if (current.turnAfterAt !== null) return findKeptReason($, current)
  const reason = (await findPromptReason($)) ?? (await findSessionReason($, current.request.sessionId))
  if (current.hasHookFailed) return KEPT.hookFailed
  if (foreign !== null) return getInputReason(foreign)

  return reason
}

async function endContinuation($, current, drop) {
  finish(current)
  if (drop !== null) tellUser($, NOT_CONTINUED_LINE)
  await noteChainEnd($, current, drop === null ? CHAIN_OUTCOMES.continued : CHAIN_OUTCOMES.notSent)
}

const STOP_OUTCOMES = new Map([
  [OTHER_INPUT_LINE, CHAIN_OUTCOMES.otherInput],
  [HOOK_FAILED_LINE, CHAIN_OUTCOMES.failedAfter],
  [OTHER_SESSION_LINE, CHAIN_OUTCOMES.otherSession],
  [DRAFT_AFTER_LINE, CHAIN_OUTCOMES.draftAfter],
])

const getGoOnText = current =>
  isRestart(current)
    ? getRestartContinueText(current.request.restart.message, current.tasks)
    : getContinueText(current.request.percent, current.tasks)

const findNoContinueLine = (current, id) => {
  if (current.foreignAfter !== null) return OTHER_INPUT_LINE
  if (current.hasHookFailed) return HOOK_FAILED_LINE

  return id === current.newId && !current.isSessionOver ? null : OTHER_SESSION_LINE
}

async function findStop($, current) {
  const id = await $.session.id().catch(() => {
    current.hasHookFailed = true
    return null
  })
  const draft = await findPromptReason($)
  const line = findNoContinueLine(current, id)
  if (line !== null) return { line }
  if (draft !== null) return { line: DRAFT_AFTER_LINE }

  return isMainTurnOpen ? null : { line: null }
}

async function waitForGoOn($, current) {
  for (;;) {
    const stop = await findStop($, current)
    if (stop !== null || chain !== current) return stop?.line ?? null
    await waitForNextLook($)
  }
}

async function goOn($, current) {
  const isBack = await waitForHanded($, getHanded(current))
  if (current.stage !== 'clearing') return
  if (!isBack) {
    finish(current)
    tellUser($, getNotBackLine(getKeyPath(current.turn.note.key)))
    await noteChainEnd($, current, CHAIN_OUTCOMES.noteNotBack)
    return
  }
  const line = await waitForGoOn($, current)
  if (current.stage !== 'clearing' || chain !== current) return
  if (line !== null) {
    finish(current)
    tellUser($, line)
    await noteChainEnd($, current, STOP_OUTCOMES.get(line))
    return
  }
  current.stage = 'continuing'
  $.prompt.submit({ text: getGoOnText(current), asUser: true })
    .then(out => endContinuation($, current, out?.drop ?? null), () => endContinuation($, current, NOT_SUBMITTED))
    .catch(() => {})
}

export async function runOwnClear($, e, next) {
  const current = chain
  if (current === null || current.stage !== 'queued') return {}
  const ranAt = await $.clock.now()
  const reason = await findRunReason($, current)
  if (current.stage !== 'queued') return {}
  if (reason !== null) {
    await keep($, current, reason)
    return {}
  }
  current.stage = 'clearing'
  current.isCleared = true
  current.ranAt = ranAt
  current.tasks = [...tasks.values()]
  const out = await next(e).catch(error => keep($, current, getClearRefusal(String(error?.message ?? error))))
  if (current.stage !== 'clearing') return {}
  const id = await $.session.id()
  if (typeof id !== 'string' || id === current.request.sessionId) {
    await keep($, current, KEPT.notCleared)
    return out
  }
  current.newId = id
  await noteOwnClear($, current, current.ranAt)

  return out
}

export function failOwnRun($, e, next) {
  markChainFailed()
  if (next.called) {
    const current = chain
    if (current !== null && current.stage === 'clearing') {
      finish(current)
      tellAfterFailure($, current).catch(() => {})
    }
    return next(e)
  }
  if (!isOwnClear(e, next)) return next(e)
  const current = chain
  if (current !== null && isBeforeClear(current)) keep($, current, KEPT.hookFailed).catch(() => {})

  return {}
}
