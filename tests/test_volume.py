import asyncio
from pathlib import Path
import tempfile
import unittest
from unittest.mock import AsyncMock, Mock, call, patch

from pyatv.const import FeatureName, FeatureState, Protocol
from pyatv.core import CoreStateDispatcher
from pyatv.core.facade import FacadeAppleTV
from pyatv.protocols.companion import CompanionFeatures, CompanionRemoteControl
from pyatv.protocols.companion.api import HidCommand
from pyatv.protocols.mrp import MrpAudio, MrpFeatures, MrpRemoteControl, messages, protobuf
from pyatv.settings import Settings

from test_discovery import bridge, device


class VolumeTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.bridge = bridge.Bridge(asyncio.get_running_loop(), str(Path(self.temp.name) / "pyatv.conf"))
        self.bridge.target_id = "test-tv"
        self.atv = Mock()
        self.atv.audio.volume = 42.0
        self.atv.audio.set_volume = AsyncMock()
        self.bridge.atv = self.atv
        self.available = set()
        self.atv.features.in_state.side_effect = lambda state, *features: all(f in self.available for f in features)
        self.atv.features.get.return_value = None

    async def test_absolute_volume_needs_both_a_readable_level_and_set_support(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume))
        self.assertEqual(self.bridge.volume_state(), {
            "level": 42.0, "available": True, "up_available": False, "down_available": False,
        })
        self.available.remove(FeatureName.Volume)
        self.assertFalse(self.bridge.volume_state()["available"])
        self.assertIsNone(self.bridge.volume_state()["level"])
        self.available = {FeatureName.Volume}
        self.assertEqual(self.bridge.volume_state()["level"], 42)
        self.assertFalse(self.bridge.volume_state()["available"])

    async def test_relative_volume_is_available_without_an_absolute_level(self):
        self.available.update((FeatureName.VolumeUp, FeatureName.VolumeDown))
        self.assertEqual(self.bridge.volume_state(), {
            "level": None, "available": False, "up_available": True, "down_available": True,
        })
        self.available.remove(FeatureName.VolumeDown)
        self.assertFalse(self.bridge.volume_state()["down_available"])
        self.assertTrue(self.bridge.volume_state()["up_available"])

    async def test_invalid_levels_never_enable_a_slider(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume, FeatureName.VolumeUp))
        for level in (None, float("nan"), float("inf"), -1, 101, True, "42"):
            with self.subTest(level=level):
                self.atv.audio.volume = level
                state = self.bridge.volume_state()
                self.assertFalse(state["available"])
                self.assertIsNone(state["level"])
                self.assertTrue(state["up_available"])
        for level in (0, 100):
            self.atv.audio.volume = level
            self.assertTrue(self.bridge.volume_state()["available"])

    async def test_connection_or_capability_failure_reports_unavailable(self):
        for atv in (None, self.atv):
            self.bridge.atv = atv
            self.atv.features.in_state.side_effect = bridge.exceptions.ConnectionFailedError("lost")
            self.assertEqual(self.bridge.volume_state(), {
                "level": None, "available": False, "up_available": False, "down_available": False,
            })

    async def test_output_and_volume_updates_recheck_current_capabilities(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume))
        with patch.object(bridge, "emit") as emit:
            self.bridge.emit_volume()
            emit.assert_called_with("volume", device_id="test-tv", level=42, available=True,
                                    up_available=False, down_available=False)
            self.available = {FeatureName.VolumeUp, FeatureName.VolumeDown}
            self.bridge.volume_update(42, 0)
            emit.assert_called_with("volume", device_id="test-tv", level=None, available=False,
                                    up_available=True, down_available=True)
            self.available.clear()
            self.bridge.outputdevices_update([], [])
            emit.assert_called_with("volume", device_id="test-tv", level=None, available=False,
                                    up_available=False, down_available=False)

    async def test_periodic_refresh_checks_volume_even_if_metadata_fails(self):
        self.atv.metadata.playing = AsyncMock(side_effect=RuntimeError("No active player"))
        with patch.object(bridge, "emit") as emit:
            with self.assertRaises(RuntimeError):
                await self.bridge.refresh()
        self.assertIn("volume", [event.args[0] for event in emit.call_args_list])

    async def test_set_volume_checks_current_device_and_capabilities(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume))
        await self.bridge.cmd_volume({"device_id": "test-tv", "level": 30})
        self.atv.audio.set_volume.assert_awaited_once_with(30.0)
        for invalid in (float("nan"), float("inf"), -1, 101, True, "30"):
            with self.assertRaises(ValueError):
                await self.bridge.cmd_volume({"device_id": "test-tv", "level": invalid})
        with self.assertRaises(bridge.exceptions.ConnectionFailedError):
            await self.bridge.cmd_volume({"device_id": "old-tv", "level": 50})
        self.available.clear()
        with self.assertRaises(bridge.exceptions.NotSupportedError):
            await self.bridge.cmd_volume({"device_id": "test-tv", "level": 50})
        self.atv.audio.set_volume.assert_awaited_once()

    async def test_companion_button_support_does_not_prove_absolute_volume_or_cec(self):
        # Companion infers these buttons from protocol support, even with no
        # volume flag. The UI must not claim it detected a receiver or CEC.
        features = CompanionFeatures(Mock(), Mock())
        self.assertEqual(features.get_feature(FeatureName.SetVolume).state, FeatureState.Unavailable)
        self.assertEqual(features.get_feature(FeatureName.VolumeUp).state, FeatureState.Available)

    async def test_timeout_falls_back_to_buttons_and_preserves_reported_level(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume,
                               FeatureName.VolumeUp, FeatureName.VolumeDown))
        self.atv.audio.set_volume.side_effect = TimeoutError
        with patch.object(bridge, "emit") as emit:
            await self.bridge.handle({"cmd": "volume", "device_id": "test-tv", "level": 30})
        self.atv.audio.set_volume.assert_awaited_once_with(30.0)
        emit.assert_any_call("volume", device_id="test-tv", level=42, available=False,
                             up_available=True, down_available=True)
        emit.assert_any_call("error", command="volume", device_id="test-tv",
                             message="The TV didn't confirm the volume change. Try the volume buttons.")
        self.assertFalse(self.bridge.volume_state()["available"])
        with patch.object(bridge, "emit"):
            self.bridge.volume_update(42, 42)
            self.bridge.outputdevices_update([], [])
        self.assertFalse(self.bridge.volume_state()["available"], "Polling must not restore a failed slider")
        with patch.object(bridge, "emit"):
            self.bridge.outputdevices_update([], ["new-output"])
        self.assertTrue(self.bridge.volume_state()["available"])

    async def test_late_reported_level_avoids_a_false_timeout_error(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume))

        async def late_update(level):
            self.atv.audio.volume = 30.2
            raise TimeoutError

        self.atv.audio.set_volume.side_effect = late_update
        with patch.object(bridge, "emit") as emit:
            await self.bridge.cmd_volume({"device_id": "test-tv", "level": 30})
        self.assertTrue(self.bridge.volume_state()["available"])
        self.assertNotIn("error", [event.args[0] for event in emit.call_args_list])

    async def test_unchanged_level_sends_no_command(self):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume))
        with patch.object(bridge, "emit"):
            await self.bridge.cmd_volume({"device_id": "test-tv", "level": 42})
        self.atv.audio.set_volume.assert_not_awaited()

    async def cancel_task(self, task):
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)

    async def begin_delayed_volume(self, *, timeout=False):
        self.available.update((FeatureName.Volume, FeatureName.SetVolume))
        started, finish = asyncio.Event(), asyncio.Event()

        async def change(level):
            started.set()
            await finish.wait()
            if timeout:
                raise TimeoutError
            self.atv.audio.volume = level

        self.atv.audio.set_volume.side_effect = change
        first = asyncio.create_task(self.bridge.cmd_volume({"device_id": "test-tv", "level": 20}))
        self.addAsyncCleanup(self.cancel_task, first)
        await asyncio.wait_for(started.wait(), 1)
        return first, finish

    def queue_volume(self, level):
        task = asyncio.create_task(self.bridge.cmd_volume({"device_id": "test-tv", "level": level}))
        self.addAsyncCleanup(self.cancel_task, task)
        return task

    async def test_slider_writes_serialize_and_keep_only_the_latest_queued_level(self):
        with patch.object(bridge, "emit"):
            first, finish = await self.begin_delayed_volume()
            middle, final = self.queue_volume(30), self.queue_volume(40)
            await asyncio.sleep(0)
            self.atv.audio.set_volume.assert_awaited_once_with(20.0)
            finish.set()
            await asyncio.wait_for(asyncio.gather(first, middle, final), 1)
        self.assertEqual(self.atv.audio.set_volume.await_args_list, [call(20.0), call(40.0)])

    async def test_timeout_discards_queued_slider_writes_without_retrying(self):
        with patch.object(bridge, "emit") as emit:
            first, finish = await self.begin_delayed_volume(timeout=True)
            final = self.queue_volume(40)
            await asyncio.sleep(0)
            finish.set()
            await asyncio.wait_for(asyncio.gather(first, final), 1)
        self.atv.audio.set_volume.assert_awaited_once_with(20.0)
        self.assertEqual(sum(event.args[0] == "error" for event in emit.call_args_list), 1)

    async def test_output_change_invalidates_queued_writes_and_old_timeouts(self):
        with patch.object(bridge, "emit") as emit:
            first, finish = await self.begin_delayed_volume(timeout=True)
            final = self.queue_volume(40)
            await asyncio.sleep(0)
            self.bridge.outputdevices_update([], ["new-output"])
            finish.set()
            await asyncio.wait_for(asyncio.gather(first, final), 1)
        self.atv.audio.set_volume.assert_awaited_once()
        self.assertTrue(self.bridge.volume_state()["available"])
        self.assertNotIn("error", [event.args[0] for event in emit.call_args_list])

    async def test_step_waits_for_slider_and_cancels_older_queued_levels(self):
        with patch.object(bridge, "emit"), patch.object(self.bridge, "remote_button", new=AsyncMock()) as button:
            first, finish = await self.begin_delayed_volume()
            pending = self.queue_volume(30)
            step = asyncio.create_task(self.bridge.cmd_volume_step({"device_id": "test-tv", "direction": "up"}))
            self.addAsyncCleanup(self.cancel_task, step)
            await asyncio.sleep(0)
            button.assert_not_awaited()
            finish.set()
            await asyncio.wait_for(asyncio.gather(first, pending, step), 1)
        self.atv.audio.set_volume.assert_awaited_once_with(20.0)
        button.assert_awaited_once_with("volume_up", device_id="test-tv")


class VolumeButtonRoutingTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        loop = asyncio.get_running_loop()
        self.bridge = bridge.Bridge(loop, str(Path(self.temp.name) / "pyatv.conf"))
        self.bridge.target_id = "test-tv"
        self.session = Mock(close=AsyncMock())
        self.atv = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = self.atv
        self.mrp = MrpRemoteControl(loop, Mock(), Mock())
        self.atv.remote_control.register(self.mrp, Protocol.MRP)
        self.api = Mock(hid_command=AsyncMock())
        self.atv.remote_control.register(CompanionRemoteControl(self.api), Protocol.Companion)
        features = CompanionFeatures(self.api, Mock())
        self.atv.features.register(features, Protocol.Companion)
        self.atv.features.add_mapping(Protocol.Companion, {FeatureName.VolumeUp, FeatureName.VolumeDown,
                                                         FeatureName.Volume, FeatureName.SetVolume})
        mrp_features = MrpFeatures(device(), Mock(), Mock(is_available=False))
        self.atv.features.register(mrp_features, Protocol.MRP)
        self.atv.features.add_mapping(Protocol.MRP, {FeatureName.VolumeUp, FeatureName.VolumeDown,
                                                   FeatureName.Volume, FeatureName.SetVolume})

    async def asyncTearDown(self):
        await self.bridge.disconnect()

    async def test_volume_buttons_use_companion_without_waiting_for_a_level_event(self):
        self.assertFalse(self.atv.features.in_state(FeatureState.Available, FeatureName.VolumeUp))
        self.assertTrue(self.bridge.volume_state()["up_available"], "MRP hid the usable Companion button")
        with patch.object(bridge, "emit"):
            await asyncio.wait_for(self.bridge.cmd_volume_step({"direction": "up", "device_id": "test-tv"}), 1)
            await asyncio.wait_for(self.bridge.cmd_volume_step({"direction": "down", "device_id": "test-tv"}), 1)
        self.assertEqual(self.api.hid_command.await_args_list, [
            call(True, HidCommand.VolumeUp), call(False, HidCommand.VolumeUp),
            call(True, HidCommand.VolumeDown), call(False, HidCommand.VolumeDown),
        ])
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)

    async def test_real_mrp_confirmation_timeout_switches_to_physical_buttons(self):
        protocol = Mock(send=AsyncMock())
        protocol.device_info = messages.create(protobuf.DEVICE_INFO_MESSAGE)
        protobuf.extract_inner(protocol.device_info).deviceUID = "test-output"
        audio = MrpAudio(protocol, Mock())
        audio._volume_controls_available = True
        audio._volume_controls_absolute = True
        audio._volume = 42.0
        audio._volume_event.wait = AsyncMock(side_effect=TimeoutError)
        self.atv.audio.register(audio, Protocol.MRP)
        self.atv.features.get(Protocol.MRP).audio = audio
        self.assertTrue(self.bridge.volume_state()["available"])
        with patch.object(bridge, "emit"):
            await self.bridge.handle({"cmd": "volume", "device_id": "test-tv", "level": 30})
            self.assertFalse(self.bridge.volume_state()["available"])
            await self.bridge.cmd_volume_step({"direction": "down", "device_id": "test-tv"})
        protocol.send.assert_awaited_once()
        self.assertAlmostEqual(protobuf.extract_inner(protocol.send.await_args.args[0]).volume, 0.3)
        self.assertEqual(self.api.hid_command.await_args_list, [
            call(True, HidCommand.VolumeDown), call(False, HidCommand.VolumeDown),
        ])

    async def test_failed_press_restores_routing_and_does_not_send_a_second_command(self):
        self.api.hid_command.side_effect = bridge.exceptions.ConnectionFailedError("lost")
        with self.assertRaises(bridge.exceptions.ConnectionFailedError):
            await self.bridge.cmd_volume_step({"direction": "up", "device_id": "test-tv"})
        self.api.hid_command.assert_awaited_once_with(True, HidCommand.VolumeUp)
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)

    async def test_stale_queued_press_cannot_change_the_replacement_tvs_volume(self):
        await self.bridge.remote_commands.acquire()
        pending = asyncio.create_task(self.bridge.cmd_volume_step({"direction": "up", "device_id": "test-tv"}))
        await asyncio.sleep(0)
        self.bridge.target_id = "replacement-tv"
        self.bridge.remote_commands.release()
        with self.assertRaises(bridge.exceptions.ConnectionFailedError):
            await pending
        self.api.hid_command.assert_not_awaited()

    async def test_invalid_or_unsupported_commands_send_nothing(self):
        with self.assertRaises(ValueError):
            await self.bridge.cmd_volume_step({"direction": "louder", "device_id": "test-tv"})
        self.atv.features.get(Protocol.Companion).in_state = Mock(return_value=False)
        with self.assertRaises(bridge.exceptions.NotSupportedError):
            await self.bridge.cmd_volume_step({"direction": "up", "device_id": "test-tv"})
        self.api.hid_command.assert_not_awaited()

    async def test_older_tv_without_companion_uses_the_available_mrp_button(self):
        older = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = older
        older.remote_control.register(self.mrp, Protocol.MRP)
        features = MrpFeatures(device(), Mock(), Mock(is_available=True))
        older.features.register(features, Protocol.MRP)
        older.features.add_mapping(Protocol.MRP, {FeatureName.VolumeUp, FeatureName.VolumeDown})
        with patch("pyatv.protocols.mrp._send_hid_key", new=AsyncMock()) as send, patch.object(bridge, "emit"):
            await self.bridge.cmd_volume_step({"direction": "up", "device_id": "test-tv"})
        self.assertEqual(send.await_args.args[1], "volume_up")
        self.api.hid_command.assert_not_awaited()


if __name__ == "__main__":
    unittest.main()
