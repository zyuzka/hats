import { describe, expect, test } from 'claude-code/testing'
import {
  CONFIG,
  HANDED,
  HOLD_CLEAR,
  MARKER,
  NEXT_SESSION,
  NOTE,
  NOTE_TEXT,
  OTHER_SESSION,
  SESSION,
  SNAPSHOTS,
  STAGES,
  THRESHOLDS,
  createScene,
} from './world.ts'
import {
  CONTINUE_MESSAGE_CUT,
  CONTINUE_TASKS_HEAD,
  getContinueText,
  getRestartContinueText,
} from '../../hooks/continue-text.js'
import {
  CHAIN_OUTCOMES,
  KEPT,
  REASONS,
  RESTART_CLEARING_LINE,
  RESTART_REFUSED_LINE,
  RESTART_REFUSED_TEXT,
  RESTART_STARTED_TEXT,
  RESTART_WAITING_LINE,
  STOPPED,
  findKeptOutcome,
  getClearRefusal,
  getInputReason,
  getKeptLine,
  getMissingReason,
  getRestartFailedLine,
  getRestartKeptLine,
  getRestartLostLine,
  getRestartStoppedLine,
  getWakeReason,
} from '../../hooks/thresholds.js'

const TYPED = '/hats:restart'
const WORD = 'перезапуск'
const SKILL = { tool: 'Skill', skill: 'hats:restart' }
const COMPOSER = { kind: 'composer' }
const LOOP = { kind: 'scheduled-trigger' }
const CHECKPOINT = '0123456789abcdef'
const CLEAR_ONLY = ['clear']
const CALL = 'hats-test-call-the-skill'
const CALL_THE_SKILL = {
  name: 'call-the-skill',
  tier: 'user' as const,
  register(on: any) {
    on('command.run', async ($: any, e: any, next: any) => {
      if (e.command !== e.args) return next(e)
      await $.tool.call({ tool: 'Skill', skill: 'hats:restart' })

      return { text: '' }
    })
  },
}
const BACKGROUND = [
  { id: 'b7x3k9', type: 'shell', status: 'running', description: 'sleep 300' },
]

const getCommand = (text: string) => ({ name: 'hats:restart', args: text.slice(TYPED.length).trim() })

const useFile = (scene: any, fields: Record<string, unknown> = {}) =>
  scene.world.setFile(THRESHOLDS, JSON.stringify({ warn_percent: 45, save_percent: 55, after_save: 'tell', ...fields }))

const getSteps = (scene: any, snapshot: Record<string, unknown> = {}) => [
  () => scene.runSteps(),
  scene.createNote,
  () => scene.writeNote(NOTE_TEXT),
  scene.runSave,
  () => scene.runSteps(),
  async () => scene.setSnapshot(snapshot),
]

const getChains = (scene: any) =>
  [...scene.world.files.entries()]
    .filter(([path]: [string]) => path.startsWith(`${SNAPSHOTS}/`) && path.endsWith('.chain'))
    .map(([, entry]: [string, any]) => JSON.parse(entry.text))
    .map(({ config, ...chain }: any) => {
      expect(config).toBe(CONFIG)

      return chain
    })

const getSent = (scene: any) =>
  scene.world.prompts.filter((prompt: any) => prompt.origin?.asUser === true).map((prompt: any) => prompt.text)

const submit = ($: any, text: string, fields: Record<string, unknown> = {}) =>
  $.prompt.submit({ text, wait: false, origin: COMPOSER, ...fields })

let rowCount = 0

const row = ($: any, door: string, text: string, origin: unknown = COMPOSER) => {
  rowCount += 1

  return $.session.append({ door, origin, uuid: `row-${rowCount}`, message: { type: 'user', role: 'user', content: [{ type: 'text', text }] } })
}

const rowOfCommand = ($: any, name = 'hats:restart') =>
  row($, 'command', `<command-message>${name}</command-message>\n<command-name>/${name}</command-name>`)

const queueTyped = ($: any, turnId: string | null, text = TYPED) => submit($, text, { command: getCommand(text), turnId })

const sayInTurn = async ($: any, turnId: string | null, text = WORD) => {
  await submit($, text, { turnId })
  await row($, 'delivery', text)
}

