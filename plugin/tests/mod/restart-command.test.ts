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
  getOwnFile,
} from './world.ts'
import {
  CONTINUE_MESSAGE_CUT,
  CONTINUE_TASKS_HEAD,
  DONE_TEXT,
  LIMITS_TEXT,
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
  RESTART_RELOADED_LINE,
  RESTART_STARTED_TEXT,
  STOPPED,
  findKeptOutcome,
  getClearRefusal,
  getInputReason,
  getKeptLine,
  getMissingReason,
  getRestartFailedLine,
  getRestartKeptLine,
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
const APPROVE = ` --approve ${'0'.repeat(64)}`
const APPROVED = 'approved: /w/.claude/anchor-steps.json: before 0, after 1; the next anchor command carries them out\n'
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

const getOwn = (scene: any) => scene.world.getStage(getOwnFile(SESSION))

const getSent = (scene: any) =>
  scene.world.prompts.filter((prompt: any) => prompt.origin?.asUser === true).map((prompt: any) => prompt.text)

const sayInTurn = async (scene: any, turnId: string | null, text = WORD, origin: unknown = COMPOSER) => {
  await scene.send(text, { turnId, origin })
  await scene.deliver()
}

const startTyped = async (scene: any, text = TYPED, fields: Record<string, unknown> = {}) => {
  await scene.send(text, { command: getCommand(text), ...fields })

  return scene.startTurn(30, undefined, text)
}

const startWord = async (scene: any, text = WORD, origin: unknown = COMPOSER) => {
  await scene.send(text, { origin })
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

      await finish(scene, await startTyped(scene), getSteps(scene))

      expectGoesOn(scene, TYPED)
      expect(scene.world.getStage()).toMatchObject({ stage: 'cleared', marker: MARKER, save_round: 0, percent: null, clear_trigger: 'restart' })
      expect(scene.world.files.has(HANDED)).toBe(true)
      expect(scene.world.files.has(`${STAGES}/${NEXT_SESSION}.json`)).toBe(false)
    })
  }

  test('as a word the model took for the command: the same', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    const { turnId } = await startWord(scene)
    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('from the phone, through Remote Control: the same', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    const { turnId } = await startWord(scene, WORD, { kind: 'bridge' })
    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  for (const text of ['перезапуск, потом готовь выпуск', '/hats:restart потом готовь выпуск']) {
    test(`«${text}»: the message reaches the cleared session word for word`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)
      const isTyped = text.startsWith('/')

      const turnId = isTyped ? await startTyped(scene, text) : (await startWord(scene, text)).turnId
      await finish(scene, turnId, getSteps(scene))

      expectGoesOn(scene, text)
      expect(getSent(scene)[0]).toContain(`\n${text}\n`)
    })
  }

  test('the thresholds are off in this session: the command still clears', async ($, on) => {
    const scene = createScene($, { on })
    scene.world.modelWindow = 200000
    await begin(scene)

    await finish(scene, await startTyped(scene), getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(scene.world.getStage()).toMatchObject({ stage: 'cleared', marker: MARKER })
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED)])
  })

  test('past the threshold: one chain, started by the command', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.endTurn(await scene.startTurn(10), { percent: 10 })

    await finish(scene, await startTyped(scene), getSteps(scene), { percent: 58 })

    expectGoesOn(scene, TYPED)
  })

  test('the model hears once, with the first tool output, that the plugin clears', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await startTyped(scene)

    const first = await scene.runSteps()
    const second = await scene.runSteps()

    expect(first.context).toEqual([RESTART_STARTED_TEXT])
    expect(second.context).toBe(undefined)
  })

  test('a word inside another request, the skill not called: nothing starts', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send('сделай перезапуск сервера')

    await finish(scene, await scene.startTurn(30, undefined, 'сделай перезапуск сервера'), getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([])
    expect(getChains(scene)).toEqual([])
  })

  for (const call of [{ ...SKILL, skill: 'restart' }, { ...SKILL, skill: 'hats:anchor' }, { ...SKILL, agentId: 'a1' }]) {
    test(`the call ${JSON.stringify(call)} is not the command`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)
      await scene.send(WORD)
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
    await scene.send(WORD)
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

    await finish(scene, await startTyped(scene), [() => scene.runSteps()])

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartFailedLine(REASONS.noMarker)])
    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', session: null, checkpoint_id: null, outcome: 'kept-not-saved' })])
  })

  test('the user stopped the turn: the note is saved, nothing is cleared', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped(scene), getSteps(scene), { reason: 'aborted' })

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartStoppedLine(true)])
    expect(getChains(scene)).toEqual([expect.objectContaining({ checkpoint_id: CHECKPOINT, outcome: 'kept-stopped' })])
  })

  for (const isTyped of [true, false]) {
    test(`the user wrote while it saved, the command ${isTyped ? 'typed' : 'as a word'}`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)
      const turnId = isTyped ? await startTyped(scene) : (await startWord(scene)).turnId

      await finish(scene, turnId, [...getSteps(scene), () => scene.send('и ещё одно', { turnId })])

      expectKept(scene, getInputReason('composer'), 'kept-input')
    })
  }

  test('a message between the command and its turn counts as input', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(TYPED, { command: getCommand(TYPED) })
    await scene.send('и ещё одно')

    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))

    expectKept(scene, getInputReason('composer'), 'kept-input')
  })

  test('a background task the note does not name', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped(scene), getSteps(scene, { tasks: BACKGROUND }))

    expectKept(scene, getMissingReason(['b7x3k9']), 'kept-work-not-in-note')
  })

  const TEAMMATE = { id: 't9jf7very', type: 'teammate', status: 'running', description: 'Winston reviews' }

  test('a teammate beside a task the note does not name: only the task is named', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped(scene), getSteps(scene, { tasks: [TEAMMATE, ...BACKGROUND] }))

    expectKept(scene, getMissingReason(['b7x3k9']), 'kept-work-not-in-note')
  })

  test('a teammate alone does not stop the clear', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped(scene), getSteps(scene, { tasks: [TEAMMATE] }))

    expectGoesOn(scene, TYPED)
  })

  test('HANDOFF_OFF=1: the note is saved and the window stays', async ($, on) => {
    const scene = createScene($, { on, env: { HANDOFF_OFF: '1' } })
    await begin(scene)

    await finish(scene, await startTyped(scene), getSteps(scene))

    expectKept(scene, KEPT.handoffOff, 'kept-handoff-off')
    expect(scene.world.files.has(MARKER)).toBe(true)
    expect(scene.world.logs[0]).not.toContain('gives the note back')
  })

  test('HANDOFF_OFF=1 and the user wrote while it saved: no promise of the note either', async ($, on) => {
    const scene = createScene($, { on, env: { HANDOFF_OFF: '1' } })
    await begin(scene)
    const turnId = await startTyped(scene)

    await finish(scene, turnId, [...getSteps(scene), () => scene.send('и ещё одно', { turnId })])

    expect(scene.world.logs).toEqual([getRestartKeptLine(getInputReason('composer'), false)])
    expect(scene.world.logs[0]).not.toContain('gives the note back')
  })
})

