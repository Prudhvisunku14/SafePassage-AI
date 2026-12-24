"""A host that stops idle services restarts them often; polls that are not due yet must wait."""

from types import SimpleNamespace

import pytest

from app.ingestion import worker


@pytest.mark.parametrize(("age", "due"), [(None, 0.0), (20.0, 100.0), (120.0, 0.0), (9000.0, 0.0), (-5.0, 120.0)])
async def test_due_goes_by_the_last_successful_poll(monkeypatch, age, due):
    class Pool:
        async def fetchval(self, *_):
            return age  # seconds since the last success; None if there never was one

    async def get_pool():
        return Pool()

    monkeypatch.setattr(worker, "get_pool", get_pool)
    assert await worker.due_in_s(SimpleNamespace(name="sachet", poll_s=120)) == due