const startTyped = async ($: any, scene: any, text = TYPED, fields: Record<string, unknown> = {}) => {
  await submit($, text, { command: getCommand(text), ...fields })

  return scene.startTurn(30, undefined, text)
}

const startWord = async ($: any, scene: any, text = WORD, origin: unknown = COMPOSER) => {
  await submit($, text, { origin })
  const turnId = await scene.startTurn(30, undefined, text)
  const out = await scene.callTool(30, SKILL)

  return { turnId, out }
}

const finish = async (scene: any, turnId: string, steps: (() => Promise<unknown>)[], ending: Record<string, unknown> = {}) => {
  for (const step of steps) await step()
  await scene.endTurn(turnId, { percent: 30, ...ending })
}

const begin = async (scene: any, fields: Record<string, unknown> = {}) => {
  useFile(scene, fields)
  await scene.start()
}

const expectKept = (scene: any, reason: string, outcome: string) => {
  expect(scene.world.runs).toEqual([])
  expect(scene.world.sessionId).toBe(SESSION)
  expect(scene.world.logs).toEqual([getRestartKeptLine(reason)])
  expect(scene.world.getStage()).toMatchObject({ stage: 'kept', reason })
  expect(getSent(scene)).toEqual([])
  expect(getChains(scene)).toEqual([
    expect.objectContaining({ trigger: 'restart', from_session: SESSION, session: null, checkpoint_id: CHECKPOINT, outcome }),
  ])
}

const expectGoesOn = (scene: any, message: string) => {
  expect(scene.world.runs).toEqual(CLEAR_ONLY)
  expect(scene.world.logs).toEqual([RESTART_CLEARING_LINE])
  expect(getSent(scene)).toEqual([getRestartContinueText(message)])
  expect(getChains(scene)).toEqual([
    {
      at: expect.stringMatching(/^2026-11-14T12:00:\d\dZ$/),
      trigger: 'restart',
      from_session: SESSION,
      session: NEXT_SESSION,
      checkpoint_id: CHECKPOINT,
      outcome: 'continued',
    },
  ])
}

describe('the restart command of the user', () => {
  for (const after of ['tell', 'offer_clear', 'offer_exit', 'clear']) {
    test(`typed at 30% with after_save ${after}: saved, cleared, and the session goes on by itself`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene, { warn_percent: 80, save_percent: 90, after_save: after })

      await finish(scene, await startTyped($, scene), getSteps(scene))

      expectGoesOn(scene, TYPED)
      expect(scene.world.getStage()).toMatchObject({ stage: 'cleared', marker: MARKER, save_round: 0, percent: null, clear_trigger: 'restart' })
      expect(scene.world.files.has(HANDED)).toBe(true)
      expect(scene.world.files.has(`${STAGES}/${NEXT_SESSION}.json`)).toBe(false)
    })
  }

  test('as a word the model took for the command: the same', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    const { turnId } = await startWord($, scene)
    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('from the phone, through Remote Control: the same', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    const { turnId } = await startWord($, scene, WORD, { kind: 'bridge' })
    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  for (const text of ['перезапуск, потом готовь выпуск', '/hats:restart потом готовь выпуск']) {
    test(`«${text}»: the message reaches the cleared session word for word`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)
      const isTyped = text.startsWith('/')

      const turnId = isTyped ? await startTyped($, scene, text) : (await startWord($, scene, text)).turnId
      await finish(scene, turnId, getSteps(scene))

      expectGoesOn(scene, text)
      expect(getSent(scene)[0]).toContain(`\n${text}\n`)
    })
  }

  test('the turn names the command in another form: still bound', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, TYPED, { command: getCommand(TYPED) })

    await finish(scene, await scene.startTurn(30, undefined, '# Restart'), getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('the thresholds are off in this session: the command still clears', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.modelWindow = 200000
    await begin(scene)

    await finish(scene, await startTyped($, scene), getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(scene.world.getStage()).toMatchObject({ stage: 'cleared', marker: MARKER })
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED)])
  })

  test('past the threshold: one chain, started by the command', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.endTurn(await scene.startTurn(10), { percent: 10 })

    await finish(scene, await startTyped($, scene), getSteps(scene), { percent: 58 })

    expectGoesOn(scene, TYPED)
  })

  test('the model hears once, with the first tool output, that the plugin clears', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await startTyped($, scene)

    const first = await scene.runSteps()
    const second = await scene.runSteps()

    expect(first.context).toEqual([RESTART_STARTED_TEXT])
    expect(second.context).toBe(undefined)
  })

  test('a word inside another request, the skill not called: nothing starts', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, 'сделай перезапуск сервера')

    await finish(scene, await scene.startTurn(30, undefined, 'сделай перезапуск сервера'), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([])
    expect(getChains(scene)).toEqual([])
  })

  for (const call of [{ ...SKILL, skill: 'restart' }, { ...SKILL, skill: 'hats:anchor' }, { ...SKILL, agentId: 'a1' }]) {
    test(`the call ${JSON.stringify(call)} is not the command`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)
      await submit($, WORD)
      const turnId = await scene.startTurn(30, undefined, WORD)
      await scene.callTool(30, call)

      await finish(scene, turnId, getSteps(scene))

      expect(scene.world.runs).toEqual([])
      expect(scene.world.logs).toEqual([])
    })
  }

  test('the Skill call was refused: nothing starts', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    scene.world.nextToolAnswer = { deny: 'no' }
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual([])
  })
})

