import { describe, expect, test } from 'claude-code/testing'
import {
  CONFIG,
  HANDED,
  MARKER,
  NEXT_SESSION,
  NOTE,
  NOTE_TEXT,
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
  getMissingReason,
  getRestartFailedLine,
  getRestartKeptLine,
  getWakeReason,
} from '../../hooks/thresholds.js'

const TYPED = '/hats:restart'
const WORD = 'перезапуск'
const SKILL = { tool: 'Skill', skill: 'hats:restart' }
const COMPOSER = { kind: 'composer' }
const LOOP = { kind: 'scheduled-trigger' }
const CHECKPOINT = '0123456789abcdef'
const CLEAR_ONLY = ['clear']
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
  test('the note was not saved: no chain, one line with the reason', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped($, scene), [() => scene.runSteps()])

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual([getRestartFailedLine(REASONS.noMarker)])
    expect(getChains(scene)).toEqual([])
  })

  test('the user stopped the turn: the note is saved, nothing is cleared', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)

    await finish(scene, await startTyped($, scene), getSteps(scene), { reason: 'aborted' })

    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs).toEqual(['anchoring was stopped; the note was saved.'])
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
    await submit($, TYPED, { command: getCommand(TYPED), turnId: first })
    await submit($, 'и ещё одно', { turnId: first })
    await scene.endTurn(first, { percent: 30 })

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
    await submit($, WORD, { turnId })
    await scene.callTool(30, SKILL)

    await finish(scene, turnId, getSteps(scene))

    expectGoesOn(scene, WORD)
  })

  test('queued behind the turn: bound to its own turn', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene)
    const first = await scene.startTurn(30)
    await submit($, TYPED, { command: getCommand(TYPED), turnId: first })
    await scene.endTurn(first, { percent: 30 })

    await finish(scene, await scene.startTurn(30, undefined, TYPED), getSteps(scene))

    expectGoesOn(scene, TYPED)
  })

  test('queued in a turn that crosses the threshold: no anchor request beside it', async ($, on) => {
    const scene = createScene($, { on })
    await begin(scene, { after_save: 'clear' })
    const first = await scene.startTurn(10)
    await submit($, TYPED, { command: getCommand(TYPED), turnId: first })
    await scene.endTurn(first, { percent: 56 })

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
      await submit($, WORD, { turnId: scene.world.lastTurnId })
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
    const queue = () => submit($, TYPED, { command: getCommand(TYPED), turnId: scene.world.lastTurnId })

    await scene.runAnchorTurn({ steps: [...getSteps(scene), queue] })
    expect(scene.world.runs).toEqual(['hats:anchor'])
    expect(scene.world.logs.at(-1)).toBe(RESTART_WAITING_LINE)
    await finish(scene, await scene.startTurn(58, undefined, TYPED), getSteps(scene), { percent: 58 })

    expect(scene.world.runs).toEqual(['hats:anchor', 'clear'])
    expect(getChains(scene).map((chain: any) => [chain.trigger, chain.outcome])).toEqual([['restart', 'continued']])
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
    expect(findKeptOutcome(REASONS.reloaded)).toBe('kept-plugin-reloaded')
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
