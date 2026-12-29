import { describe, expect, test } from 'claude-code/testing'
import {
  NEXT_SESSION,
  NOTE_TEXT,
  SESSION,
  STAGES,
  STAGE_FILE,
  START,
  STATE,
  TELL_DROPS,
  THRESHOLDS,
  createBashResult,
  createScene,
  getOwnFile,
} from './world.ts'

const MINUTE = 60 * 1000
const AGENT = { tool: 'Agent', description: 'probe', prompt: 'Reply OK.' }
const READ = { tool: 'Read', file_path: '/w/README.md' }
const HOLDERS = [
  { id: 'b1shell', type: 'shell', status: 'running', description: 'sleep 180' },
]
const NEXT_FILE = `${STAGES}/${NEXT_SESSION}.json`
const OWN_FILE = getOwnFile(SESSION)
const NEXT_OWN_FILE = getOwnFile(NEXT_SESSION)
const WINDOW_400K = { rawMaxTokens: 400000, autoCompactThreshold: 367000, isAutoCompactEnabled: true }
const ANCHOR = 'hats:anchor'
const ANCHOR_AND_CLEAR = [
  ANCHOR,
  'clear',
]
const DRAIN = { after_save: 'tell', drain: true, drain_minutes: 5 }
const WAIT_GOES_ON = 'the plugin reloaded while anchoring waited for background work; the session still anchors by itself at the end of a later turn.'

const useFile = (scene: any, fields: Record<string, unknown> = {}) =>
  scene.world.setFile(THRESHOLDS, JSON.stringify({ warn_percent: 45, save_percent: 55, after_save: 'clear', ...fields }))

const setHat = (scene: any, fields: Record<string, unknown> = {}) =>
  scene.world.setFile(`${STATE}/hat-usage.json`, JSON.stringify({
    worn: 'work',
    five_hour: null,
    weekly: null,
    measured_at: null,
    has_a_hat_to_switch_to: false,
    auto_switch_on: true,
    credential_service: 'Claude Code-credentials',
    switch_covers: { five_hour: false, seven_day: false },
    alive_at: new Date(START).toISOString(),
    written_at: '2026-11-14T12:00:00Z',
    ...fields,
  }))

const getSaveSteps = (scene: any) => [
  () => scene.runSteps(),
  scene.createNote,
  () => scene.writeNote(NOTE_TEXT),
  scene.runSave,
  () => scene.runSteps(),
  async () => scene.setSnapshot(),
]

const callAgent = async (scene: any, percent: number) => {
  scene.world.nextToolAnswer = createBashResult('ran')
  const out = await scene.callTool(percent, AGENT)
  scene.world.nextToolAnswer = null

  return out
}

const runTurn = async (scene: any, start: number | undefined, end: number, tasks: unknown[] = []) => {
  const turnId = await scene.startTurn(start)
  scene.setSnapshot({ tasks })
  await scene.endTurn(turnId, { percent: end })
}

const runManualAnchor = async (scene: any, percent: number) => {
  const turnId = await scene.startTurn(percent)
  for (const step of getSaveSteps(scene)) await step()
  await scene.endTurn(turnId, { percent })
}

const getContextOfPrompt = async (scene: any) => {
  await scene.prompt('next')

  return scene.world.prompts.at(-1).context ?? []
}

const saveAndClear = async (scene: any) => {
  await scene.askToAnchor()
  await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
  expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
}

const getWaitLines = (scene: any) => scene.world.logs.filter((line: string) => line.startsWith('anchoring waits for'))

describe('the file of a session that has nothing to tell Hats', () => {
  test('the own clear: no stage file for the new session, its time is in the file of the mod', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)

    await saveAndClear(scene)
    await runTurn(scene, undefined, 10)

    expect(scene.world.files.has(NEXT_FILE)).toBe(false)
    expect(scene.world.getStage(NEXT_OWN_FILE)).toMatchObject({ session: NEXT_SESSION, cleared_at: expect.stringMatching(/^2026-11-14T12:/), save_armed: true })
  })

  test('its first warning makes the stage file, and the time of the clear goes on in it', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndClear(scene)
    await runTurn(scene, undefined, 10)

    await runTurn(scene, 10, 47)

    expect(scene.world.getStage(NEXT_FILE)).toMatchObject({ stage: 'warned', warn_round: 1, cleared_at: expect.stringMatching(/^2026-11-14T12:/) })
  })

  test('the stage file wins over the file of the mod', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.start()
    await runTurn(scene, 10, 10)
    expect(scene.world.getStage(OWN_FILE)).toMatchObject({ save_armed: true })
    const record = { session: SESSION, stage: 'saved', warn_round: 1, save_round: 1, percent: 56, warn_percent: 45, save_percent: 55, save_armed: false }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([])
  })

  test('its name is one that the snapshot hook removes with its own old files', () => {
    expect(OWN_FILE.split('/').at(-1)).toMatch(/^[A-Za-z0-9-]{1,80}\.json$/)
  })
})