describe('a restart that does not clear', () => {
  test('the note was not saved: one line with the reason', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped($, scene), [() => scene.runSteps()])

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartFailedLine(REASONS.noMarker)])
    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', session: null, checkpoint_id: null, outcome: 'kept-not-saved' })])
  })

  test('the user stopped the turn: the note is saved, nothing is cleared', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped($, scene), getSteps(scene), { reason: 'aborted' })

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartStoppedLine(true)])
    expect(getChains(scene)).toEqual([expect.objectContaining({ checkpoint_id: CHECKPOINT, outcome: 'kept-stopped' })])
  })

  for (const isTyped of [true, false]) {
    test(`the user wrote while it saved, the command ${isTyped ? 'typed' : 'as a word'}`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)
      const turnId = isTyped ? await startTyped($, scene) : (await startWord($, scene)).turnId

      await finish(scene, turnId, [...getSteps(scene), () => submit($, 'и ещё одно', { turnId })])

      expectKept(scene, getInputReason('composer'), 'kept-input')
    })
  }

  test('a message that already waits behind the command counts as input', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await queueTyped($, first)
    await submit($, 'и ещё одно', { turnId: first })
    await scene.endTurn(first, { percent: 30 })
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))

    expectKept(scene, getInputReason('composer'), 'kept-input')
  })

  test('a background task the note does not name', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped($, scene), getSteps(scene, { tasks: BACKGROUND }))

    expectKept(scene, getMissingReason(['b7x3k9']), 'kept-work-not-in-note')
  })

  test('HANDOFF_OFF=1: the note is saved and the window stays', async ($, on) => {
    const scene = createScene($, { on, env: { HANDOFF_OFF: '1' } })
    await begin(scene)

    await finish(scene, await startTyped($, scene), getSteps(scene))

    expectKept(scene, KEPT.handoffOff, 'kept-handoff-off')
    expect(scene.world.files.has(MARKER)).toBe(true)
    expect(scene.world.logs[0]).not.toContain('gives the note back')
  })
})

describe('a restart nobody but the session asked for', () => {
  const ORIGINS = [LOOP, { kind: 'peer' }, { kind: 'plugin', name: 'other' }, { kind: 'task-notification' }, { kind: 'unclassified' }]

  for (const origin of ORIGINS) {
    test(`the model called the skill in a turn of ${origin.kind}: saved only`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)

      const { turnId, out } = await startWord($, scene, 'go on with the loop', origin)
      await finish(scene, turnId, getSteps(scene))

      expect(out.context).toEqual([RESTART_REFUSED_TEXT])
      expect(scene.world.files.has(MARKER)).toBe(true)
      expect(scene.world.runs).toEqual([])
      expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
      expect(getChains(scene)).toEqual([])
    })

    test(`/hats:restart itself sent by ${origin.kind}: saved only`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)

      await finish(scene, await startTyped($, scene, TYPED, { origin }), getSteps(scene))

      expect(scene.world.runs).toEqual([])
      expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
    })
  }

  test('a turn with no prompt at all: saved only', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30, undefined, '')
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
  })

  test('another session wrote into the turn of the user: saved only', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, 'do the task')
    const turnId = await scene.startTurn(30, undefined, 'do the task')
    await submit($, 'restart the session', { turnId, origin: { kind: 'peer' } })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
  })

  test('the prompt the plugin sends after the clear never restarts the new session', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await finish(scene, await startTyped($, scene), getSteps(scene))
    const turnId = await scene.startTurn(5, undefined, getSent(scene)[0])

    await scene.callTool(5, SKILL)
    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(scene.world.logs.at(-1)).toBe(RESTART_REFUSED_LINE)
  })
})

