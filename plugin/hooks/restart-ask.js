import {
  UNEXPECTED_INPUT,
  getInputKind,
} from './thresholds.js'
import {
  TASK_NOTICE,
  getTaskMark,
} from './clear-chain.js'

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
const NO_ROWS = { count: 0, prompt: null }

let last = null
let waiting = []
let typed = null
let isCommandNext = false
let rows = NO_ROWS
let heard = null

export const isFromUser = origin => USER_KINDS.includes(getInputKind(origin))

export const isRestartTyped = e => e.command?.name === RESTART_COMMAND

export const noteTurnOver = () => {
  typed = null
  isCommandNext = false
  rows = NO_ROWS
  heard = null
}

export const notePrompt = e => {
  const kind = getInputKind(e.origin)
  if (kind === null || kind === TASK_NOTICE) return () => {}
  const before = last
  const prompt = {
    message: e.text,
    kind,
    isWord: isFromUser(e.origin) && e.command === undefined,
    taskMark: getTaskMark(),
  }
  last = prompt
  if (e.command === undefined) waiting.push(prompt)
  if (isRestartTyped(e) && isFromUser(e.origin)) typed = prompt

  return () => {
    if (last === prompt) last = before
    waiting = waiting.filter(other => other !== prompt)
  }
}

const takeWaiting = (kind, text) => {
  const index = waiting.findIndex(prompt => prompt.kind === kind && text.includes(prompt.message.trim()))
  if (index === -1) return null
  const prompt = waiting[index]
  waiting = waiting.slice(index + 1)

  return prompt
}

export const noteRow = e => {
  const kind = getInputKind(e.origin)
  const text = e.message.content.map(block => block.text ?? '').join('\n')
  if (e.door === 'command') {
    isCommandNext = isFromUser(e.origin) && COMMAND_ROW.exec(text)?.[1] === RESTART_COMMAND
    return
  }
  if (!SERVICE_KINDS.includes(kind)) rows = { count: rows.count + 1, prompt: takeWaiting(kind, text) }
}

export const findCommand = () => (isCommandNext ? typed : null)

const WORDS_LIMIT = 60

const getFolded = text => text.normalize('NFC').toLowerCase()

const isQuotedIn = (message, words) => {
  const quoted = typeof words === 'string' ? words.trim() : ''

  return quoted !== '' && quoted.length <= WORDS_LIMIT && getFolded(message).includes(getFolded(quoted))
}

export const takeWord = e => {
  const { count, prompt } = rows
  rows = NO_ROWS
  if (count > 0) heard = count === 1 && prompt?.isWord ? prompt : null
  if (heard === null || heard !== last) return null

  return count === 1 || isQuotedIn(heard.message, e.args) ? heard : null
}

export const getLaterKind = ask => (last === ask ? null : last.kind)
