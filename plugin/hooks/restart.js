import { isSaveDue } from './thresholds.js'
import {
  findCurrentThresholds,
  isPausedAfterClear,
  isWindowOff,
  noteLoaded,
  tellUser,
} from './files.js'
import { findNoteBack } from './anchor-check.js'
import {
  findKeptRound,
  isDrainCall,
  isRoundSound,
} from './drain.js'
import { TASK_NOTICE } from './clear-chain.js'

const RESTART_ONLY_TOOLS = [
  'CronCreate',
  'ScheduleWakeup',
]

export const RESTART_DENY_TEXT =
  "Hats restart: this session's context window is past its anchor threshold and the session is cleared after saving, " +
  'so new work that outlives this turn — subagents, workflows, monitors, background commands, cron jobs and ' +
  'wake-ups — is refused until the session is cleared. Do this step in the foreground or leave it for the next ' +
  "session, and tell the user in one line. If it is one of the user's own anchor steps, skip it and name it in the summary."

const getRestartHead = percent =>
  `Hats restart: this session's context window is at ${percent}% and the session is cleared after saving, ` +
  'so start no new work in it: only save, and leave new work to the next session. ' +
  'Subagents, workflows, monitors, background commands, cron jobs and wake-ups are refused until the session is cleared. '

export const getRestartText = (percent, isSaved) =>
  getRestartHead(percent) +
  (isSaved
    ? 'The note is saved: tell the user in one short line, in their language, to type /clear.'
    : 'The note is not saved yet: tell the user in one short line, in their language, to say "anchor".')

export const getRestartLine = percent => `context ${percent}% — this session restarts after saving; new work waits for the next session.`

export const isRestartCall = e => isDrainCall(e) || RESTART_ONLY_TOOLS.includes(e.tool)

export const isUserInput = e => e.origin?.kind !== TASK_NOTICE

export const isRestartDue = (state, job) => {
  const { thresholds, percent } = job
  if (state.saveReached !== true || thresholds === null || percent === null) return false

  return thresholds.after === 'clear' && thresholds.save !== null && percent >= thresholds.save
}

export const noteSaveReached = (state, job) => {
  const { reading, now } = job
  if (isSaveDue(state.arm, reading) && !isPausedAfterClear(now, state.id)) state.saveReached = true
}

export async function isNoteSaved($, state) {
  return state.note !== null && (await findNoteBack($, state.note)).reason === null
}

async function findLastReading($, state) {
  return { thresholds: (await findCurrentThresholds($)) ?? state.seen.thresholds, percent: state.seen.percent }
}

export const setLoaded = (state, job) => {
  const { saved, now } = job
  const hasFallenSince = state.arm.save
  state.warnRound = saved.warnRound
  state.saveRound = saved.saveRound
  state.limits = saved.limits
  state.saveReached = saved.saveReached
  state.stage = saved.stage ?? null
  state.reason = saved.reason
  state.marker = saved.marker
  state.percent = saved.percent
  state.thresholds = saved.thresholds
  state.seen = { thresholds: saved.thresholds, percent: saved.lastPercent }
  state.drainMinutes = saved.drainMinutes
  state.drain = findKeptRound(saved)
  state.arm.seenBelowLowest = saved.isSeenBelow || hasFallenSince
  state.arm.save = saved.isSaveOwed || hasFallenSince
  state.arm.failures = hasFallenSince ? 0 : saved.failures
  state.isSaveCounted = saved.isSaveCounted && !hasFallenSince
  state.clearTrigger = saved.clearTrigger
  state.clearCheckpoint = saved.clearCheckpoint
  state.note = hasFallenSince ? null : saved.note
  noteLoaded(state, { at: saved.clearedAt, now })
  if (!isRoundSound(state.drain, now)) state.drain = null
}

export async function settleRestart($, job) {
  const { state, reading } = job
  if (state.saveReached !== true || isWindowOff(state)) {
    state.isRestartOn = false
    return
  }
  const last = reading ?? (await findLastReading($, state))
  const isOn = isRestartDue(state, last)
  if (isOn && state.isRestartOn !== true) tellUser($, getRestartLine(last.percent))
  state.isRestartOn = isOn
}

export async function findRestart($, state) {
  return state.isRestartOn ? getRestartText(state.seen.percent, await isNoteSaved($, state)) : null
}