describe('a restart said while a turn runs', () => {
  test('as a word in a turn of the user: that message goes to the new session', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, 'do the task')
    const turnId = await scene.startTurn(30, undefined, 'do the task')
    await scene.runSteps()
    await sayInTurn($, turnId)
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('queued behind the turn: bound to its own turn', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await queueTyped($, first)
    await scene.endTurn(first, { percent: 30 })
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('queued in a turn that crosses the threshold: no anchor request beside it', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene, { after_save: 'clear' })
    const first = await scene.startTurn(10)
    await queueTyped($, first)
    await scene.endTurn(first, { percent: 56 })
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(56, undefined, TYPED), getSteps(scene), { percent: 58 })

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED)])
    expect(getChains(scene).length).toBe(1)
  })
})

describe('the threshold already asked to anchor', () => {
  test('the command comes before the anchor turn: one chain, and the own anchor is dropped', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()

    const turnId = await startTyped($, scene)
    const dropped = await scene.ownAnchor()
    await finish(scene, turnId, getSteps(scene), { percent: 58 })

    expect(dropped.drop).toBe('hats: the restart command saves this session')
    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED)])
    expect(getChains(scene).map((chain: any) => chain.trigger)).toEqual(['restart'])
  })

  test('the word comes inside the anchor turn: one chain, with the message', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    const say = async () => {
      await sayInTurn($, scene.world.lastTurnId)
      await scene.callTool(57, SKILL)
    }

    await scene.runAnchorTurn({ steps: [say, ...getSteps(scene)] })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getSent(scene)).toEqual([getRestartContinueText(WORD)])
    expect(getChains(scene).map((chain: any) => chain.trigger)).toEqual(['restart'])
  })

  test('the command waits behind the anchor turn: that turn only saves, the command clears', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    const queue = () => queueTyped($, scene.world.lastTurnId)

    await scene.runAnchorTurn({ steps: [...getSteps(scene), queue] })
    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(RESTART_WAITING_LINE)
    await rowOfCommand($)
    await finish(scene, await scene.startTurn(58, undefined, TYPED), getSteps(scene), { percent: 58 })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome])).toEqual([['restart', 'continued']])
  })
})

describe('which message is the word', () => {
  const refuse = async (scene: any, turnId: string) => {
    await finish(scene, turnId, getSteps(scene))
    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
  }

  test('the skill called after another tool in the turn of the user: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.callTool(30, { tool: 'Read', file_path: '/w/README.md' })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('a second message before the call: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await sayInTurn($, turnId, 'нет, подожди')
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('a second message that was dropped does not stand in the way', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    scene.world.dropNextPrompt = 'no'
    await submit($, 'нет, подожди', { turnId })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('a tool ran before the message reached the model, none after: accepted', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await submit($, WORD, { turnId })
    await scene.runSteps()
    await row($, 'delivery', WORD)
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('the message still waits in the queue: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await submit($, WORD, { turnId })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('another command of the user, hats:anchor, is not the word', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, '/hats:anchor', { command: { name: 'hats:anchor', args: '' } })
    const turnId = await scene.startTurn(30, undefined, '/hats:anchor')
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('another plugin called the skill: refused', { plugins: [CALL_THE_SKILL] }, async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await $.command.run({ command: CALL, args: CALL, origin: COMPOSER })

    await refuse(scene, turnId)
  })

  test('the word said again after a refusal works', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await submit($, WORD, { turnId: first })
    await scene.callTool(30, SKILL)
    await refuse(scene, first)

    const { turnId } = await startWord($, scene)
    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(WORD)])
  })

  test('a message typed while the skill was being called counts as input', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    scene.world.onTool = () => submit($, 'стой', { turnId })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectKept(scene, getInputReason('composer'), 'kept-input')
  })
})

