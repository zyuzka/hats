import { describe, expect, test } from 'claude-code/testing'
import {
  HANDED,
  MARKER,
  NEXT_SESSION,
  NOTE,
  NOTE_TEXT,
  OTHER_SESSION,
  SESSION,
  SNAPSHOTS,
  STAGES,
  STAGE_FILE,
  START,
  STATE,
  THRESHOLDS,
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

const saveAndKeep = async (scene: any) => {
  scene.world.isPluginGone = true
  await scene.askToAnchor()
  await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
}

const giveNoteTo = (scene: any, session: string) => {
  const { saved_at, note } = JSON.parse(scene.world.files.get(MARKER).text)
  scene.world.setFile(HANDED, JSON.stringify({ key: `${saved_at}|${note}`, session }))
}

const holdNextWrite = (scene: any) => {
  let release = () => {}
  const held = new Promise<void>(resolve => {
    release = resolve
  })
  scene.world.onWrite = () => {
    scene.world.onWrite = null

    return held
  }

  return release
}

const OLDER_WARNED = { session: SESSION, stage: 'warned', warn_round: 1, save_round: 0, percent: 47, warn_percent: 45, save_percent: 55 }

const waitForWork = async (scene: any) => {
  useFile(scene, DRAIN)
  await scene.start()
  await runTurn(scene, 10, 10)
  await runTurn(scene, 10, 56, HOLDERS)
  expect(scene.world.getStage()).toMatchObject({ stage: 'waiting', save_round: 1 })
}

describe('/clear is offered only when it gives this note back', () => {
  test('another writer changed the text of the note after the save', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndKeep(scene)
    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, true)])

    scene.world.setFile(NOTE, `${NOTE_TEXT}\nanother writer\n`)

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, false)])
  })

  test('the same text saved again by another session: the marker is not of this save', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndKeep(scene)
    const marker = JSON.parse(scene.world.files.get(MARKER).text)
    scene.world.setFile(MARKER, JSON.stringify({ ...marker, saved_at: '2026-11-14T12:30:00Z' }))

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, false)])
  })

  test('the note was given to another session of this process', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndKeep(scene)
    await goTo(scene, OTHER_SESSION)
    await runTurn(scene, 10, 10)
    giveNoteTo(scene, NEXT_SESSION)
    await goTo(scene, SESSION)
    scene.world.percent = 58

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, false)])
  })

  test('the file of the receiver cannot be read: not offered', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndKeep(scene)
    giveNoteTo(scene, NEXT_SESSION)
    scene.world.unreadableUntilWrite = HANDED

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, false)])
  })

  for (const [days, term] of [[undefined, 30], [7, 7], [null, 30]]) {
    test(`the note is past its term of ${term} days: saving again is offered`, async ($, on) => {
      const scene = createScene($, { on })
      useFile(scene, days === undefined ? {} : { keep_notes_days: days })
      await saveAndKeep(scene)
      const marker = JSON.parse(scene.world.files.get(MARKER).text)
      const saved = Date.parse(marker.saved_at)
      await scene.world.clock.advance(saved + term * 24 * 60 * MINUTE - scene.world.clock.now())
      expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, true)])

      await scene.world.clock.advance(1000)

      expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, false)])
    })
  }

  test('the file of the receiver is of an earlier save: still offered', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndKeep(scene)
    scene.world.setFile(HANDED, JSON.stringify({ key: `2026-11-14T11:00:00Z|${NOTE}`, session: NEXT_SESSION }))

    expect(await getContextOfPrompt(scene)).toEqual([getRestartText(58, true)])
  })
})

describe('a measurement at the prompt', () => {
  test('the window below the threshold at a notice in the turn: the next crossing is anchored', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    await saveAndKeep(scene)
    const turnId = await scene.startTurn(58)
    scene.world.percent = 50
    await scene.notice('a job ended', turnId)

    await scene.endTurn(turnId, { percent: 56 })

    expect(scene.world.runs).toEqual([ANCHOR, ANCHOR])
  })
})