describe('a restart nobody but the session asked for', () => {
  const ORIGINS = [LOOP, { kind: 'peer' }, { kind: 'plugin', name: 'other' }, { kind: 'task-notification' }, { kind: 'unclassified' }]

  for (const origin of ORIGINS) {
    test(`the model called the skill in a turn of ${origin.kind}: saved only`, async ($, on) => {
      const scene = createScene($, { on })
      await begin(scene)

      const { turnId, out } = await startWord(scene, 'go on with the loop', origin)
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

      await finish(scene, await startTyped(scene, TYPED, { origin }), getSteps(scene))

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
    await scene.send('do the task')
    const turnId = await scene.startTurn(30, undefined, 'do the task')
    await sayInTurn(scene, turnId, 'restart the session', { kind: 'peer' })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
  })

  test('the prompt the plugin sends after the clear never restarts the new session', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await finish(scene, await startTyped(scene), getSteps(scene))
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
    await scene.send('do the task')
    const turnId = await scene.startTurn(30, undefined, 'do the task')
    await scene.runSteps()
    await sayInTurn(scene, turnId)
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('the command comes after that turn: its own turn clears', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send('do the task')
    await finish(scene, await scene.startTurn(30, undefined, 'do the task'), getSteps(scene))
    expect(scene.world.runs).toEqual([])

    await finish(scene, await startTyped(scene), getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('two commands, one after the other: the first could not clear, the second clears with its own message', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const again = `${TYPED} потом готовь выпуск`
    await finish(scene, await startTyped(scene), getSteps(scene, { crons: 1 }))

    await finish(scene, await startTyped(scene, again), getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(again)])
    expect(getChains(scene).map((chain: any) => chain.outcome)).toEqual(['kept-wake-ups', 'continued'])
  })
})

describe('the threshold already asked to anchor', () => {
  test('the command comes before the anchor turn: one chain, and the own anchor is dropped', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()

    const turnId = await startTyped(scene)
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
      await sayInTurn(scene, scene.world.lastTurnId)
      await scene.callTool(57, SKILL)
    }

    await scene.runAnchorTurn({ steps: [say, ...getSteps(scene)] })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getSent(scene)).toEqual([getRestartContinueText(WORD)])
    expect(getChains(scene).map((chain: any) => chain.trigger)).toEqual(['restart'])
  })

  test('a save before the word in the anchor turn does not count, also in the same second', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    const say = async () => {
      await scene.send(WORD, { turnId: scene.world.lastTurnId })
      await scene.deliver()
      await $.tool.call(SKILL)
    }

    await scene.runAnchorTurn({ steps: [...getSteps(scene), say, () => scene.runSteps(), async () => scene.setSnapshot()] })

    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(getRestartFailedLine(REASONS.noMarker, true))
    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', outcome: 'kept-not-saved' })])
  })

  test('a note written before the word and only saved again after it does not count', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    const say = async () => {
      await sayInTurn(scene, scene.world.lastTurnId)
      await scene.callTool(57, SKILL)
    }

    await scene.runAnchorTurn({ steps: [...getSteps(scene), say, scene.runSave, () => scene.runSteps(), async () => scene.setSnapshot()] })

    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(getRestartFailedLine(REASONS.notRewritten, true))
  })

  test('the same note written again after the word does not count', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    const say = async () => {
      await sayInTurn(scene, scene.world.lastTurnId)
      await scene.callTool(57, SKILL)
    }

    await scene.runAnchorTurn({ steps: [...getSteps(scene), say, ...getSteps(scene)] })

    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(getRestartFailedLine(REASONS.notRewritten, true))
  })

  test('the command taken back from the queue never comes: the threshold clears as usual', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()

    await scene.runAnchorTurn({ steps: getSteps(scene) })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome])).toEqual([['threshold', 'continued']])
  })
})