describe('a command that waits in the queue', () => {
  const queueAndTakeBack = async ($: any, scene: any) => {
    await begin(scene)
    const first = await scene.startTurn(30)
    await queueTyped($, first)
    await scene.endTurn(first, { percent: 30 })
  }
  const LOST = [expect.objectContaining({ trigger: 'restart', session: null, checkpoint_id: null, outcome: 'kept-not-saved' })]

  test('taken back, then a turn without a text that saves: not cleared, one line', async ($, on) => {
    const scene = createScene($, { on })
    await queueAndTakeBack($, scene)

    await finish(scene, await scene.startTurn(30, undefined, ''), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartLostLine(REASONS.notRun)])
    expect(getChains(scene)).toEqual(LOST)
  })

  test('taken back, then a turn of a notice that saves: not cleared, and the mark goes with the next turn', async ($, on) => {
    const scene = createScene($, { on })
    await queueAndTakeBack($, scene)
    await scene.notice('x')

    await finish(scene, await scene.startTurn(30, undefined, 'x'), getSteps(scene))
    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([])
    await finish(scene, await scene.startTurn(30, undefined, ''), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(getChains(scene)).toEqual(LOST)
  })

  test('taken back, then a message of the user: given up because of that input', async ($, on) => {
    const scene = createScene($, { on })
    await queueAndTakeBack($, scene)
    await submit($, 'do the task')

    await finish(scene, await scene.startTurn(30, undefined, 'do the task'), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartLostLine(getInputReason('composer'))])
    expect(getChains(scene)).toEqual([expect.objectContaining({ outcome: 'kept-input' })])
  })

  test('behind an earlier message of the user: waits for its own turn', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await submit($, 'do the task', { turnId: first })
    await queueTyped($, first)
    await scene.endTurn(first, { percent: 30 })
    await row($, 'prompt', 'do the task')
    await scene.endTurn(await scene.startTurn(30, undefined, 'do the task'), { percent: 30 })
    const turnId = await scene.startTurn(30, undefined, TYPED)
    await rowOfCommand($)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('another command of the user does not take its place', async ($, on) => {
    const scene = createScene($, { on })
    await queueAndTakeBack($, scene)
    await rowOfCommand($, 'hats:anchor')

    await finish(scene, await scene.startTurn(30, undefined, '/hats:anchor'), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(getChains(scene)).toEqual(LOST)
  })

  test('Esc in the turn before it takes the mark away', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await queueTyped($, first)
    await scene.endTurn(first, { percent: 30, reason: 'aborted' })
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartLostLine(REASONS.stopped)])
    expect(getChains(scene)).toEqual([expect.objectContaining({ outcome: 'kept-stopped' })])
  })

  test('the command was dropped: no mark, and the next save clears nothing', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    scene.world.dropNextPrompt = 'no'
    await submit($, TYPED, { command: getCommand(TYPED) })

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([])
    expect(getChains(scene)).toEqual([])
  })

  test('typed at the very start of a turn of a notice: that turn saves only, its own turn clears', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.notice('x')
    await submit($, TYPED, { command: getCommand(TYPED) })
    const first = await scene.startTurn(30, undefined, 'x')
    await row($, 'delivery', 'a row of another sender', { kind: 'peer' })
    await finish(scene, first, getSteps(scene))
    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([])

    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('typed when the anchor of the threshold already stands first: that turn saves, the command clears', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.ownAnchor()
    await submit($, TYPED, { command: getCommand(TYPED) })
    await finish(scene, await scene.startTurn(56, undefined, '/hats:anchor'), getSteps(scene), { percent: 58 })
    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(RESTART_WAITING_LINE)
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(58, undefined, TYPED), getSteps(scene), { percent: 58 })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome])).toEqual([['restart', 'continued']])
  })

  test('queued twice: the turn of the first saves, the turn of the second clears with its message', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const again = `${TYPED} потом готовь выпуск`
    const first = await scene.startTurn(30)
    await queueTyped($, first)
    await queueTyped($, first, again)
    await scene.endTurn(first, { percent: 30 })
    await rowOfCommand($)
    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))
    expect(scene.world.runs).toEqual([])
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(30, undefined, again), getSteps(scene))

    expectGoesOn(scene, again)
  })

  test('the word typed at the end of a turn of the user that called no tool: taken in its own turn', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await submit($, 'hello')
    const first = await scene.startTurn(30, undefined, 'hello')
    await submit($, WORD, { turnId: first })
    await scene.endTurn(first, { percent: 30 })
    await row($, 'prompt', WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('typed twice: the first turn leaves the clear to the second, with its message', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await startTyped($, scene)
    const again = `${TYPED} потом готовь выпуск`
    await finish(scene, first, [...getSteps(scene), () => queueTyped($, first, again)])
    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([RESTART_WAITING_LINE])
    await rowOfCommand($)

    await finish(scene, await scene.startTurn(30, undefined, again), getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(again)])
  })

  test('taken back behind an anchor turn: the next save of the threshold clears as usual', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: [...getSteps(scene), () => queueTyped($, scene.world.lastTurnId)] })
    await scene.endTurn(await scene.startTurn(10, undefined, ''), { percent: 10 })
    await scene.endTurn(await scene.startTurn(10), { percent: 56 })

    await scene.runAnchorTurn({ steps: getSteps(scene) })

    expect(scene.world.runs).toEqual(['hats:anchor', 'hats:anchor', 'clear'])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome]).sort()).toEqual([
      ['restart', 'kept-not-saved'],
      ['threshold', 'continued'],
    ])
  })

  test('the plugin reloaded: one line with the reason, the message is not in the stage file, and no second line', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await startTyped($, scene, `${TYPED} секрет`)
    const written = scene.world.writes.map((write: any) => write.text).join('')
    expect(written).toContain('"restart_asked": true')
    expect(written).not.toContain('секрет')

    await scene.start()
    await scene.start()

    expect(scene.world.logs).toEqual([getRestartLostLine(REASONS.reloaded)])
    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', checkpoint_id: null, outcome: 'kept-plugin-reloaded' })])
  })
})