describe('the file of the mod is the one source', () => {
  test('the stage file cannot be read at a reload after a save: no second anchor', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.start()
    await runTurn(scene, 10, 10)
    await runTurn(scene, 10, 56)
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    scene.world.unreadableUntilWrite = STAGE_FILE

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  for (const isLasting of [false, true]) {
    test(`it cannot be read at a reload${isLasting ? ' and in the turn after it' : ''}: the older stage file is not taken for it`, async ($, on) => {
      const scene = createScene($, { on })
      useFile(scene, { after_save: 'tell' })
      await scene.start()
      await runTurn(scene, 10, 47)
      scene.world.writeDeniedIn = STAGES
      await runTurn(scene, 47, 56)
      await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
      expect(scene.world.getStage()).toMatchObject({ stage: 'warned', save_armed: true })
      const saved = scene.world.getStage(OWN_FILE)
      scene.world.unreadableUntilWrite = OWN_FILE

      await scene.start()
      if (isLasting) await runTurn(scene, 57, 57)
      scene.world.unreadableUntilWrite = null
      await runTurn(scene, 57, 57)

      expect(scene.world.runs).toEqual([ANCHOR])
      expect(scene.world.getStage(OWN_FILE)).toMatchObject({ stage: 'saved', save_round: 1, saved_note: saved.saved_note })

      await runTurn(scene, 50, 56)

      expect(scene.world.runs).toEqual([ANCHOR, ANCHOR])
      expect(scene.world.getStage(OWN_FILE)).toMatchObject({ stage: 'requested', save_round: 2 })
    })
  }

  test('the window falls while it cannot be read, and rises when it can: the new crossing is anchored', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    scene.world.unreadableUntilWrite = OWN_FILE
    await scene.start()
    const turnId = await scene.startTurn(10)
    scene.setSnapshot({})
    scene.world.unreadableUntilWrite = null

    await scene.endTurn(turnId, { percent: 56 })

    expect(scene.world.runs).toEqual([ANCHOR, ANCHOR])
  })

  test('a stage file of an older plugin that takes no more writes: the save is remembered', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    scene.world.setFile(STAGE_FILE, JSON.stringify(OLDER_WARNED))
    scene.world.writeDeniedIn = STAGES
    await scene.start()
    await runTurn(scene, 56, 56)
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    expect(scene.world.getStage()).toEqual(OLDER_WARNED)

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('the stage folder takes writes again: the stage file catches up at the next reading', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.start()
    await runTurn(scene, 10, 47)
    scene.world.writeDeniedIn = STAGES
    await runTurn(scene, 47, 56)
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    scene.world.writeDeniedIn = null
    await runTurn(scene, 58, 58)
    scene.world.files.delete(OWN_FILE)

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('the file of the mod refuses a write that the stage file takes: written again at the next reading', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.start()
    await runTurn(scene, 10, 47)
    scene.world.writeDeniedIn = SNAPSHOTS
    await runTurn(scene, 47, 56)
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    expect(scene.world.getStage()).toMatchObject({ stage: 'saved' })
    expect(scene.world.getStage(OWN_FILE)).toMatchObject({ stage: 'warned' })
    scene.world.writeDeniedIn = null
    await runTurn(scene, 58, 58)

    await scene.start()
    await runTurn(scene, 57, 57)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('the own clear lands in a session that has a file: its rounds stay', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene)
    const file = getOwnFile(NEXT_SESSION)
    scene.world.setFile(file, JSON.stringify({ ...OLDER_WARNED, session: NEXT_SESSION, warn_round: 4, save_round: 2 }))
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    expect(scene.world.runs).toEqual([ANCHOR, 'clear'])

    await runTurn(scene, undefined, 10)

    expect(scene.world.getStage(file)).toMatchObject({ warn_round: 4, save_round: 2, cleared_at: expect.stringMatching(/^2026-11-14T12:/) })
  })

  test('the thresholds go off while an older state is still being written: the later state is on the disk', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: [], reason: 'aborted' })
    expect(scene.world.getStage()).toMatchObject({ stage: 'interrupted', save_armed: false })
    const release = holdNextWrite(scene)
    scene.world.percent = 50
    const call = $.tool.call({ ...AGENT, agentId: 'agent-1' } as any)
    await scene.world.clock.settle()
    const whole = scene.world.breakdown
    scene.world.breakdown = WINDOW_400K
    const started = scene.startTurn(50)
    await scene.world.clock.settle()
    release()
    await call
    await scene.endTurn(await started, { percent: 50, reason: 'aborted' })
    scene.world.breakdown = whole

    await scene.start()
    await runTurn(scene, 56, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })

  test('the last measurement is kept without a stage: new work is refused right after a reload', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await scene.start()
    await stopTurn(scene, 50, 92)
    await scene.startTurn(92)
    expect(scene.world.files.has(STAGE_FILE)).toBe(false)

    await scene.start()

    expect((await scene.callTool(undefined, AGENT)).deny).toContain('Hats restart')
  })
})

