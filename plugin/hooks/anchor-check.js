import {
  KEPT,
  REASONS,
  findHandoffCommand,
  findNewNote,
  findNoteVerdict,
  findReceiver,
  findSaveOutcome,
  findStepsOutcome,
  getHandedKey,
  getHandedPath,
  getMemoryLinkPaths,
  getNormalPath,
  getSha256,
  isInTerm,
  isMarkerFresh,
  isMarkerPlace,
  isMarkerShape,
  isMemoryLinkNote,
  isNoteCandidate,
  isStepsApproval,
  isStepsCommand,
  hasStepsArgument,
} from './thresholds.js'
import {
  UNREAD,
  findRealPath,
  findRecordText,
  findSmallText,
  findTargetPath,
  findTextState,
  getConfigRoot,
  getKeepDays,
  getNotesRoot,
} from './files.js'

const NOTE_LIMIT = 2_000_000

let processMarker = null

export const createTurn = (id, startedAt) => ({
  id,
  startedAt,
  snapshots: new Map(),
  ownWrites: new Map(),
  save: null,
  note: null,
  checkpoint: null,
  notice: null,
  isRefused: false,
  steps: [],
})

const isReadableStepsCall = call =>
  call.out.deny === undefined &&
  call.out.isError !== true &&
  !hasStepsArgument(call.command)

export const recordStepsOutput = (turn, call) => {
  if (!isStepsCommand(call.command)) return
  const outcome = findStepsOutcome(call.out.result?.stdout ?? call.out.text)
  if (isStepsApproval(call.command) && outcome !== 'after') return
  turn.steps.push(isReadableStepsCall(call) || outcome === 'after' ? outcome : 'unread')
}

async function findNoteRoots($) {
  const notes = await getNotesRoot($)
  const config = await getConfigRoot($)
  const memoryRoot = config === null ? null : await findRealPath($, `${config}/projects`)
  const notesRoot = notes === null ? null : await findRealPath($, notes)

  return { memoryRoot, notesRoot }
}

async function isLinkedMemoryNote($, note) {
  const lexical = getNormalPath(note.path)
  const paths = getMemoryLinkPaths(lexical)

  return isMemoryLinkNote({
    lexical,
    real: note.real,
    memoryRoot: note.roots.memoryRoot,
    folderReal: await findRealPath($, paths.folder),
    projectsReal: await findRealPath($, paths.projects),
  })
}

async function findNoteTarget($, path) {
  const real = await findTargetPath($, path)
  if (real === null) return null
  const roots = await findNoteRoots($)
  if (isNoteCandidate(real, roots)) return real

  return (await isLinkedMemoryNote($, { path, real, roots })) ? real : null
}

export async function recordSnapshot($, write) {
  const { turn, path } = write
  const target = await findNoteTarget($, path)
  if (target === null || turn.snapshots.has(target)) return target
  const before = await findTextState($, target)
  if (before !== null && !turn.snapshots.has(target)) turn.snapshots.set(target, before)

  return target
}

export async function findStatesNow($, turn) {
  const states = new Map()
  for (const key of turn.snapshots.keys()) {
    const before = await findTextState($, key)
    if (before !== null) states.set(key, before)
  }

  return states
}

export async function recordOwnWrite($, write) {
  const sha = await findTextState($, write.target)
  if (sha === null || sha === 'absent') return
  write.turn.ownWrites.set(write.target, sha)
}

export async function recordHandoffOutput($, call) {
  const { turn, command, out } = call
  const kind = findHandoffCommand(command)
  const stdout = out.result?.stdout ?? out.text
  if (kind === 'save') {
    const outcome = findSaveOutcome(stdout)
    if (outcome !== null) turn.save = outcome
    if (outcome?.kind === 'marker') processMarker = outcome.path
    return
  }
  const created = kind === 'new' ? findNewNote(stdout) : null
  const target = created === null ? null : await findNoteTarget($, created)
  if (target !== null && !turn.snapshots.has(target)) turn.snapshots.set(target, 'absent')
}

async function findMarker($, path) {
  const text = await findSmallText($, path)
  if (text === null) return null
  try {
    const marker = JSON.parse(text)

    return isMarkerShape(marker) ? marker : null
  } catch {
    return null
  }
}

const CHECKPOINT = /^[0-9a-f]{16}$/

const getCheckpoint = marker => (CHECKPOINT.test(marker?.checkpoint ?? '') ? marker.checkpoint : null)

async function findNote($, path) {
  const stat = await $.fs.stat(path, { resolve: true }).catch(() => null)
  if (stat === null || stat.kind !== 'file') return null
  const text = await $.fs.read(path).catch(() => null)

  return text === null ? null : { stat, text }
}

export async function findNoteBack($, note) {
  const marker = await findMarker($, note.marker)
  const found = marker === null ? null : await findNote($, marker.note)
  if (found === null) return { reason: KEPT.noteUnread, text: '' }
  const isSame = getHandedKey(marker) === note.key && (await getSha256(found.text)) === note.sha
  if (!isSame) return { reason: KEPT.noteChanged, text: found.text }
  const term = { now: await $.clock.now(), days: await getKeepDays($) }
  if (!isInTerm(marker.saved_at, term)) return { reason: KEPT.noteExpired, text: found.text }
  const handed = await findRecordText($, getHandedPath(note.marker))
  const isFree = handed !== UNREAD && findReceiver(handed ?? '', note.key) === null

  return { reason: isFree ? null : KEPT.noteGiven, text: found.text }
}

export async function findAskedNote($) {
  const config = processMarker === null ? null : await getConfigRoot($)
  if (config === null || !isMarkerPlace(processMarker, `${config}/state/handoff`)) return null
  const marker = await findMarker($, processMarker)
  const target = marker === null ? null : await findNoteTarget($, marker.note)
  const stat = target === null ? null : await $.fs.stat(target).catch(() => null)
  if (stat !== null && stat.size > NOTE_LIMIT) return null
  const before = target === null ? null : await findTextState($, target)

  return before === null ? null : { key: target, before }
}

export async function findVerdict($, check) {
  const { turn, askedAt, asked } = check
  if (turn === null || turn.save === null) return REASONS.noMarker
  if (turn.save.kind === 'off') return REASONS.off
  const config = await getConfigRoot($)
  if (config === null || !isMarkerPlace(turn.save.path, `${config}/state/handoff`)) return REASONS.unreadable
  const marker = await findMarker($, turn.save.path)
  if (marker === null) return REASONS.unreadable
  if (!isMarkerFresh(marker.saved_at, askedAt)) return REASONS.stale
  const note = await findNote($, marker.note)
  if (note === null) return REASONS.notRewritten
  const key = note.stat.realPath ?? marker.note
  const own = turn.ownWrites.get(key)
  const sha = await getSha256(note.text)
  const verdict = findNoteVerdict({
    kind: note.stat.kind,
    size: note.stat.size,
    mtimeMs: note.stat.mtimeMs,
    askedAtMs: askedAt,
    text: note.text,
    before: turn.snapshots.get(key) ?? (asked?.key === key ? asked.before : undefined),
    own,
    sha,
    saved: marker.sha256,
  })
  if (verdict === null && own === undefined) turn.ownWrites.set(key, sha)
  if (verdict === null) turn.note = { marker: turn.save.path, key: getHandedKey(marker), sha }
  if (verdict === null) turn.checkpoint = getCheckpoint(marker)

  return verdict
}