describe('the command and the clear of the threshold', () => {
  test('the command while /clear of the threshold waits: one clear, two lines', { plugins: [HOLD_CLEAR], timeoutMs: 30000 }, async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSteps(scene) })

    await finish(scene, await startTyped($, scene), getSteps(scene), { percent: 58 })
    await scene.releaseClear()
    await scene.world.clock.advance(2000)

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED)])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome]).sort()).toEqual([
      ['restart', 'continued'],
      ['threshold', 'kept-input'],
    ])
  })

  test('the word inside the anchor turn keeps an earlier input of another session', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    const say = async () => {
      await submit($, 'from elsewhere', { turnId: scene.world.lastTurnId, origin: { kind: 'peer' } })
      await row($, 'delivery', 'from elsewhere', { kind: 'peer' })
      await scene.runSteps()
      await sayInTurn($, scene.world.lastTurnId)
      await scene.callTool(57, SKILL)
    }

    await scene.runAnchorTurn({ steps: [say, ...getSteps(scene)] })

    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(getRestartKeptLine(getInputReason('peer')))
  })

  test('the model calls the skill in an anchor turn that clears anyway: no refusal', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()

    await scene.runAnchorTurn({ steps: [() => scene.callTool(57, SKILL), ...getSteps(scene)] })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(scene.world.logs).not.toContain(RESTART_REFUSED_LINE)
  })

  test('the save failed and the plugin anchors again by itself: the line says so', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()

    await finish(scene, await startTyped($, scene), [() => scene.runSteps()], { percent: 58 })

    expect(scene.world.logs.at(-1)).toBe(getRestartFailedLine(REASONS.noMarker, true))
  })
})

describe('the prompt names the work that ended while the session saved', () => {
  test('a task whose notice came after the command', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await startTyped($, scene)
    const notice = '<task-notification>\n<task-id>b7x3k9</task-id>\n<output-file>/tmp/b7.output</output-file>\n<status>completed</status>\n</task-notification>'

    await finish(scene, turnId, [() => scene.notice(notice, turnId), ...getSteps(scene)])

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED, [{ id: 'b7x3k9', status: 'completed', output: '/tmp/b7.output' }])])
  })
})

