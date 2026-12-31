import { describe, expect, test } from 'claude-code/testing'
import {
  NEXT_SESSION,
  NOTE_TEXT,
  REFUSE_PROMPTS_OF_A_CLEAR,
  SESSION,
  STAGES,
  STAGE_FILE,
  START,
  STATE,
  THRESHOLDS,
  createBashResult,
  createScene,
  getBreakdownAsks,
  getOwnFile,
} from './world.ts'
import { HOOK_FAILED_DROP } from '../../hooks/thresholds.js'

const MINUTE = 60 * 1000
const AGENT = { tool: 'Agent', description: 'probe', prompt: 'Reply OK.' }
const READ = { tool: 'Read', file_path: '/w/README.md' }
const HOLDERS = [
  { id: 'b1shell', type: 'shell', status: 'running', description: 'sleep 180' },
]
const NEXT_FILE = `${STAGES}/${NEXT_SESSION}.json`
const HAT_USAGE = `${STATE}/hat-usage.json`
const FIVE_RESETS = '2026-11-14T15:00:00.000Z'
const WINDOW_400K = { rawMaxTokens: 400000, autoCompactThreshold: 367000, isAutoCompactEnabled: true }
const WINDOW_OFF = 'context thresholds are off in this session'
const ANCHOR = 'hats:anchor'
const ANCHOR_AND_CLEAR = [
  ANCHOR,
  'clear',
]
const NOT_CONTINUED = 'cleared; the note is in context, but the session did not go on by itself — type "continue".'

const useFile = (scene: any, fields: Record<string, unknown> = {}) =>
  scene.world.setFile(THRESHOLDS, JSON.stringify({ warn_percent: 45, save_percent: 55, after_save: 'clear', ...fields }))

const setHat = (scene: any) =>
  scene.world.setFile(HAT_USAGE, JSON.stringify({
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
  }))

const setFive = (scene: any, percent: number) => {
  scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: percent, resetsAt: FIVE_RESETS }]
}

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

const getContextOfPrompt = async (scene: any) => {
  await scene.prompt('next')

  return scene.world.prompts.at(-1).context ?? []
}

const getRestartLines = (scene: any) => scene.world.logs.filter((line: string) => line.includes('this session restarts after saving'))

const saveAndClear = async (scene: any) => {
  await scene.askToAnchor()
  await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
}

const keepAfterSave = async (scene: any) => {
  scene.world.isPluginGone = true
  await saveAndClear(scene)
  expect(scene.world.getStage()).toMatchObject({ stage: 'kept' })
}

describe('the deadline of a wait for background work', () => {
  const waitThenFail = async (scene: any) => {
    useFile(scene, { drain: true, drain_minutes: 5 })
    await scene.start()
    await runTurn(scene, 10, 10)
    await runTurn(scene, 10, 56, HOLDERS)
    expect(scene.world.getStage()).toMatchObject({ stage: 'waiting', drain_minutes: 5 })
    await scene.world.clock.advance(2 * MINUTE)
    await runTurn(scene, 56, 56)
    expect(scene.world.runs).toEqual([ANCHOR])
    await scene.runAnchorTurn({ steps: [] })
    expect(scene.world.getStage()).toMatchObject({ stage: 'failed' })
  }

  test('a wait after a failed save goes on to the deadline of the first one', async ($, on) => {
    const scene = createScene($, { on })
    await waitThenFail(scene)
    useFile(scene, { drain: true, drain_minutes: 30 })

    await runTurn(scene, 56, 56, HOLDERS)
    const again = { stage: scene.world.getStage(), runs: [...scene.world.runs] }
    await scene.world.clock.advance(3 * MINUTE)
    await runTurn(scene, 56, 56, HOLDERS)

    expect(again.stage).toMatchObject({ stage: 'waiting', drain_minutes: 5 })
    expect(again.runs).toEqual([ANCHOR])
    expect(scene.world.runs).toEqual([ANCHOR, ANCHOR])
  })

  test('the window below the threshold in between: the next wait starts its own', async ($, on) => {
    const scene = createScene($, { on })
    await waitThenFail(scene)

    await runTurn(scene, 50, 50)
    await runTurn(scene, 50, 56, HOLDERS)
    await scene.world.clock.advance(3 * MINUTE)
    await runTurn(scene, 56, 56, HOLDERS)

    expect(scene.world.getStage()).toMatchObject({ stage: 'waiting' })
    expect(scene.world.runs).toEqual([ANCHOR])
  })
})

