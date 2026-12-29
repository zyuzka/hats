import { describe, expect, test } from 'claude-code/testing'
import {
  MARKER,
  MEMORY,
  NOTE_TEXT,
  OTHER_SESSION,
  SESSION,
  SNAPSHOTS,
  STAGES,
  STAGE_FILE,
  START,
  STATE,
  THRESHOLDS,
  createBashResult,
  createScene,
  getOwnFile,
} from './world.ts'
import { getRestartText } from '../../hooks/restart.js'

const MINUTE = 60 * 1000
const AGENT = { tool: 'Agent', description: 'probe', prompt: 'Reply OK.' }
const READ = { tool: 'Read', file_path: '/w/README.md' }
const HOLDERS = [
  { id: 'b1shell', type: 'shell', status: 'running', description: 'sleep 180' },
]
const OWN_FILE = getOwnFile(SESSION)
const WINDOW_400K = { rawMaxTokens: 400000, autoCompactThreshold: 367000, isAutoCompactEnabled: true }
const ANCHOR = 'hats:anchor'
const DRAIN = { after_save: 'tell', drain: true, drain_minutes: 5 }

const useFile = (scene: any, fields: Record<string, unknown> = {}) =>
  scene.world.setFile(THRESHOLDS, JSON.stringify({ warn_percent: 45, save_percent: 55, after_save: 'clear', ...fields }))

const setHat = (scene: any) =>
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
  }))

const getSaveSteps = (scene: any) => [
  () => scene.runSteps(),
  scene.createNote,
  () => scene.writeNote(NOTE_TEXT),
  scene.runSave,
  () => scene.runSteps(),
  async () => scene.setSnapshot(),
]

const runTurn = async (scene: any, start: number | undefined, end: number, tasks: unknown[] = []) => {
  const turnId = await scene.startTurn(start)
  scene.setSnapshot({ tasks })
  await scene.endTurn(turnId, { percent: end })
}

const stopTurn = async (scene: any, start: number, end: number) => {
  const turnId = await scene.startTurn(start)
  await scene.endTurn(turnId, { percent: end, reason: 'aborted' })
}

const getContextOfPrompt = async (scene: any) => {
  await scene.prompt('next')

  return scene.world.prompts.at(-1).context ?? []
}

const goTo = async (scene: any, session: string) => {
  await scene.end('resume')
  scene.world.sessionId = session
}

const saveNoteOfAnother = (scene: any) => {
  const marker = JSON.parse(scene.world.files.get(MARKER).text)
  const other = { ...marker, note: `${MEMORY}/resume-other.md`, topic: 'other', saved_at: '2026-11-14T12:30:00Z' }
  scene.world.setFile(MARKER, JSON.stringify(other))
}

const waitForWork = async (scene: any) => {
  useFile(scene, DRAIN)
  await scene.start()
  await runTurn(scene, 10, 10)
  await runTurn(scene, 10, 56, HOLDERS)
  expect(scene.world.getStage()).toMatchObject({ stage: 'waiting', save_round: 1 })
}

describe('the note /clear gives back', () => {
  for (const reason of ['aborted', 'answer']) {
    test(`another session of this process saved its own since (anchor turn: ${reason}): /clear is not offered`, async ($, on) => {
      const scene = createScene($, { on })
      useFile(scene)
      scene.world.isPluginGone = true
      await scene.askToAnchor()
      await scene.runAnchorTurn({ steps: getSaveSteps(scene), reason })
      expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, true)])

      await goTo(scene, OTHER_SESSION)
      await runTurn(scene, 10, 10)
      saveNoteOfAnother(scene)
      await goTo(scene, SESSION)
      scene.world.percent = 58

      expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, false)])
    })
  }

  test('no other save in between: /clear is still offered after the way back', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene), reason: 'aborted' })

    await goTo(scene, OTHER_SESSION)
    await runTurn(scene, 10, 10)
    await goTo(scene, SESSION)
    scene.world.percent = 58

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, true)])
  })

  test('this session saved again for a hat limit: /clear is still offered', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    setHat(scene)
    scene.world.isPluginGone = true
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    useFile(scene, { limit_warn_percent: 70, limit_save_percent: 80 })
    scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: 82, resetsAt: '2026-11-14T15:00:00.000Z' }]
    await runTurn(scene, 58, 58)
    expect(scene.world.runs).toEqual([ANCHOR, ANCHOR])
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, true)])
  })

  test('the threshold passed again and the window went off: the earlier save does not count', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene), reason: 'aborted' })
    await stopTurn(scene, 50, 50)
    await stopTurn(scene, 56, 56)
    const whole = scene.world.breakdown
    scene.world.breakdown = WINDOW_400K
    await stopTurn(scene, 56, 56)
    scene.world.breakdown = whole

    await scene.start()

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(56, false)])
  })
})