describe('the drain in the pause after the own clear', () => {
  const warnInPause = async (scene: any) => {
    useFile(scene)
    await saveAndClear(scene)
    useFile(scene, { drain: true, drain_minutes: 5 })
    await runTurn(scene, undefined, 10)
    await scene.startTurn(10)
    const out = await scene.callTool(47, READ)
    expect(out.context?.[0]).toContain('Hats context threshold')
  }

  test('a warning and the anchor threshold in one turn: new work is not refused', async ($, on) => {
    const scene = createScene($, { on })
    await warnInPause(scene)

    const between = await callAgent(scene, 48)
    const past = await callAgent(scene, 56)

    expect(between.deny).toBe(undefined)
    expect(past.deny).toBe(undefined)
  })

  test('the pause over in the same round: refused until the session is asked', async ($, on) => {
    const scene = createScene($, { on })
    await warnInPause(scene)
    await scene.world.clock.advance(10 * MINUTE)

    expect((await callAgent(scene, 48)).deny).toContain('Hats drain')
  })
})

describe('a reload with no stage yet', () => {
  for (const after of ['tell', 'offer_clear', 'clear']) {
    test(`the anchor threshold passed in a turn stopped by the user, action ${after}: anchored at the next turn end`, async ($, on) => {
      const scene = createScene($, { on })
      useFile(scene, { warn_percent: null, save_percent: 90, after_save: after })
      await scene.start()
      const turnId = await scene.startTurn(50)
      await scene.callTool(92, READ)
      await scene.endTurn(turnId, { percent: 92, reason: 'aborted' })
      expect(scene.world.files.has(STAGE_FILE)).toBe(false)
      expect(scene.world.getStage(OWN_FILE)).toMatchObject({ save_armed: true, save_reached: true })

      await scene.start()
      await runTurn(scene, 92, 92)

      expect(scene.world.runs).toEqual([ANCHOR])
    })
  }

  test('passed after the last reading of that turn: anchored too', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'offer_clear' })
    await scene.start()
    const turnId = await scene.startTurn(30)
    await scene.endTurn(turnId, { percent: 92, reason: 'aborted' })

    await scene.start()
    await runTurn(scene, 92, 92)

    expect(scene.world.runs).toEqual([ANCHOR])
  })
})

describe('an anchor said by the user past the threshold', () => {
  test('in a session that was never below it: counts as the save', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.start()

    await runManualAnchor(scene, 92)

    expect(scene.world.getStage()).toMatchObject({ stage: 'saved', reason: 'manual', percent: 92 })
    expect(scene.world.runs).toEqual([])
  })

  test('in the pause after the own clear, after its line: counts as the save', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await saveAndClear(scene)
    await runTurn(scene, undefined, 10)
    await runTurn(scene, 10, 56)
    expect(scene.world.logs.at(-1)).toContain('Say "anchor" to save.')
    expect(scene.world.files.has(NEXT_FILE)).toBe(false)

    await runManualAnchor(scene, 57)

    expect(scene.world.getStage(NEXT_FILE)).toMatchObject({ stage: 'saved', reason: 'manual', percent: 57 })
    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
  })
})