describe('the own steps read before the command', () => {
  const startAfter = async (scene: any, runEarlier: () => Promise<unknown>) => {
    const text = `да, ${WORD}`
    await begin(scene)
    await scene.send(text)
    const turnId = await scene.startTurn(30, undefined, text)
    await runEarlier()
    await scene.callTool(30, { ...SKILL, args: WORD })

    return { turnId, text }
  }

  for (const earlier of [
    { name: 'could not be read', stdout: 'anchor-steps: boom\n' },
    { name: 'had after-steps', stdout: 'before anchor: none\nafter anchor:\n1. [general] push\n' },
  ]) {
    test(`they ${earlier.name}: forgotten, the reads of the restart count`, async ($, on) => {
      const scene = createScene($, { on })
      const { turnId, text } = await startAfter(scene, () => scene.runSteps(earlier.stdout))

      await finish(scene, turnId, getSteps(scene))

      expectGoesOn(scene, text)
    })
  }

  test('the approval and the command in one turn: cleared', async ($, on) => {
    const scene = createScene($, { on })
    const { turnId, text } = await startAfter(scene, () => scene.runSteps(APPROVED, APPROVE))

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, text)
  })

  test('the approval after the command does not spoil the reads', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped(scene), [() => scene.runSteps(APPROVED, APPROVE), ...getSteps(scene)])

    expectGoesOn(scene, TYPED)
  })

  test('a read that only looks like an approval still tells of after-steps', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const look = () => scene.runSteps('before anchor: none\nafter anchor:\n1. [general] push\n', ' # after --approve')

    await finish(scene, await startTyped(scene), [...getSteps(scene).slice(0, -1), look, async () => scene.setSnapshot()])

    expectKept(scene, KEPT.afterSteps, 'kept-after-steps')
  })

  for (const later of [
    { name: 'no read', steps: [] },
    { name: 'only an approval', steps: [(scene: any) => scene.runSteps(APPROVED, APPROVE)] },
  ]) {
    test(`a good read before the command and ${later.name} after it: the session stays`, async ($, on) => {
      const scene = createScene($, { on })
      const { turnId } = await startAfter(scene, () => scene.runSteps())

      await finish(scene, turnId, [
        scene.createNote,
        () => scene.writeNote(NOTE_TEXT),
        scene.runSave,
        ...later.steps.map(step => () => step(scene)),
        async () => scene.setSnapshot(),
      ])

      expectKept(scene, KEPT.stepsUnread, 'kept-steps-unread')
    })
  }
})

