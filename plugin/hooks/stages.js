import {
  CHAIN_OUTCOMES,
  FAILED_TURN,
  REASONS,
  RESTART_RELOADED_LINE,
  RELOADED_LINE,
  getFailedLine,
  getRestartFailedLine,
  getWarningText,
} from './thresholds.js'
import {
  UNREAD,
  findStageFile,
  isPausedAfterClear,
  isWindowOff,
  noteLoaded,
  queueChanged,
  queueStage,
  setStage,
  tellUser,
} from './files.js'
import {
  RELOADED_WAIT_LINE,
  WAIT_GOES_ON_LINE,
  isWaiting,
  setReading,
  setRoundStarted,
} from './drain.js'
import { setAskFailed } from './limits.js'
import { setLoaded } from './restart.js'
import { noteRestartEnd } from './chain-log.js'

export async function endChain($, job) {
  const { state, reason } = job
  if (state.request === null && !isWaiting(state)) return
  const isLimitOnly = state.request !== null && !state.request.isWindow && !isWaiting(state)
  const isRestart = state.request !== null && state.request.restart !== null
  state.request = null
  if (isRestart) await noteRestartEnd($, state, { outcome: CHAIN_OUTCOMES.sessionChanged })
  if (isRestart && isLimitOnly) await queueStage($, state)
  if (isLimitOnly) return
  if (state.drain !== null) state.drain.isWaiting = false
  setStage(state, { stage: 'interrupted', reason })
  await queueStage($, state)
}

export const SAVE_RETRIES = 2

export const getRetryLine = reason =>
  `the session was not anchored: ${reason}. It tries again at the end of the next turn; say "anchor" to save now.`

export const RETRY_REASONS = [
  REASONS.noMarker,
  REASONS.stale,
  REASONS.notRewritten,
  REASONS.changed,
  REASONS.hookFailed,
  REASONS.notStarted,
  FAILED_TURN.error,
]

const isWindowRequest = state => state.request === null || state.request.isWindow

const isRetryDue = (state, reason) =>
  isWindowRequest(state) &&
  !isWindowOff(state) &&
  RETRY_REASONS.includes(reason) &&
  state.arm.failures < SAVE_RETRIES

export const getRequestFailedLine = (state, reason) => {
  if ((state.request?.restart ?? null) !== null) return getRestartFailedLine(reason, isRetryDue(state, reason))

  return isRetryDue(state, reason) ? getRetryLine(reason) : getFailedLine(reason)
}

export const setRequestFailed = (state, reason) => {
  const isWindow = isWindowRequest(state)
  const isRetry = isRetryDue(state, reason)
  const round = state.request?.round ?? null
  setAskFailed(state.request?.limits ?? [])
  state.request = null
  if (!isWindow) return
  setStage(state, { stage: 'failed', reason })
  if (!isRetry) return
  state.arm.save = true
  state.arm.failures += 1
  if (round !== null) round.isWaiting = false
  state.drain = round
}

export async function failRequest($, job) {
  const { state, reason } = job
  const line = getRequestFailedLine(state, reason)
  const isRestart = state.request.restart !== null
  setRequestFailed(state, reason)
  if (isRestart) await noteRestartEnd($, state, { outcome: CHAIN_OUTCOMES.notSaved })
  await queueStage($, state)
  tellUser($, line)
}

export async function fireWarning($, job) {
  const { state, reading } = job
  const isPaused = isPausedAfterClear(await $.clock.now(), state.id)
  if (state.request !== null || !state.arm.warn) return
  state.arm.warn = false
  state.warnRound += 1
  setRoundStarted(state)
  setReading(state, reading)
  state.pending = getWarningText(reading, isPaused)
  setStage(state, { stage: 'warned' })
  await queueStage($, state)
}

const getReloadedLine = saved => {
  if (saved.stage !== 'waiting') return RELOADED_LINE

  return saved.isSaveOwed ? WAIT_GOES_ON_LINE : RELOADED_WAIT_LINE
}

export async function restoreStage($, state) {
  const saved = await findStageFile($, state.id)
  const now = await $.clock.now()
  if (saved === UNREAD || !state.isUnread) return
  if (saved === null) {
    noteLoaded(state, { at: null, now })
    return
  }
  setLoaded(state, { saved, now })
  const isCut = saved.stage === 'requested' || saved.stage === 'waiting'
  if (isCut) setStage(state, { stage: 'interrupted', reason: REASONS.reloaded })
  if (saved.isRestartAsked) {
    await noteRestartEnd($, state, { outcome: CHAIN_OUTCOMES.reloaded })
    await queueStage($, state)
    tellUser($, RESTART_RELOADED_LINE)
    return
  }
  await queueChanged($, state)
  if (isCut) tellUser($, getReloadedLine(saved))
}