describe('a reload of the plugin past a threshold', () => {
  test('past the save threshold before any save: the session is anchored and cleared', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.start()
    await runTurn(scene, 10, 10)
    await scene.startTurn(10)
    await scene.callTool(56, READ)

    await scene.start()
    await runTurn(scene, 56, 56)
    expect(scene.world.runs).toEqual([ANCHOR])
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })

    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
    expect(scene.world.getStage()).toMatchObject({ stage: 'cleared', save_round: 1 })
  })

  test('between the thresholds: the anchor comes at the save threshold, the warning not again', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.start()
    await runTurn(scene, 10, 47)

    await scene.start()
    await runTurn(scene, 47, 48)
    const between = { runs: [...scene.world.runs], stage: scene.world.getStage() }
    await runTurn(scene, 48, 56)

    expect(between.runs).toEqual([])
    expect(between.stage).toMatchObject({ stage: 'warned', warn_round: 1 })
    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('a stage file of an older plugin, warned and never saved: anchored', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    const record = { session: SESSION, stage: 'warned', warn_round: 1, save_round: 0, percent: 47, warn_percent: 45, save_percent: 55 }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))
    await scene.start()

    await runTurn(scene, 92, 92)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  for (const stage of ['saved', 'kept', 'interrupted', 'failed', 'requested']) {
    test(`a stage file of an older plugin with the stage ${stage}: not anchored again`, async ($, on) => {
      const scene = createScene($, { on })
      useFile(scene)
      const record = { session: SESSION, stage, warn_round: 1, save_round: 1, percent: 56, warn_percent: 45, save_percent: 55 }
      scene.world.setFile(STAGE_FILE, JSON.stringify(record))
      await scene.start()

      await runTurn(scene, 92, 92)

      expect(scene.world.runs).toEqual([])
    })
  }

  test('while it waited for background work: the anchor comes at the next turn end', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { drain: true, drain_minutes: 5 })
    await scene.start()
    await runTurn(scene, 10, 10)
    await runTurn(scene, 10, 56, HOLDERS)

    await scene.start()
    expect(scene.world.getStage()).toMatchObject({ stage: 'interrupted', reason: 'plugin reloaded' })
    await runTurn(scene, 56, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('already saved by this session: not saved a second time', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await keepAfterSave(scene)

    await scene.start()
    await runTurn(scene, 58, 58)
    await runTurn(scene, 58, 60)

    expect(scene.world.runs).toEqual([ANCHOR])
    expect(scene.world.getStage()).toMatchObject({ stage: 'kept' })
  })

  test('the anchor of the user after a request cut by the reload counts as the save', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    await scene.start()
    expect(scene.world.getStage()).toMatchObject({ stage: 'interrupted' })

    const turnId = await scene.startTurn(56)
    for (const step of getSaveSteps(scene)) await step()
    await scene.endTurn(turnId, { percent: 58 })

    expect(scene.world.getStage()).toMatchObject({ stage: 'saved', reason: 'manual', save_round: 1, percent: 58, save_percent: 55 })
    expect(scene.world.runs).toEqual([ANCHOR])
    expect((await getContextOfPrompt(scene))[0]).toContain('to type /clear')
  })
})

describe('the pause after the own clear', () => {
  test('a reload in it: no restart mark, no refusal and no anchor', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await saveAndClear(scene)
    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
    await runTurn(scene, undefined, 10)
    const lines = getRestartLines(scene).length

    await scene.start()
    const turnId = await scene.startTurn(10)
    const agent = await callAgent(scene, 56)
    await scene.endTurn(turnId, { percent: 56 })
    const context = await getContextOfPrompt(scene)

    expect(agent.deny).toBe(undefined)
    expect(getRestartLines(scene).length).toBe(lines)
    expect(context).toEqual([])
    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
    expect(scene.world.getStage(getOwnFile(NEXT_SESSION))).toMatchObject({ save_reached: false, cleared_at: expect.stringMatching(/^2026-11-14T12:/) })
  })

  test('a reload after it: the refusals work', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await saveAndClear(scene)
    await runTurn(scene, undefined, 10)
    await scene.world.clock.advance(10 * MINUTE)

    await scene.start()
    await scene.startTurn(10)

    expect((await callAgent(scene, 56)).deny).toContain('Hats restart')
  })

  test('the window past the threshold in the anchor of a limit: new work is not refused', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await saveAndClear(scene)
    await runTurn(scene, undefined, 10)
    setHat(scene)
    setFive(scene, 81)
    await runTurn(scene, 10, 52)
    expect(scene.world.runs).toEqual([...ANCHOR_AND_CLEAR, ANCHOR])
    scene.world.isPluginGone = true
    await scene.ownAnchor()
    scene.world.releaseRuns()
    await scene.world.clock.settle()
    const turnId = await scene.startTurn(52)
    for (const step of getSaveSteps(scene)) await step()
    await scene.endTurn(turnId, { percent: 58 })
    expect(scene.world.getStage(NEXT_FILE)).toMatchObject({ stage: 'kept' })

    expect((await callAgent(scene, 58)).deny).toBe(undefined)
    expect(scene.world.getStage(NEXT_FILE)).toMatchObject({ save_reached: false })
  })
})