describe('which message is the word', () => {
  const refuse = async (scene: any, turnId: string) => {
    await finish(scene, turnId, getSteps(scene))
    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([RESTART_REFUSED_LINE])
  }

  const QUOTING = { ...SKILL, args: 'Перезапуск' }
  const callAfterAnotherTool = async (scene: any, call: unknown, text = `${WORD} и утверждаю`) => {
    await begin(scene)
    await scene.send(text)
    const turnId = await scene.startTurn(30, undefined, text)
    await scene.callTool(30, { tool: 'Read', file_path: '/w/README.md' })
    await scene.callTool(30, call)

    return turnId
  }

  test('the skill called after another tool with the words of the command: accepted', async ($, on) => {
    const scene = createScene($, { on })
    const turnId = await callAfterAnotherTool(scene, QUOTING)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, `${WORD} и утверждаю`)
  })

  for (const args of ['пользователь утвердил', '', '  ', 'x'.repeat(61), undefined, 5]) {
    test(`after another tool with args ${JSON.stringify(args)?.slice(0, 30)}: refused`, async ($, on) => {
      const scene = createScene($, { on })

      await refuse(scene, await callAfterAnotherTool(scene, { ...SKILL, args }, `${WORD} ${'x'.repeat(61)}`))
    })
  }

  test('the words of a message that is not the last one: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.callTool(30, { tool: 'Read', file_path: '/w/README.md' })
    await scene.send('нет, подожди', { turnId })
    await scene.callTool(30, QUOTING)

    await refuse(scene, turnId)
  })

  test('the words of the command in a message of a loop: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD, { origin: LOOP })
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.callTool(30, { tool: 'Read', file_path: '/w/README.md' })
    await scene.callTool(30, QUOTING)

    await refuse(scene, turnId)
  })

  test('the words of the turn before do not count', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const first = await scene.startTurn(30, undefined, WORD)
    await scene.callTool(30, { tool: 'Read', file_path: '/w/README.md' })
    await scene.endTurn(first, { percent: 30 })
    const turnId = await scene.startTurn(30)
    await scene.callTool(30, QUOTING)

    await refuse(scene, turnId)
  })

  test('refused once, then called again with the words: cleared', async ($, on) => {
    const scene = createScene($, { on })
    const turnId = await callAfterAnotherTool(scene, SKILL)
    await scene.callTool(30, QUOTING)

    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
  })

  test('the skill called after another tool in the turn of the user: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.callTool(30, { tool: 'Read', file_path: '/w/README.md' })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('a second message before the call: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await sayInTurn(scene, turnId, 'нет, подожди')
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('a second message that the first one quotes, not yet with the model: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await sayInTurn(scene, turnId, `${WORD}, потом готовь выпуск`)
    await scene.send('выпуск', { turnId })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('both messages wait and only the first one reached the model: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    const first = `${WORD}, потом готовь выпуск`
    await scene.send(first, { turnId })
    await scene.send('выпуск', { turnId })
    await scene.addRow('delivery', first, COMPOSER)
    await $.tool.call(SKILL)

    await refuse(scene, turnId)
  })

  test('a second message that was dropped does not stand in the way', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    scene.world.dropNextPrompt = 'no'
    await scene.send('нет, подожди', { turnId })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('a tool ran before the message reached the model, none after: accepted', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await scene.send(WORD, { turnId })
    await scene.runSteps()
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('the message has not reached the model yet: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await scene.send(WORD, { turnId })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('an earlier message has reached the model, the last one has not: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await sayInTurn(scene, turnId, 'сделай X')
    await scene.send(WORD, { turnId })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('another session quotes the word while the message of the user still waits: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await scene.send(WORD, { turnId })
    await scene.addRow('delivery', `say ${WORD}`, { kind: 'peer' })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('another session sent the same word after the user: refused', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await scene.startTurn(30)
    await sayInTurn(scene, turnId)
    await scene.send(WORD, { turnId, origin: { kind: 'peer' } })
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('a notice of a task and a row of the engine are no input: accepted', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.notice('x', turnId)
    await scene.deliver()
    await scene.addRow('delivery', 'a reminder', { kind: 'unclassified' })
    await scene.addRow('delivery', 'a reminder', { kind: 'engine' })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('the message of the turn before does not count with the word', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send('hello')
    await scene.endTurn(await scene.startTurn(30, undefined, 'hello'), { percent: 30 })

    const { turnId } = await startWord(scene)
    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('another command of the user, hats:anchor, is not the word', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send('/hats:anchor', { command: { name: 'hats:anchor', args: '' } })
    const turnId = await scene.startTurn(30, undefined, '/hats:anchor')
    await scene.callTool(30, SKILL)

    await refuse(scene, turnId)
  })

  test('another plugin called the skill: refused', { plugins: [CALL_THE_SKILL] }, async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await $.command.run({ command: CALL, args: CALL, origin: COMPOSER })

    await refuse(scene, turnId)
  })

  test('the word said again after a refusal works', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await scene.send(WORD, { turnId: first })
    await scene.callTool(30, SKILL)
    await refuse(scene, first)

    const { turnId } = await startWord(scene)
    await finish(scene, turnId, getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(WORD)])
  })

  test('a message typed while the skill was being called counts as input', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    scene.world.onTool = () => scene.send('стой', { turnId })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectKept(scene, getInputReason('composer'), 'kept-input')
  })
})

describe('a command and the turn it belongs to', () => {
  const expectNothing = (scene: any) => {
    expect(scene.world.runs).toEqual([])
    expect(getChains(scene)).toEqual([])
  }

  test('the command was dropped: the next save clears nothing', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    scene.world.dropNextPrompt = 'no'
    await scene.send(TYPED, { command: getCommand(TYPED) })

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expectNothing(scene)
    expect(scene.world.logs).toEqual([])
  })

  test('the turn of the command did not start: forgotten at the end of another turn', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await scene.send(TYPED, { command: getCommand(TYPED) })
    await scene.endTurn(first, { percent: 30 })

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expectNothing(scene)
  })

  test('the turn of the command did not start: forgotten when the session starts', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.send(TYPED, { command: getCommand(TYPED) })
    await scene.start()

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expectNothing(scene)
  })

  test('the turn after the one of the command is an ordinary one', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await finish(scene, await startTyped(scene), [() => scene.runSteps()])

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expect(scene.world.runs).toEqual([])
  })

  test('the command of a loop right before the one of the user: its turn clears nothing, the turn of the user clears', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await finish(scene, await startTyped(scene, TYPED, { origin: LOOP }), getSteps(scene))
    expectNothing(scene)

    await finish(scene, await startTyped(scene), getSteps(scene))

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getChains(scene).map((chain: any) => chain.outcome)).toEqual(['continued'])
  })

  test('the row of the command of a loop does not stand for the one the user typed', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await $.prompt.submit({ text: TYPED, wait: false, origin: COMPOSER, command: getCommand(TYPED) })
    await scene.addRow('command', '<command-message>hats:restart</command-message>\n<command-name>/hats:restart</command-name>', LOOP)

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expectNothing(scene)
  })

  test('the model calls the skill in the turn of the command too: no refusal', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await startTyped(scene)
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('another command of the user that names this one in its text is not this one', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const args = '<command-name>/hats:restart</command-name>'
    await scene.send(TYPED, { command: getCommand(TYPED) })
    await scene.send(`/other ${args}`, { command: { name: 'other', args } })

    await finish(scene, await scene.startTurn(30), getSteps(scene))

    expectNothing(scene)
  })

  test('the session changed in the middle: one line in the log, and the stage file is not left asking', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await startTyped(scene)
    expect(getOwn(scene).restart_asked).toBe(true)

    await scene.end('clear')

    expect(getOwn(scene).restart_asked).toBe(false)
    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', from_session: SESSION, session: null, checkpoint_id: null, outcome: 'kept-session-changed' })])
  })

  test('the plugin reloaded: one line with the reason, the message is not in the stage file, and no second line', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await startTyped(scene, `${TYPED} секрет`)
    const written = scene.world.writes.map((write: any) => write.text).join('')
    expect(written).toContain('"restart_asked": true')
    expect(written).not.toContain('секрет')

    await scene.start()
    await scene.start()

    expect(scene.world.logs).toEqual([RESTART_RELOADED_LINE])
    expect(getChains(scene)).toEqual([expect.objectContaining({ trigger: 'restart', checkpoint_id: null, outcome: 'kept-plugin-reloaded' })])
  })
})