describe('the end of a turn by the command in the log, after /clear', () => {
  const restart = async ($: any, scene: any) => {
    await begin(scene)
    await finish(scene, await startTyped($, scene), getSteps(scene))
    await scene.world.clock.advance(7000)
  }
  const setLater = (scene: any, set: () => void) => {
    scene.world.handedAfterMs = 400
    scene.world.clock.sleep(200).then(set)
  }
  const ends = [
    { outcome: 'cleared-draft', set: (scene: any) => { scene.world.box = { text: 'half', cursor: 4 } } },
    { outcome: 'cleared-other-session', set: (scene: any) => setLater(scene, () => { scene.world.sessionId = OTHER_SESSION }) },
    { outcome: 'cleared-hook-failed', set: (scene: any) => setLater(scene, () => { scene.world.sessionIdDenials = 1 }) },
    { outcome: 'cleared-note-not-back', set: (scene: any) => { scene.world.isHandedBack = false } },
    { outcome: 'cleared-not-sent', set: (scene: any) => { scene.world.dropNextPrompt = 'no' } },
  ]
  for (const end of ends) {
    test(end.outcome, async ($, on) => {
      const scene = createScene($, { on })
      scene.world.onClear = async () => end.set(scene)

      await restart($, scene)

      expect(scene.world.runs).toEqual(CLEAR_ONLY)
      expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', session: expect.any(String), outcome: end.outcome })])
    })
  }

  test('cleared-hook-failed, when the hook failed right after /clear', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.clearAnswer = 'changed-then-failed'

    await restart($, scene)

    expect(getChains(scene)).toEqual([expect.objectContaining({ session: NEXT_SESSION, outcome: 'cleared-hook-failed' })])
  })

  test('cleared-not-continued, when the own hook never saw /clear', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await startTyped($, scene)
    scene.world.onBoxRead = async count => {
      if (count === 1) await scene.start(false)
    }

    await finish(scene, turnId, getSteps(scene))

    expect(getChains(scene)).toEqual([expect.objectContaining({ session: NEXT_SESSION, outcome: 'cleared-not-continued' })])
  })

  for (const reason of [KEPT.handoffOff, KEPT.noteGiven, KEPT.noteExpired, KEPT.noteUnread, KEPT.noPlugin]) {
    test(`«${reason}»: no line promises the note`, () => {
      expect(getRestartKeptLine(reason)).not.toContain('/clear when ready')
      expect(getKeptLine(56, reason)).not.toContain('/clear when ready')
    })
  }

  test('a changed note still comes back, and the line says so', () => {
    expect(getRestartKeptLine(KEPT.noteChanged)).toContain('Type /clear when ready: the plugin gives the note back.')
  })
})