describe('a record that could not be written', () => {
  test('no snapshot folder yet: the arming is written once the folder is there', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    scene.world.files.delete(SNAPSHOTS)
    await scene.start()
    await stopTurn(scene, 10, 10)
    expect(scene.world.files.has(OWN_FILE)).toBe(false)
    scene.world.setFolder(SNAPSHOTS)
    await stopTurn(scene, 10, 56)

    await scene.start()
    await runTurn(scene, 56, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('a write that failed is made again at the next reading', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.start()
    scene.world.isWriteDenied = true
    await stopTurn(scene, 10, 10)
    scene.world.isWriteDenied = false

    await scene.startTurn(10)

    expect(scene.world.getStage(OWN_FILE)).toMatchObject({ save_armed: true })
  })

  test('no stage folder: a checked save is not made again after a reload', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    scene.world.files.delete(STAGES)
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('the stage folder refuses the write: the older stage file does not win at a reload', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell', warn_percent: 45 })
    await scene.start()
    await runTurn(scene, 10, 47)
    expect(scene.world.getStage()).toMatchObject({ stage: 'warned', save_armed: true })
    scene.world.writeDeniedIn = STAGES
    await runTurn(scene, 47, 56)
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    expect(scene.world.getStage()).toMatchObject({ stage: 'warned', save_armed: true })

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })
})

describe('a checked save past the threshold', () => {
  test('the window fell and rose while it saved: no second anchor after a reload', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: [() => scene.callTool(50, READ), ...getSaveSteps(scene)], endPercent: 57 })
    expect(scene.world.getStage()).toMatchObject({ stage: 'saved', save_armed: false })

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })
})

describe('the end of a wait and the failed tries', () => {
  test('a reload in the fourth minute of five: the session is asked at the end of the first deadline', async ($, on) => {
    const scene = createScene($, { on })
    await waitForWork(scene)
    await scene.world.clock.advance(4 * MINUTE)
    await scene.start()
    await runTurn(scene, 56, 56, HOLDERS)
    expect(scene.world.runs).toEqual([])
    await scene.world.clock.advance(2 * MINUTE)

    await runTurn(scene, 56, 56, HOLDERS)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('a reload in a wait: new background work is still refused', async ($, on) => {
    const scene = createScene($, { on })
    await waitForWork(scene)
    await scene.start()

    expect((await scene.callTool(56, AGENT)).deny).toContain('Hats drain')
  })

  test('another session opened in between: the first deadline too', async ($, on) => {
    const scene = createScene($, { on })
    await waitForWork(scene)
    await goTo(scene, OTHER_SESSION)
    await runTurn(scene, 10, 10)
    await scene.world.clock.advance(6 * MINUTE)
    await goTo(scene, SESSION)

    await runTurn(scene, 56, 56, HOLDERS)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('a deadline further than the minutes of the wait is not taken, the clock went back', async ($, on) => {
    const scene = createScene($, { on })
    await waitForWork(scene)
    const record = scene.world.getStage(OWN_FILE)
    scene.world.setFile(OWN_FILE, JSON.stringify({ ...record, wait_until: '2026-11-14T18:00:00.000Z' }))
    await scene.start()
    await runTurn(scene, 56, 56, HOLDERS)
    await scene.world.clock.advance(6 * MINUTE)

    await runTurn(scene, 56, 56, HOLDERS)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('a reload after the second failed try: three tries in all', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: [] })
    await runTurn(scene, 56, 56)
    await scene.runAnchorTurn({ steps: [] })

    await scene.start()
    await runTurn(scene, 56, 56)
    await scene.runAnchorTurn({ steps: [] })
    await runTurn(scene, 56, 56)

    expect(scene.world.runs).toEqual([ANCHOR, ANCHOR, ANCHOR])
  })
})

describe('a measurement of another session', () => {
  test('the session changes while the window is read: the file of the earlier one stays as it is', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    const before = scene.world.getStage()
    scene.world.onBreakdown = async () => {
      scene.world.onBreakdown = null
      await goTo(scene, OTHER_SESSION)
      scene.world.percent = 10
    }

    await scene.startTurn(58)

    expect(before).toMatchObject({ stage: 'saved', save_armed: false })
    expect(scene.world.getStage()).toEqual(before)
  })

  test('the id is another one and the end of the session has not come yet: the same', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    await scene.startTurn(58)
    const before = scene.world.getStage()
    scene.world.onUsage = async () => {
      scene.world.onUsage = null
      scene.world.sessionId = OTHER_SESSION
      scene.world.percent = 10
    }

    await scene.callTool(58, READ)

    expect(scene.world.getStage()).toEqual(before)
  })

  test('the window of the other one is small: the thresholds of the earlier one stay on', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.start()
    await runTurn(scene, 10, 10)
    const before = scene.world.getStage(OWN_FILE)
    scene.world.onBreakdown = async () => {
      scene.world.onBreakdown = null
      await goTo(scene, OTHER_SESSION)
      scene.world.breakdown = WINDOW_400K
    }

    await scene.startTurn(10)

    expect(before).toMatchObject({ save_armed: true })
    expect(scene.world.getStage(OWN_FILE)).toEqual(before)
  })
})

