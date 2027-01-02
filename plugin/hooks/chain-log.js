import {
  CHAIN_FILE_END,
  SNAPSHOT_FOLDER,
  TRIGGERS,
  getStamp,
  isSessionId,
} from './thresholds.js'
import {
  getConfigRoot,
  getStateRoot,
  isWritablePlace,
} from './files.js'

async function writeEnd($, end) {
  const root = await getStateRoot($)
  if (root === null || !isSessionId(end.from)) return
  const now = await $.clock.now()
  const folder = `${root}/${SNAPSHOT_FOLDER}`
  const file = `${folder}/${end.from}-${now}-${end.trigger}${CHAIN_FILE_END}`
  if (!(await isWritablePlace($, { folder, file }))) return
  const record = {
    at: getStamp(now),
    trigger: end.trigger,
    from_session: end.from,
    session: end.to ?? null,
    checkpoint_id: end.checkpoint ?? null,
    outcome: end.outcome,
    config: await getConfigRoot($),
  }
  await $.fs.write(file, `${JSON.stringify(record)}\n`)
}

export async function noteEnd($, end) {
  await writeEnd($, end).catch(() => {})
}

export async function noteChainEnd($, current, outcome) {
  if (current.isNoted) return
  current.isNoted = true
  await noteEnd($, {
    trigger: current.trigger,
    from: current.request.sessionId,
    to: current.newId,
    checkpoint: current.turn.checkpoint,
    outcome,
  })
}

export async function noteRestartEnd($, state, end) {
  state.isRestarting = false
  await noteEnd($, { trigger: TRIGGERS.restart, from: state.id, ...end })
}
