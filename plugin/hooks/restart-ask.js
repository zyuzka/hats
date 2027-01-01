import { getInputKind } from './thresholds.js'
import {
  TASK_NOTICE,
  noteInput,
} from './clear-chain.js'

export const RESTART_COMMAND = 'hats:restart'

const USER_KINDS = [
  'composer',
  'bridge',
]
const COMMAND_ROW = /<command-name>\/?([^<]+)<\/command-name>/
const NOTHING = { count: 0, last: null, queued: 0, isIdle: true }

let seen = NOTHING

const isCounted = kind => kind !== null && kind !== TASK_NOTICE

export const isFromUser = origin => USER_KINDS.includes(origin?.kind)

export const isRestartTyped = e => e.command?.name === RESTART_COMMAND

export const forgetAsks = () => {
  seen = NOTHING
}

export const noteAsk = e => {
  const hasSetForeign = noteInput(e.origin, e.text)
  const kind = getInputKind(e.origin)
  if (!isCounted(kind)) return () => {}
  const before = seen
  const isFirst = e.turnId === undefined && before.isIdle
  const { count, queued } = isFirst ? NOTHING : before
  const last = { message: e.text, kind, isWord: isFromUser(e.origin) && e.command === undefined, hasSetForeign }
  const after = { count: count + 1, last, queued: isFirst ? 0 : queued + 1, isIdle: false }
  seen = after

  return () => {
    const isLast = seen === after
    seen = isLast ? before : { ...seen, count: Math.max(0, seen.count - 1), queued: Math.max(0, seen.queued - 1) }
  }
}

const forgetArrived = () => {
  const { last, queued } = seen
  seen = { ...seen, count: queued, last: queued === 0 ? null : last }
}

export const takeWord = () => {
  const { count, last, queued } = seen
  forgetArrived()

  return count === 1 && queued === 0 && last.isWord ? last : null
}

export const getLaterKind = () => seen.last?.kind ?? null

export const noteTurnOpen = () => {
  seen = { ...seen, isIdle: false }
}

export const noteTurnOver = () => {
  forgetArrived()
  seen = { ...seen, isIdle: true }
}

export const createMark = (state, message) => {
  const { request, mark } = state
  const isAnchorAhead = request !== null && request.isSubmitted && request.turnId === null

  return {
    message,
    hasArrived: seen.queued === 0 && !isAnchorAhead,
    ahead: Math.max(0, seen.queued - 1),
    repeats: mark === null ? 0 : mark.repeats + 1,
    turnId: null,
    hasPassed: false,
  }
}

const getCommand = e => {
  const text = e.message.content.map(block => block.text ?? '').join('\n')

  return COMMAND_ROW.exec(text)?.[1] ?? null
}

export const noteRow = (state, e) => {
  const command = e.door === 'command' ? getCommand(e) : null
  if (!isCounted(getInputKind(e.origin)) || (e.door === 'command' && command === null)) return false
  seen = { ...seen, queued: Math.max(0, seen.queued - 1) }
  const mark = state?.mark ?? null
  if (mark === null || mark.hasArrived) return false
  const isRestart = command === RESTART_COMMAND
  if (isRestart && mark.repeats === 0) {
    mark.hasArrived = true
    return true
  }
  const left = isRestart ? 'repeats' : 'ahead'
  if (mark[left] === 0) return false
  mark[left] -= 1
  mark.hasPassed = true

  return false
}

export const isMarkLost = (mark, turnId) => {
  const { hasPassed } = mark
  mark.hasPassed = false

  return mark.turnId === turnId && !hasPassed
}