describe('the line of a wait after a failed save', () => {
  test('the window: the second wait says what is left of the first deadline', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, DRAIN)
    await scene.start()
    await runTurn(scene, 10, 10)
    await runTurn(scene, 10, 56, HOLDERS)
    await scene.world.clock.advance(2 * MINUTE)
    await runTurn(scene, 56, 56)
    await scene.runAnchorTurn({ steps: [] })

    await runTurn(scene, 56, 56, HOLDERS)
    await runTurn(scene, 56, 56, HOLDERS)

    expect(getWaitLines(scene)).toEqual([
      'anchoring waits for 1 background job, up to 5 min (drain).',
      'anchoring waits for 1 background job, up to 3 min (drain).',
    ])
  })

  test('a hat limit: the same', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { ...DRAIN, warn_percent: 80, save_percent: 90 })
    setHat(scene)
    await scene.start()
    scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: 82, resetsAt: '2026-11-14T15:00:00.000Z' }]
    await runTurn(scene, 10, 10, HOLDERS)
    await scene.world.clock.advance(2 * MINUTE)
    await runTurn(scene, 10, 10)
    expect(scene.world.runs).toEqual([ANCHOR])
    await scene.runAnchorTurn({ steps: [], endPercent: 10 })

    await runTurn(scene, 10, 10, HOLDERS)

    expect(getWaitLines(scene).length).toBe(2)
  })

  test('a hat limit whose wait was called off and began again with the same deadline: a line too', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { ...DRAIN, warn_percent: 80, save_percent: 90 })
    setHat(scene)
    await scene.start()
    scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: 82, resetsAt: '2026-11-14T15:00:00.000Z' }]
    const turnId = await scene.startTurn(10)
    await scene.callTool(10, READ)
    scene.setSnapshot({ tasks: HOLDERS })
    await scene.endTurn(turnId, { percent: 10 })
    const first = scene.world.getStage().limits.five_hour.waiting
    setHat(scene, { has_a_hat_to_switch_to: true, switch_covers: { five_hour: true, seven_day: true } })
    await runTurn(scene, 10, 10, HOLDERS)
    expect(scene.world.getStage().limits.five_hour.waiting.cancelled_at).not.toBe(null)
    setHat(scene)

    await runTurn(scene, 10, 10, HOLDERS)

    expect(scene.world.getStage().limits.five_hour.waiting).toMatchObject({ until: first.until, cancelled_at: null })
    expect(getWaitLines(scene).length).toBe(2)
  })

  test('a hat limit whose wait was called off and began again with the same deadline: a line too', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { ...DRAIN, warn_percent: 80, save_percent: 90 })
    setHat(scene)
    await scene.start()
    scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: 82, resetsAt: '2026-11-14T15:00:00.000Z' }]
    const turnId = await scene.startTurn(10)
    await scene.callTool(10, READ)
    scene.setSnapshot({ tasks: HOLDERS })
    await scene.endTurn(turnId, { percent: 10 })
    const first = scene.world.getStage().limits.five_hour.waiting
    setHat(scene, { has_a_hat_to_switch_to: true, switch_covers: { five_hour: true, seven_day: true } })
    await runTurn(scene, 10, 10, HOLDERS)
    expect(scene.world.getStage().limits.five_hour.waiting.cancelled_at).not.toBe(null)
    setHat(scene)

    await runTurn(scene, 10, 10, HOLDERS)

    expect(scene.world.getStage().limits.five_hour.waiting).toMatchObject({ until: first.until, cancelled_at: null })
    expect(getWaitLines(scene).length).toBe(2)
  })
})

describe('a reload in a wait for background work', () => {
  const waitAndReload = async (scene: any) => {
    useFile(scene, DRAIN)
    await scene.start()
    await runTurn(scene, 10, 10)
    await runTurn(scene, 10, 56, HOLDERS)
    expect(scene.world.getStage()).toMatchObject({ stage: 'waiting', save_round: 1 })
    await scene.start()
  }

  test('the line says that the session goes on to anchor by itself', async ($, on) => {
    const scene = createScene($, { on })

    await waitAndReload(scene)

    expect(scene.world.logs.at(-1)).toBe(WAIT_GOES_ON)
  })

  test('the anchor after it is the same round, so Hats tells it once', async ($, on) => {
    const scene = createScene($, { on })
    await waitAndReload(scene)

    await runTurn(scene, 56, 56)

    expect(scene.world.getStage()).toMatchObject({ stage: 'requested', save_round: 1 })
  })

  test('two reloads and a second wait: still the same round', async ($, on) => {
    const scene = createScene($, { on })
    await waitAndReload(scene)
    await scene.start()

    await runTurn(scene, 56, 56, HOLDERS)
    const again = scene.world.getStage()
    await runTurn(scene, 56, 56)

    expect(again).toMatchObject({ stage: 'waiting', save_round: 1 })
    expect(scene.world.getStage()).toMatchObject({ stage: 'requested', save_round: 1 })
  })

  test('the stage file of a plugin without the new fields: still the same round', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, DRAIN)
    const record = { session: SESSION, stage: 'waiting', warn_round: 1, save_round: 1, percent: 56, warn_percent: 45, save_percent: 55 }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))
    await scene.start()

    await runTurn(scene, 56, 56)

    expect(scene.world.getStage()).toMatchObject({ stage: 'requested', save_round: 1 })
  })

  test('the window below the threshold, one more reload, and past it again: a new round', async ($, on) => {
    const scene = createScene($, { on })
    await waitAndReload(scene)

    await runTurn(scene, 50, 50)
    await scene.start()
    await runTurn(scene, undefined, 56)

    expect(scene.world.getStage()).toMatchObject({ stage: 'requested', save_round: 2 })
  })
})

