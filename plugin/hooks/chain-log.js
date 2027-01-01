import {
  CHAIN_FILE_END,
  SNAPSHOT_FOLDER,
  findKeptOutcome,
  getStamp,
  isSessionId,
} from './thresholds.js'
import {
  getConfigRoot,
  getStateRoot,
  isWritablePlace,
} from './files.js'
import { findCheckpoint } from './anchor-check.js'

async function writeEnd($, end) {
  const root = await getStateRoot($)
  if (root === null || !isSessionId(end.from)) return
  const now = await $.clock.now()
  const folder = `${root}/${SNAPSHOT_FOLDER}`
  const file = `${folder}/${end.from}-${now}${CHAIN_FILE_END}`
  if (!(await isWritablePlace($, { folder, file }))) return
  const record = {
    at: getStamp(now),
    trigger: end.trigger,
    from_session: end.from,
    session: end.to,
    checkpoint_id: end.checkpoint,
    outcome: end.outcome,
    config: await getConfigRoot($),
  }
  await $.fs.write(file, `${JSON.stringify(record)}\n`)
}

export async function noteChainEnd($, current, outcome) {
  if (current.isNoted) return
  current.isNoted = true
  await writeEnd($, {
    trigger: current.trigger,
    from: current.request.sessionId,
    to: current.newId,
    checkpoint: current.turn.checkpoint ?? null,
    outcome,
  }).catch(() => {})
}

export async function noteLostChain($, state, reason) {
  if (state.clearTrigger === null) return
  const checkpoint = state.marker === null ? null : await findCheckpoint($, state.marker)
  await writeEnd($, {
    trigger: state.clearTrigger,
    from: state.id,
    to: null,
    checkpoint,
    outcome: findKeptOutcome(reason),
  }).catch(() => {})
}