describe('the restart line of a second round', () => {
  const crossAgain = async (scene: any) => {
    useFile(scene, { warn_percent: null })
    await keepAfterSave(scene)
    await runTurn(scene, 58, 50)
    await scene.startTurn(50)
    await scene.callTool(56, READ)
  }

  test('before its save it does not offer /clear', async ($, on) => {
    const scene = createScene($, { on })
    await crossAgain(scene)

    const [line] = await getContextOfPrompt(scene)

    expect(line).toContain('The note is not saved yet')
    expect(line).not.toContain('/clear')
  })

  test('a reload before its save: it does not offer /clear, and the turn end anchors', async ($, on) => {
    const scene = createScene($, { on })
    await crossAgain(scene)

    await scene.start()
    scene.world.percent = 56
    const [line] = await getContextOfPrompt(scene)
    await runTurn(scene, 56, 56)

    expect(line).toContain('The note is not saved yet')
    expect(line).not.toContain('/clear')
    expect(scene.world.runs).toEqual([ANCHOR, ANCHOR])
  })
})

describe('a limit anchored before by another session', () => {
  const takeOver = async (scene: any) => {
    useFile(scene, { warn_percent: 80, save_percent: 90 })
    setHat(scene)
    const save = { cell: 'Claude Code-credentials', resets_at: '2026-11-14T15:00:00Z', saved_at: '2026-11-14T11:00:00Z' }
    scene.world.setFile(`${STATE}/limit-save-Claude-Code-credentials-five_hour.json`, JSON.stringify(save))
    await scene.start()
    setFive(scene, 82)
    await runTurn(scene, 10, 10)
    expect(scene.world.runs).toEqual([])
  }

  test('is kept apart from a real warning and a real anchor, so Hats has nothing to tell', async ($, on) => {
    const scene = createScene($, { on })
    await takeOver(scene)

    expect(scene.world.getStage().limits.five_hour).toMatchObject({ warned: null, asked: null, taken: { percent: 82 } })
  })

  test('the action changes from clear: the session is warned and anchored by the limit', async ($, on) => {
    const scene = createScene($, { on })
    await takeOver(scene)
    useFile(scene, { warn_percent: 80, save_percent: 90, after_save: 'tell' })

    const turnId = await scene.startTurn(10)
    const out = await scene.callTool(10, READ)
    await scene.endTurn(turnId, { percent: 10 })

    expect(out.context?.[0]).toContain('Hats limit threshold')
    expect(scene.world.runs).toEqual([ANCHOR])
    expect(scene.world.getStage().limits.five_hour).toMatchObject({ asked: { percent: 82 } })
  })

  test('a reload with clear still set: no anchor and no second line', async ($, on) => {
    const scene = createScene($, { on })
    await takeOver(scene)
    const logs = scene.world.logs.length

    await scene.start()
    const turnId = await scene.startTurn(10)
    const out = await scene.callTool(10, READ)
    await scene.endTurn(turnId, { percent: 10 })

    expect(out.context ?? []).toEqual([])
    expect(scene.world.runs).toEqual([])
    expect(scene.world.logs.length).toBe(logs)
  })

  test('with the drain on it refuses no background work', async ($, on) => {
    const scene = createScene($, { on })
    await takeOver(scene)
    useFile(scene, { warn_percent: 80, save_percent: 90, drain: true, drain_minutes: 5 })

    await scene.startTurn(10)

    expect((await callAgent(scene, 10)).deny).toBe(undefined)
  })
})