describe('a save disarmed before a reload', () => {
  test('by the pause: no mark, no refusal and no anchor when the 10 minutes are over', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await saveAndClear(scene)
    await runTurn(scene, undefined, 10)
    await runTurn(scene, 10, 56)
    expect(scene.world.logs.at(-1)).toContain('not anchoring within 10 minutes')

    await scene.start()
    await scene.world.clock.advance(10 * MINUTE)
    const turnId = await scene.startTurn(56)
    const agent = await callAgent(scene, 56)
    await scene.endTurn(turnId, { percent: 56 })

    expect(agent.deny).toBe(undefined)
    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
  })

  test('by a window that went off: no anchor when it is on again', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.start()
    await runTurn(scene, 10, 10)
    const whole = scene.world.breakdown
    scene.world.breakdown = WINDOW_400K
    await runTurn(scene, 10, 10)
    scene.world.breakdown = whole

    await scene.start()
    await runTurn(scene, 56, 56)

    expect(scene.world.runs).toEqual([])
  })
})

describe('a note saved in a stopped anchor', () => {
  test('a reload after it: the line still offers /clear', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene), reason: 'aborted' })
    expect(scene.world.getStage()).toMatchObject({ stage: 'interrupted' })

    await scene.start()
    await scene.start()

    expect((await getContextOfPrompt(scene))[0]).toContain('to type /clear')
  })
})

describe('the time of the own clear', () => {
  test('in the future, after the clock went back: no pause', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    const record = {
      session: SESSION,
      stage: 'warned',
      warn_round: 1,
      save_round: 0,
      percent: 47,
      warn_percent: 45,
      save_percent: 55,
      cleared_at: '2026-11-14T13:00:00Z',
    }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))
    await scene.start()

    await runTurn(scene, 56, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })
})

describe('the own prompt after the clear, stopped by its own hook', () => {
  const clearWithIdRead = async ($: any, scene: any, onIdRead: () => Promise<unknown>) => {
    useFile(scene)
    scene.world.onBoxRead = async (count: number) => {
      if (count !== 3) return
      scene.world.onIdRead = async () => {
        scene.world.onIdRead = null
        await onIdRead()
      }
    }
    await saveAndClear(scene)
  }
  const getEndLines = (scene: any) => scene.world.logs.filter((line: string) => /^(drop|cleared)/.test(line))

  test('a hook of the mod failed: the reason names it and what to type', { plugins: [TELL_DROPS] }, async ($, on) => {
    const scene = createScene($, { on })

    await clearWithIdRead($, scene, async () => {
      scene.world.sessionIdDenials = 1
      await $.turn.start({ text: 'go', turnId: 'other-turn' })
    })

    expect(getEndLines(scene)).toEqual([
      'drop: hats: a plugin hook failed, so the session does not go on by itself; the note is in context — type "continue"',
    ])
  })

  test('another session is open: the reason names it and what to do', { plugins: [TELL_DROPS] }, async ($, on) => {
    const scene = createScene($, { on })

    await clearWithIdRead($, scene, async () => {
      scene.world.sessionId = SESSION
    })

    expect(getEndLines(scene)).toEqual([
      'drop: hats: another session is open, so the cleared one does not go on by itself; open it with /resume and type "continue"',
    ])
  })
})
