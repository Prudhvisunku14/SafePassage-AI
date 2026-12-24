"""app.serve: the roles share one container on a free host, and stop together."""

import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import pytest

from app import serve

BACKEND = Path(__file__).resolve().parents[2]
needs_fork = pytest.mark.skipif(not hasattr(os, "fork"), reason="needs fork (Linux, where it is deployed)")


def supervise(roles: str) -> list[str]:
    return [sys.executable, "-c", f"import sys, time; from app.serve import supervise; sys.exit(supervise({roles}))"]


def test_an_unknown_role_is_refused_before_anything_runs(monkeypatch):
    monkeypatch.setattr(serve, "migrate", lambda: pytest.fail("migrated for a bad command"))
    assert serve.main(["nonsense"]) == 2
    assert serve.main([]) == 2


@needs_fork
def test_one_role_ending_stops_the_others_and_reports_failure():
    started = time.monotonic()
    result = subprocess.run(supervise("{'ends': lambda: None, 'stays': lambda: time.sleep(60)}"),
                            cwd=BACKEND, timeout=40)  # fmt: skip
    assert result.returncode == 1
    assert time.monotonic() - started < 30


@needs_fork
def test_a_stop_signal_ends_every_role_cleanly():
    process = subprocess.Popen(supervise("{'a': lambda: time.sleep(60), 'b': lambda: time.sleep(60)}"), cwd=BACKEND)
    time.sleep(3)
    process.send_signal(signal.SIGTERM)
    assert process.wait(30) == 0
