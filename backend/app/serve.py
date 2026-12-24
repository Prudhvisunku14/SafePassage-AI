"""Start a role of the backend, after the database migrations.

    python -m app.serve all         API, ingestion and planning in one container (render-free.yaml)
    python -m app.serve brain       planning worker (render.yaml)
    python -m app.serve ingestion   ingestion worker (render.yaml)

One plain command, so a host's command field needs no `sh -c "..."` quoting.
"""

from __future__ import annotations

import asyncio
import gc
import importlib
import os
import signal
import subprocess
import sys
import time
from collections.abc import Callable

from app.core.logging import configure_logging, get_logger

log = get_logger(__name__)
STOP_GRACE_S = 20
PRELOAD = ("app.main", "app.graph.worker", "app.ingestion.worker")


def run_api() -> None:
    import uvicorn

    uvicorn.run("app.main:app", host="0.0.0.0", port=int(os.environ.get("PORT", "8000")), server_header=False,
                timeout_keep_alive=75)  # fmt: skip


def run_brain() -> None:
    from app.graph import worker

    # psycopg's async mode needs a selector loop.
    asyncio.run(worker.main(), loop_factory=asyncio.SelectorEventLoop)


def run_ingestion() -> None:
    from app.ingestion import worker

    asyncio.run(worker.main(once=False))


WORKERS: dict[str, Callable[[], None]] = {"brain": run_brain, "ingestion": run_ingestion}
EVERYTHING: dict[str, Callable[[], None]] = {"api": run_api, **WORKERS}


def migrate() -> None:
    """In its own process, so nothing it starts is carried into the forks below."""
    subprocess.run([sys.executable, "-m", "app.core.migrate"], check=True)


def _child(name: str, run: Callable[[], None]) -> None:
    code = 1
    try:
        run()
        code = 0
    except BaseException:  # this process ends either way; say why first
        log.exception("role_crashed", role=name)
    finally:
        sys.stdout.flush()
        os._exit(code)  # never fall back into the parent's code


def _signal(pids: dict[int, str], sig: int) -> None:
    for pid in pids:
        try:
            os.kill(pid, sig)
        except ProcessLookupError:
            pass


def supervise(roles: dict[str, Callable[[], None]]) -> int:
    """One process per role, forked from one parent so they share the libraries' memory. Separate
    processes because the route solver and the map loading keep a CPU busy for seconds at a time,
    which must not stop the API answering. When one ends they all end, and the host restarts us."""
    gc.freeze()  # keeps the garbage collector from touching, and so copying, the shared objects
    children: dict[int, str] = {}
    for name, run in roles.items():
        pid = os.fork()
        if pid == 0:
            _child(name, run)
        children[pid] = name

    stopping = False

    def stop(*_: object) -> None:
        nonlocal stopping
        stopping = True
        _signal(children, signal.SIGTERM)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    pid, status = os.wait()
    name = children.pop(pid)
    if not stopping:
        log.error("role_ended", role=name, status=os.waitstatus_to_exitcode(status))
    _signal(children, signal.SIGTERM)
    deadline = time.monotonic() + STOP_GRACE_S
    while children:
        done, _ = os.waitpid(-1, os.WNOHANG)
        if done:
            children.pop(done, None)
        elif time.monotonic() > deadline:
            _signal(children, signal.SIGKILL)
            deadline = float("inf")
        else:
            time.sleep(0.2)
    return 0 if stopping else 1


def main(argv: list[str]) -> int:
    role = argv[0] if len(argv) == 1 else ""
    if role != "all" and role not in WORKERS:
        print(f"usage: python -m app.serve all|{'|'.join(WORKERS)}", file=sys.stderr)
        return 2
    configure_logging(os.environ.get("LOG_LEVEL", "INFO"))
    migrate()
    if role == "all":
        for module in PRELOAD:  # before forking, so the memory is shared
            importlib.import_module(module)
        return supervise(EVERYTHING)
    WORKERS[role]()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
