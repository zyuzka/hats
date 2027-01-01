import {
  UNEXPECTED_INPUT,
  getInputKind,
} from './thresholds.js'
import { TASK_NOTICE } from './clear-chain.js'

export const RESTART_COMMAND = 'hats:restart'

const USER_KINDS = [
  'composer',
  'bridge',
]
const SERVICE_KINDS = [
  null,
  TASK_NOTICE,
  'engine',
  'unclassified',
]
const COMMAND_ROW = /<command-name>\/?([^<]+)<\/command-name>/
const NO_ROWS = { count: 0, kind: UNEXPECTED_INPUT, text: '' }

let last = null
let typed = null
let isCommandNext = false
let rows = NO_ROWS

export const isFromUser = origin => USER_KINDS.includes(getInputKind(origin))

export const isRestartTyped = e => e.command?.name === RESTART_COMMAND

export const noteTurnOver = () => {
  typed = null
  isCommandNext = false
  rows = NO_ROWS
}

export const notePrompt = e => {
  const kind = getInputKind(e.origin)
  if (kind === null || kind === TASK_NOTICE) return () => {}
  const before = last
  const prompt = { message: e.text, kind, isWord: isFromUser(e.origin) && e.command === undefined }
  last = prompt
  if (isRestartTyped(e) && isFromUser(e.origin)) typed = prompt

  return () => {
    if (last === prompt) last = before
  }
}

export const noteRow = e => {
  const kind = getInputKind(e.origin)
  const text = e.message.content.map(block => block.text ?? '').join('\n')
  if (e.door === 'command') {
    isCommandNext = isFromUser(e.origin) && COMMAND_ROW.exec(text)?.[1] === RESTART_COMMAND
    return
  }
  if (!SERVICE_KINDS.includes(kind)) rows = { count: rows.count + 1, kind, text }
}

export const findCommand = () => (isCommandNext ? typed : null)

export const takeWord = () => {
  const { count, kind, text } = rows
  rows = NO_ROWS

  return count === 1 && USER_KINDS.includes(kind) && last?.isWord && text.includes(last.message.trim()) ? last : null
}

export const getLaterKind = ask => (last === ask ? null : last.kind)
