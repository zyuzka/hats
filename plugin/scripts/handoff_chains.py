"""The ends of the mod's own clears, moved from the files the mod leaves into runs.log.

Part of handoff.py, which holds the contract of the whole hook; docs/handoff-events.md is the contract for a reader."""
import json
import os
import re
import stat
import time

from handoff_consts import (
    CHAIN_AGE_S,
    CHAIN_BUDGET_S,
    CHAIN_COMMAND,
    CHAIN_LIMIT,
    CHAIN_OUTCOMES,
    CHAIN_TRIGGERS,
    CHAIN_WRITE_S,
    EVENTS_VERSION,
    OWN_STAGES_FOLDER,
    SESSION_ID,
    STAGE_LIMIT,
    STAMP,
    TRACE_LOCK_S,
)
from handoff_events import CHECKPOINT_ID
from handoff_files import get_small_json, remove_quietly, same_path
from handoff_paths import config_root
from handoff_runlog import write_trace
from hats_common import get_state_root

CHAIN_NAME = re.compile(r"[0-9A-Za-z_-]{1,160}\.chain")


def run_chains(until, names=None):
    """Prints nothing and never raises. `until` is the end of the hook's own time; `names` is a listing of the folder that
    the caller has already made."""
    try:
        write_chains(min(until, time.monotonic() + CHAIN_BUDGET_S), names)
    except Exception:
        pass


def write_chains(until, names):
    """One line for each file, and only own files count for the limit."""
    root = get_state_root()
    folder = None if root is None else os.path.join(root, OWN_STAGES_FOLDER)
    if folder is None or not os.path.isdir(folder) or os.path.islink(folder):
        return
    written = 0
    for name in find_names(folder) if names is None else names:
        if written == CHAIN_LIMIT or time.monotonic() + TRACE_LOCK_S >= until:
            return
        if CHAIN_NAME.fullmatch(name) and write_chain(os.path.join(folder, name), until):
            written += 1


def find_names(folder):
    with os.scandir(folder) as entries:
        for entry in entries:
            yield entry.name


def write_chain(path, until):
    """Whether a line was written. The file is taken by a rename first, so two hooks at once never write one end twice: on
    macOS several processes can remove one file and each be told that it did (measured), while a rename succeeds for one.
    It is taken only when the wait for the lock of runs.log still fits; when the log cannot be written after that, the
    line is lost. The name it gets is one that the sweep of stop-snapshot.py removes if this run is killed."""
    began = time.monotonic()
    state, data = get_small_json(path, STAGE_LIMIT)
    seen = find_chain(data) if state == "ok" else None
    is_own = seen is not None and is_own_config(data)
    if not is_own and is_younger(path, CHAIN_WRITE_S if seen is None else CHAIN_AGE_S):
        return False
    if time.monotonic() + TRACE_LOCK_S >= until:
        return False
    taken = os.path.join(os.path.dirname(path), f".tmp-chain-{os.getpid()}-{time.monotonic_ns()}.json")
    try:
        os.rename(path, taken)
    except OSError:
        return False
    if is_own:
        write_trace(seen, began)
    remove_quietly(taken)

    return is_own


def is_own_config(data):
    """The Hats folder is one for every settings folder of Claude Code, and each of them has a runs.log of its own."""
    config = data.get("config")

    return isinstance(config, str) and same_path(config, config_root())


def is_younger(path, age):
    """A young file waits: the mod may still be writing it, or it is for the hook of another settings folder."""
    try:
        info = os.lstat(path)
    except OSError:
        return True

    return stat.S_ISREG(info.st_mode) and time.time() - info.st_mtime < age


def find_chain(data):
    """The fields of the contract and nothing else, or None when one of them has another shape."""
    if not isinstance(data, dict):
        return None
    at, sender, session = data.get("at"), data.get("from_session"), data.get("session")
    checkpoint = data.get("checkpoint_id")
    is_good = (
        is_stamp(at)
        and is_session(sender)
        and (session is None or is_session(session))
        and data.get("trigger") in CHAIN_TRIGGERS
        and data.get("outcome") in CHAIN_OUTCOMES
        and (checkpoint is None or isinstance(checkpoint, str) and CHECKPOINT_ID.fullmatch(checkpoint) is not None)
    )
    if not is_good:
        return None
    seen = {
        "v": EVENTS_VERSION,
        "command": CHAIN_COMMAND,
        "at": at,
        "trigger": data["trigger"],
        "outcome": data["outcome"],
        "from_session": sender,
        "session": session,
    }
    if checkpoint is not None:
        seen["checkpoint_id"] = checkpoint

    return seen


def is_session(value):
    return isinstance(value, str) and SESSION_ID.fullmatch(value) is not None


def is_stamp(value):
    try:
        time.strptime(value, STAMP)
    except (TypeError, ValueError):
        return False

    return True
