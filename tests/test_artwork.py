import asyncio
import base64
from pathlib import Path
import tempfile
import unittest
from unittest.mock import AsyncMock, Mock, patch

from pyatv.const import DeviceState, Protocol
from pyatv.core.facade import FacadeMetadata
from pyatv.interface import App, ArtworkInfo, Playing
from pyatv.protocols.mrp import MrpMetadata, protobuf

from test_discovery import bridge


def playing(title="First video", **kwargs):
    return Playing(device_state=DeviceState.Playing, title=title, **kwargs)


def artwork(data=b"first image"):
    return ArtworkInfo(bytes=data, mimetype="image/png", width=256, height=256)


class ArtworkTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.bridge = bridge.Bridge(
            asyncio.get_running_loop(), str(Path(self.temp.name) / "pyatv.conf"))
        self.atv = Mock()
        self.bridge.atv = self.atv
        self.atv.metadata.app = App("YouTube", "com.google.youtube")
        self.atv.metadata.artwork_id = "reused-id"
        self.atv.metadata.get.return_value = None
        self.fetch = self.atv.metadata.artwork = AsyncMock(return_value=artwork())
        events = patch.object(bridge, "emit")
        self.emit = events.start()
        self.addCleanup(events.stop)

    def assert_image(self, data):
        self.emit.assert_called_with(
            "artwork", data=base64.b64encode(data).decode(), mimetype="image/png")

    async def test_changed_video_refreshes_even_when_artwork_id_is_reused(self):
        await self.bridge.publish_artwork(playing(hash="reused-content-id"))
        self.assert_image(b"first image")
        self.fetch.return_value = artwork(b"second image")
        await self.bridge.publish_artwork(playing("Second video", hash="reused-content-id"))
        self.assert_image(b"second image")
        self.assertEqual(self.fetch.await_count, 2)

    async def test_missing_artwork_id_still_attempts_fetch(self):
        self.atv.metadata.artwork_id = None
        await self.bridge.publish_artwork(playing())
        self.assert_image(b"first image")
        self.fetch.return_value = artwork(b"second image")
        await self.bridge.publish_artwork(playing("Second video"))
        self.assert_image(b"second image")

    async def test_success_is_cached_across_progress_pause_and_seek_updates(self):
        await self.bridge.publish_artwork(playing(position=1))
        await self.bridge.publish_artwork(playing(position=20))
        await self.bridge.publish_artwork(Playing(
            device_state=DeviceState.Paused, title="First video", position=30))
        await self.bridge.publish_artwork(Playing(
            device_state=DeviceState.Seeking, title="First video", position=40))
        self.fetch.assert_awaited_once_with(width=256)

    async def test_content_app_and_artwork_id_changes_each_refresh_image(self):
        await self.bridge.publish_artwork(playing(content_identifier="first"))
        await self.bridge.publish_artwork(playing(content_identifier="second"))
        self.atv.metadata.app = App("Other app", "com.example.other")
        await self.bridge.publish_artwork(playing(content_identifier="second"))
        self.atv.metadata.artwork_id = "new-id"
        await self.bridge.publish_artwork(playing(content_identifier="second"))
        self.assertEqual(self.fetch.await_count, 4)

    async def test_empty_and_failed_fetches_retry_without_an_id_change(self):
        self.fetch.side_effect = [
            None, artwork(b""), bridge.exceptions.ConnectionFailedError("temporary"),
            artwork(b"ready"),
        ]
        for _ in range(4):
            await self.bridge.publish_artwork(playing())
        self.assert_image(b"ready")
        self.assertEqual(self.fetch.await_count, 4)

    async def test_new_item_clears_old_image_while_artwork_is_unavailable(self):
        await self.bridge.publish_artwork(playing())
        self.fetch.return_value = None
        await self.bridge.publish_artwork(playing("Second video"))
        self.emit.assert_called_with("artwork", data=None)

    async def test_idle_and_stopped_clear_artwork_and_resume_refetches(self):
        for state in (DeviceState.Idle, DeviceState.Stopped):
            await self.bridge.publish_artwork(playing())
            self.fetch.reset_mock()
            await self.bridge.publish_artwork(Playing(device_state=state))
            self.emit.assert_called_with("artwork", data=None)
            self.fetch.assert_not_awaited()
            await self.bridge.publish_artwork(playing())
            self.fetch.assert_awaited_once_with(width=256)

    async def test_slow_old_fetch_cannot_replace_new_item_and_duplicates_coalesce(self):
        started, finish = asyncio.Event(), asyncio.Event()

        async def delayed_artwork(**kwargs):
            started.set()
            await finish.wait()
            return artwork(b"stale image")

        self.fetch.side_effect = delayed_artwork
        first = asyncio.create_task(self.bridge.publish_artwork(playing()))
        try:
            await asyncio.wait_for(started.wait(), 1)
            await self.bridge.publish_artwork(playing(position=10))
            self.fetch.assert_awaited_once()
            self.fetch.side_effect = None
            self.fetch.return_value = artwork(b"current image")
            await self.bridge.publish_artwork(playing("Second video"))
            finish.set()
            await asyncio.wait_for(first, 1)
            self.assert_image(b"current image")
        finally:
            first.cancel()
            await asyncio.gather(first, return_exceptions=True)

    async def test_connection_change_during_fetch_discards_old_image(self):
        async def change_connection(**kwargs):
            self.bridge.atv = Mock()
            return artwork(b"stale image")

        self.fetch.side_effect = change_connection
        await self.bridge.publish_artwork(playing())
        self.emit.assert_called_with("artwork", data=None)
        self.bridge.connection_lost("lost")
        self.emit.assert_any_call("artwork", data=None)

    async def test_timeout_retries_on_next_update(self):
        async def never_finishes(**kwargs):
            await asyncio.Future()

        self.fetch.side_effect = never_finishes
        with patch.object(bridge, "REFRESH_TIMEOUT", 0.01):
            await self.bridge.publish_artwork(playing())
        self.fetch.side_effect = None
        await self.bridge.publish_artwork(playing())
        self.assert_image(b"first image")

    async def test_real_pyatv_cache_refreshes_reused_ids_and_empty_responses(self):
        psm = Mock()
        psm.playing.metadata = protobuf.ContentItemMetadata(
            artworkAvailable=True, artworkIdentifier="reused-id")
        psm.client = None
        mrp = MrpMetadata(Mock(), psm, "tv-id", Mock())
        mrp._fetch_artwork = AsyncMock(side_effect=[
            artwork(b"first image"), None, artwork(b"second image"),
        ])
        self.atv.metadata = FacadeMetadata()
        self.atv.metadata.register(mrp, Protocol.MRP)

        await self.bridge.publish_artwork(playing())
        self.assert_image(b"first image")
        await self.bridge.publish_artwork(playing("Second video"))
        self.emit.assert_called_with("artwork", data=None)
        # pyatv cached None; the next update must evict that entry and retry.
        await self.bridge.publish_artwork(playing("Second video"))
        self.assert_image(b"second image")
        self.assertEqual(mrp._fetch_artwork.await_count, 3)


if __name__ == "__main__":
    unittest.main()