describe('the command and the clear of the threshold', () => {
  test('the command while /clear of the threshold waits: one clear, two lines', { plugins: [HOLD_CLEAR], timeoutMs: 30000 }, async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'clear' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSteps(scene) })

    await finish(scene, await startTyped(scene), getSteps(scene), { percent: 58 })
    await scene.releaseClear()
    await scene.world.clock.advance(2000)

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED)])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome]).sort()).toEqual([
      ['restart', 'continued'],
      ['threshold', 'kept-input'],
    ])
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

    await finish(scene, await startTyped(scene), [() => scene.runSteps()], { percent: 58 })

    expect(scene.world.logs.at(-1)).toBe(getRestartFailedLine(REASONS.noMarker, true))
  })
})

describe('the prompt names the work that ended while the session saved', () => {
  const getNotice = (id: string) =>
    `<task-notification>\n<task-id>${id}</task-id>\n<output-file>/tmp/${id}.output</output-file>\n<status>completed</status>\n</task-notification>`
  const getTask = (id: string) => ({ id, status: 'completed', output: `/tmp/${id}.output` })

  test('a task whose notice came after the word and before the skill, and none from before the word', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    await scene.notice(getNotice('before'))
    await scene.send(WORD)
    const turnId = await scene.startTurn(30, undefined, WORD)
    await scene.notice(getNotice('between'), turnId)
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expect(getSent(scene)).toEqual([getRestartContinueText(WORD, [getTask('between')])])
  })

  test('a task that ended in the anchor turn before the word', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    const say = async () => {
      await scene.notice(getNotice('early'), scene.world.lastTurnId!)
      await sayInTurn(scene, scene.world.lastTurnId)
      await scene.callTool(57, SKILL)
    }

    await scene.runAnchorTurn({ steps: [say, ...getSteps(scene)] })

    expect(getSent(scene)).toEqual([getRestartContinueText(WORD, [getTask('early')])])
  })

  test('a task whose notice came after the command', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const turnId = await startTyped(scene)
    const notice = '<task-notification>\n<task-id>b7x3k9</task-id>\n<output-file>/tmp/b7.output</output-file>\n<status>completed</status>\n</task-notification>'

    await finish(scene, turnId, [() => scene.notice(notice, turnId), ...getSteps(scene)])

    expect(scene.world.runs).toEqual(CLEAR_ONLY)
    expect(getSent(scene)).toEqual([getRestartContinueText(TYPED, [{ id: 'b7x3k9', status: 'completed', output: '/tmp/b7.output' }])])
  })
})

describe('the end of a turn by the command in the log, after /clear', () => {
  const restart = async ($: any, scene: any) => {
    await begin(scene)
    await finish(scene, await startTyped(scene), getSteps(scene))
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
    const turnId = await startTyped(scene)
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
    await scene.send('hello')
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
    await finish(scene, await startTyped(scene, `${TYPED} секрет`), getSteps(scene))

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
        await finish(scene, await startTyped(scene), getSteps(scene))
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

  test('asks to keep to the limits of the note and to check what is done, as after the threshold', () => {
    for (const text of [getRestartContinueText(WORD), getContinueText(56)]) {
      expect(text).toContain(LIMITS_TEXT)
      expect(text).toContain(DONE_TEXT)
    }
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