describe('the last measurement', () => {
  test('back below the anchor threshold before a reload: new work is not refused after it', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    await scene.start()
    const turnId = await scene.startTurn(10)
    scene.setSnapshot({})
    await scene.callTool(56, READ)
    await scene.endTurn(turnId, { percent: 50 })
    await scene.startTurn(undefined)

    await scene.start()

    expect((await scene.callTool(undefined, AGENT)).deny).toBeUndefined()
  })
})

describe('the limits of another session', () => {
  test('the session changes while the window is read: its limit is not written to the earlier one', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { after_save: 'tell' })
    setHat(scene)
    await scene.askToAnchor()
    await scene.runAnchorTurn({ steps: getSaveSteps(scene) })
    await scene.startTurn(58)
    const before = scene.world.getStage()
    scene.world.onUsage = async () => {
      scene.world.onUsage = null
      scene.world.sessionId = OTHER_SESSION
      scene.world.rateLimits = [{ kind: 'five_hour', percentUsed: 75, resetsAt: '2026-11-14T15:00:00.000Z' }]
      scene.world.percent = 10
    }

    await scene.callTool(58, READ)
    const own = await scene.callTool(10, READ)

    expect(scene.world.getStage()).toEqual(before)
    expect(own.context?.[0]).toContain('Hats limit threshold')
  })
})

describe('the window below the threshold inside a failed save', () => {
  for (const isReloaded of [false, true]) {
    test(`the next wait has its own deadline${isReloaded ? ', after a reload too' : ''}`, async ($, on) => {
      const scene = createScene($, { on })
      await waitForWork(scene)
      await scene.world.clock.advance(2 * MINUTE)
      await runTurn(scene, 56, 56)
      await scene.runAnchorTurn({ steps: [() => scene.callTool(50, READ)], endPercent: 56 })
      expect(scene.world.getStage()).toMatchObject({ stage: 'failed' })

      if (isReloaded) await scene.start()
      await runTurn(scene, 56, 56, HOLDERS)
      await scene.world.clock.advance(3 * MINUTE)
      await runTurn(scene, 56, 56, HOLDERS)

      expect(scene.world.getStage()).toMatchObject({ stage: 'waiting' })
      expect(scene.world.runs).toEqual([ANCHOR])
    })
  }
})

describe('a clear time in the future', () => {
  test('is gone after one load, with no turn before the next one', async ($, on) => {
    const scene = createScene($, { on })
    useFile(scene, { warn_percent: null })
    const record = { ...OLDER_WARNED, stage: 'saved', save_round: 1, percent: 56, save_armed: false, cleared_at: '2026-11-14T13:00:00Z' }
    scene.world.setFile(STAGE_FILE, JSON.stringify(record))
    await scene.start()
    await scene.world.clock.advance(62 * MINUTE)
    await scene.start()

    await runTurn(scene, 10, 56)

    expect(scene.world.runs).toEqual([ANCHOR])
  })
})