describe('the window thresholds going off in the middle of a request', () => {
  test('a checked save: interrupted with the reason, never saved', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    scene.world.breakdown = WINDOW_400K

    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })

    expect(scene.world.getStageWrites().map((write: any) => write.stage)).not.toContain('saved')
    expect(scene.world.getStage()).toMatchObject({ stage: 'interrupted', reason: WINDOW_OFF })
    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('a failed save: no promise of another try', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    scene.world.breakdown = WINDOW_400K

    await scene.runAnchorTurn({ steps: [] })

    expect(scene.world.logs.at(-1)).toBe('the session was not anchored: no marker this turn. Say "anchor" to try again.')
  })

  test('the thresholds back on: the note of that request counts as saved', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    const whole = scene.world.breakdown
    scene.world.breakdown = WINDOW_400K
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    scene.world.breakdown = whole

    await scene.startTurn(58)

    expect((await getContextOfPrompt(scene))[0]).toContain('to type /clear')
  })
})

describe('two tool calls at once when the window has to be checked', () => {
  const startUnchecked = async (scene: any) => {
    useFile(scene, { after_save: 'tell' })
    await scene.start()
    await runTurn(scene, 10, 10)
    useFile(scene, { warn_percent: null, save_percent: null })
    await scene.startTurn(10)
    useFile(scene, { after_save: 'tell' })
    scene.world.percent = 47
  }

  test('one check, and both take its answer', async ($, on) => {
    const scene = createScene($, { on })
    await startUnchecked(scene)
    scene.world.breakdown = WINDOW_400K
    const asks = getBreakdownAsks(scene.world)

    const outs = await Promise.all([
      $.tool.call(READ),
      $.tool.call({ ...READ, file_path: '/w/other.md' }),
    ])

    expect(getBreakdownAsks(scene.world) - asks).toBe(1)
    expect(outs.map((out: any) => out.context ?? [])).toEqual([[], []])
    expect(scene.world.logs.filter((line: string) => line.startsWith(WINDOW_OFF)).length).toBe(1)
    expect(scene.world.files.has(STAGE_FILE)).toBe(false)
  })

  test('the second call waits for the check of the first, it does not go by the earlier answer', async ($, on) => {
    const scene = createScene($, { on })
    await startUnchecked(scene)
    scene.world.breakdown = WINDOW_400K
    let release = () => {}
    const held = new Promise<void>(resolve => {
      release = resolve
    })
    scene.world.onBreakdown = () => held

    const first = $.tool.call(READ)
    await scene.world.clock.settle()
    const second = $.tool.call({ ...READ, file_path: '/w/other.md' })
    await scene.world.clock.settle()
    release()
    const outs = await Promise.all([first, second])

    expect(outs.map((out: any) => out.context ?? [])).toEqual([[], []])
    expect(scene.world.files.has(STAGE_FILE)).toBe(false)
  })
})

describe('the prompt after the own clear that did not enter', () => {
  test('dropped beneath: one line says what to type', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    scene.world.onClear = async () => {
      scene.world.dropNextPrompt = 'Esc'
    }

    await saveAndClear(scene)

    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
    expect(scene.world.logs.filter((line: string) => line.startsWith('cleared'))).toEqual([NOT_CONTINUED])
  })

  test('stopped by the last check: the reason itself says what to type, no second line', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    scene.world.onBoxRead = async (count: number) => {
      if (count === 3) scene.world.sessionIdDenials = 1
    }

    await saveAndClear(scene)

    expect(scene.world.prompts).toEqual([scene.world.prompts[0]])
    expect(HOOK_FAILED_DROP).toContain('type "continue"')
    expect(scene.world.logs.filter((line: string) => line.startsWith('cleared'))).toEqual([])
  })

  test('sent only after /clear has ended, as Claude Code 2.1.358 demands', { plugins: [REFUSE_PROMPTS_OF_A_CLEAR] }, async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)

    await saveAndClear(scene)

    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
    expect(scene.world.prompts.filter((prompt: any) => prompt.origin?.asUser === true)).toHaveLength(1)
    expect(scene.world.logs.filter((line: string) => line.startsWith('cleared'))).toEqual([])
  })

  test('entered: no line', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)

    await saveAndClear(scene)

    expect(scene.world.runs).toEqual(ANCHOR_AND_CLEAR)
    expect(scene.world.logs.filter((line: string) => line.startsWith('cleared'))).toEqual([])
  })
})