describe('the line of a clear chain', () => {
  const clearOnThreshold = async (scene: any, snapshot: Record<string, unknown> = {}) => {
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSteps(scene, snapshot) })
  }

  test('a chain of the threshold leaves one too', async ($, on) => {
    const scene = createScene($, { on })

    await clearOnThreshold(scene)

    expect(getChains(scene)).toEqual([
      expect.objectContaining({ trigger: 'threshold', from_session: SESSION, session: NEXT_SESSION, checkpoint_id: CHECKPOINT, outcome: 'continued' }),
    ])
  })

  test('a chain of the threshold that kept the session', async ($, on) => {
    const scene = createScene($, { on })

    await clearOnThreshold(scene, { crons: 1 })

    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'threshold', session: null, outcome: 'kept-wake-ups' })])
  })

  test('the note did not come back', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.isHandedBack = false
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSteps(scene) })
    await scene.world.clock.advance(6000)

    expect(getChains(scene)).toEqual([expect.objectContaining({ session: NEXT_SESSION, outcome: 'cleared-note-not-back' })])
  })

  test('the prompt that goes on was dropped', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.onClear = async () => {
      scene.world.dropNextPrompt = 'no'
    }

    await clearOnThreshold(scene)

    expect(getChains(scene)).toEqual([expect.objectContaining({ session: NEXT_SESSION, outcome: 'cleared-not-sent' })])
  })

  test('something was typed after the clear', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.onClear = async () => {
      scene.world.handedAfterMs = 400
    }
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSteps(scene) })
    await submit($, 'hello')
    await scene.world.clock.advance(1000)

    expect(getChains(scene)).toEqual([expect.objectContaining({ session: NEXT_SESSION, outcome: 'cleared-other-input' })])
  })

  test('a save without an id of its own leaves the field empty', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.checkpoint = null

    await clearOnThreshold(scene)

    expect(getChains(scene)).toEqual([expect.objectContaining({ checkpoint_id: null, outcome: 'continued' })])
  })

  test('holds no path, topic or text', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await finish(scene, await startTyped($, scene, `${TYPED} секрет`), getSteps(scene))

    const text = JSON.stringify(getChains(scene))

    expect(text).not.toContain('/')
    expect(text).not.toContain('секрет')
    expect(text).not.toContain(NOTE)
  })

  for (const isRestart of [true, false]) {
    test(`the plugin reloaded while /clear waited, begun by ${isRestart ? 'the command' : 'the threshold'}`, async ($, on) => {
      const scene = createScene($, { on })
      useFile(scene, { after_save: 'clear' })
      scene.world.onStageWrite = async (stage: string) => {
        if (stage !== 'cleared') return
        scene.world.onStageWrite = null
        await scene.start()
      }
      if (isRestart) {
        await scene.start()
        await finish(scene, await startTyped($, scene), getSteps(scene))
      } else {
        await scene.askToAnchor()
        await scene.runAnchorTurn({ steps: getSteps(scene) })
      }

      expect(scene.world.runs).not.toContain('clear')
      expect(getChains(scene)).toEqual([
        expect.objectContaining({
          trigger: isRestart ? 'restart' : 'threshold',
          from_session: SESSION,
          session: null,
          checkpoint_id: CHECKPOINT,
          outcome: 'kept-plugin-reloaded',
        }),
      ])
      if (isRestart) expect(scene.world.logs.at(-1)).toBe(getRestartKeptLine(REASONS.reloaded))
    })
  }

  test('every reason to keep the session has an outcome of its own', () => {
    const named = Object.values(KEPT).map(findKeptOutcome)

    expect(new Set(named).size).toBe(Object.keys(KEPT).length)
    expect(named).not.toContain(CHAIN_OUTCOMES.refused)
    expect(findKeptOutcome(getInputReason('peer'))).toBe('kept-input')
    expect(findKeptOutcome(getWakeReason(2))).toBe('kept-wake-ups')
    expect(findKeptOutcome(getMissingReason(['a']))).toBe('kept-work-not-in-note')
    expect(findKeptOutcome(getClearRefusal(STOPPED))).toBe('kept-stopped')
    expect(findKeptOutcome(getClearRefusal('boom'))).toBe('kept-clear-refused')
  })
})

describe('the prompt after a restart', () => {
  test('does not name a percent, and keeps the text of the threshold as it was', () => {
    expect(getRestartContinueText(WORD)).not.toMatch(/\d%|null|undefined/)
    expect(getContinueText(56)).toStartWith('Hats: this session reached 56% of its context window')
  })

  test('tells what comes first: the message, then an open question, then the work', () => {
    const text = getRestartContinueText(WORD)
    const places = ['asks for anything else, start with that', 'ask that question again, wait for the answer and start no other work', 'go on with the work'].map(part => text.indexOf(part))

    expect(places.every(place => place > 0)).toBe(true)
    expect([...places].sort((a, b) => a - b)).toEqual(places)
  })

  test('cuts a message past 2000 characters and says so', () => {
    const whole = getRestartContinueText('🎩'.repeat(2000))
    const cut = getRestartContinueText('🎩'.repeat(2001))

    expect(whole).not.toContain(CONTINUE_MESSAGE_CUT)
    expect(cut).toContain(`\n${'🎩'.repeat(2000)}\n${CONTINUE_MESSAGE_CUT}\n`)
  })

  test('names the background tasks that ended after the message', () => {
    const text = getRestartContinueText(WORD, [{ id: 'b1', status: 'completed', output: null }])

    expect(text.indexOf(CONTINUE_TASKS_HEAD)).toBeGreaterThan(text.indexOf(WORD))
  })
})
