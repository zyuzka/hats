import { getInputKind } from './thresholds.js'
import { TASK_NOTICE } from './clear-chain.js'

export const RESTART_COMMAND = 'hats:restart'

const USER_KINDS = [
  'composer',
  'bridge',
]
const PROMPT_LIMIT = 50

let prompts = []

const isFromUser = origin => USER_KINDS.includes(origin?.kind)

export const forgetPrompts = () => {
  prompts = []
}

export const notePrompt = e => {
  const prompt = {
    text: e.text,
    turnId: e.turnId,
    kind: getInputKind(e.origin),
    command: e.command?.name ?? null,
    isUsers: isFromUser(e.origin),
    isNotice: e.origin?.kind === TASK_NOTICE,
  }
  prompts = [
    ...prompts,
    prompt,
  ].slice(-PROMPT_LIMIT)

  return prompt
}

export const forgetPrompt = prompt => {
  prompts = prompts.filter(item => item !== prompt)
}

const findJoined = text => {
  const parts = prompts.filter(item => item.text.trim() !== '' && text.includes(item.text.trim()))
  const command = parts.find(item => item.command !== null)

  return command === undefined ? parts : [command]
}

const findBegun = text => {
  const same = prompts.filter(item => item.text.trim() === text)
  if (same.length > 0) return { begun: same.slice(0, 1), judged: same }
  const joined = findJoined(text)
  const command = prompts.find(item => item.command !== null)
  const begun = joined.length === 0 && command !== undefined ? [command] : joined

  return { begun, judged: begun }
}

export const takeAsk = turnText => {
  const { begun, judged } = findBegun(turnText.trim())
  const typed = begun.filter(item => item.isUsers)
  const isUsers = typed.length > 0 && judged.every(item => item.isUsers || item.isNotice)
  const isCommand = begun.some(item => item.command === RESTART_COMMAND)
  const later = prompts.slice(prompts.indexOf(begun.at(-1)) + 1).find(item => item.kind !== null && !item.isNotice)
  prompts = prompts.filter(item => !begun.includes(item))

  return {
    isUsers,
    isCommand,
    text: isUsers ? typed.map(item => item.text).join('\n\n') : null,
    later: begun.length === 0 ? null : (later?.kind ?? null),
  }
}

export const isRestartWaiting = turnId =>
  prompts.some(item => item.isUsers && item.command === RESTART_COMMAND && (item.turnId === undefined || item.turnId === turnId))

export const noteTypedInTurn = (state, e) => {
  const { turn, request } = state
  const kind = getInputKind(e.origin)
  if (turn === null || e.turnId !== turn.id || e.command !== undefined) return
  if (kind === null || kind === TASK_NOTICE) return
  const isOpen = turn.isUsers || (request !== null && request.turnId === turn.id)
  turn.ask = isFromUser(e.origin) && isOpen ? e.text : null
}