describe('two calls at once', () => {
  test('both see the window fall in a wait: the refusal of a limit stays for both', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, DRAIN)
    setHat(scene)
    await scene.start()
    await runTurn(scene, 10, 10)
    scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: 82, resetsAt: '2026-11-14T15:00:00.000Z' }]
    await runTurn(scene, 10, 56, HOLDERS)
    expect(scene.world.getStage()).toMatchObject({ stage: 'waiting' })
    await scene.startTurn(56)
    let release = () => {}
    const held = new Promise<void>(resolve => {
      release = resolve
    })
    scene.world.onWrite = () => held
    scene.world.percent = 30

    const calls = [$.tool.call(AGENT as any), $.tool.call(AGENT as any)]
    await scene.world.clock.settle()
    release()
    const outs = await Promise.all(calls)

    expect(outs.map((out: any) => (out.deny ?? '').startsWith("Hats drain: this session's account"))).toEqual([true, true])
  })
})

describe('the warning in the pause after the own clear', () => {
  test('says nothing of a refusal or of an anchor', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    expect(scene.world.runs).toEqual([ANCHOR, 'clear'])
    useFile(scene, { drain: true, drain_minutes: 5 })
    await runTurn(scene, undefined, 10)
    await scene.startTurn(10)

    const out = await scene.callTool(47, READ)

    expect(out.context).toEqual([
      "Hats context threshold: this session's context window is at 47% (warning threshold 45%). " +
        'Tell the user so in one short line in your reply, in their language, and go on with the task.',
    ])
  })
})

describe('an interrupted stage for Hats', () => {
  test('a request cut by a reload carries no percent, and the measurement is kept beside it', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()

    await scene.start()

    expect(scene.world.getStage()).toMatchObject({ stage: 'interrupted', percent: null, last_percent: 56, save_round: 1 })
  })

  test('the measurement outlives one more reload', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await scene.askToAnchor()
    await scene.start()
    await scene.start()
    scene.world.nextToolAnswer = createBashResult('ran')

    expect((await scene.callTool(undefined, AGENT)).deny).toContain('Hats restart')
  })
})

describe('a clear time in the future', () => {
  test('starts no pause when the clock reaches it, after one more reload too', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    const record = {
      session: SESSION,
      stage: 'saved',
      warn_round: 1,
      save_round: 1,
      percent: 56,
      save_percent: 55,
      save_armed: false,
      cleared_at: '2026-11-14T13:00:00Z',
    }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))
    await scene.start()
    await runTurn(scene, 56, 56)
    await scene.world.clock.advance(62 * MINUTE)
    await scene.start()

    await runTurn(scene, 10, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('the same without another reload', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    const record = { session: SESSION, stage: 'warned', warn_round: 1, save_round: 0, percent: 47, save_percent: 55, cleared_at: '2026-11-14T13:00:00Z' }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))
    await scene.start()
    await scene.world.clock.advance(62 * MINUTE)

    await runTurn(scene, 10, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })
})
