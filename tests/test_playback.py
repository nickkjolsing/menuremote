import asyncio
from pathlib import Path
import tempfile
import unittest
from unittest.mock import AsyncMock, Mock, call, patch

from pyatv.const import DeviceState, InputAction, Protocol
from pyatv.core import CoreStateDispatcher
from pyatv.core.facade import FacadeAppleTV
from pyatv.interface import Playing
from pyatv.protocols.companion import CompanionRemoteControl
from pyatv.protocols.companion.api import HidCommand
from pyatv.protocols.dmap import DmapRemoteControl
from pyatv.protocols.mrp import MrpRemoteControl, protobuf
from pyatv.settings import Settings

from test_discovery import bridge, device


class PlaybackTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        loop = asyncio.get_running_loop()
        self.bridge = bridge.Bridge(loop, str(Path(self.temp.name) / "pyatv.conf"))
        self.session = Mock(close=AsyncMock())
        self.atv = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = self.atv
        self.psm = Mock()
        self.psm.playing.playback_state = protobuf.PlaybackState.Seeking
        self.psm.playing.command_info.return_value = None
        self.mrp = MrpRemoteControl(loop, self.psm, Mock())
        self.mrp._send_command = AsyncMock()
        self.atv.remote_control.register(self.mrp, Protocol.MRP)
        self.api = Mock(hid_command=AsyncMock())
        self.companion = CompanionRemoteControl(self.api)
        self.atv.remote_control.register(self.companion, Protocol.Companion)
        refresh = patch.object(self.bridge, "refresh_after_play_pause", new=AsyncMock())
        self.refresh = refresh.start()
        self.addCleanup(refresh.stop)

    async def asyncTearDown(self):
        await self.bridge.disconnect()

    async def test_variable_speed_playback_sends_physical_toggle(self):
        # Reproduce pyatv's silent no-op with its actual MRP implementation.
        await self.atv.remote_control.play_pause()
        self.mrp._send_command.assert_not_awaited()
        self.api.hid_command.assert_not_awaited()

        await self.bridge.cmd_play_pause({})
        self.assertEqual(self.api.hid_command.await_args_list, [
            call(True, HidCommand.PlayPause), call(False, HidCommand.PlayPause),
        ])
        self.mrp._send_command.assert_not_awaited()
        self.refresh.assert_awaited_once()
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)

    async def test_command_failure_restores_normal_protocol_routing(self):
        self.api.hid_command.side_effect = bridge.exceptions.ConnectionFailedError("lost")
        with self.assertRaises(bridge.exceptions.ConnectionFailedError):
            await self.bridge.cmd_play_pause({})
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)
        self.refresh.assert_not_awaited()

    async def test_play_pause_error_identifies_the_failed_request(self):
        self.api.hid_command.side_effect = bridge.exceptions.ConnectionFailedError("lost")
        with patch.object(bridge, "emit") as emit, self.assertLogs(bridge.LOG, level="ERROR"):
            await self.bridge.handle({"cmd": "play_pause", "request": "playback-1"})
        emit.assert_called_once_with("error", command="play_pause", message="lost", request="playback-1")

    async def test_older_tv_without_companion_uses_mrp(self):
        self.atv = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = self.atv
        self.psm.playing.playback_state = protobuf.PlaybackState.Playing
        self.atv.remote_control.register(self.mrp, Protocol.MRP)
        await self.bridge.cmd_play_pause({})
        self.mrp._send_command.assert_awaited_once_with(protobuf.CommandInfo_pb2.Pause)
        self.api.hid_command.assert_not_awaited()
        self.refresh.assert_awaited_once()

    async def test_scrub_then_select_uses_companion_center_button(self):
        with (patch("pyatv.protocols.mrp._send_hid_key", new=AsyncMock()) as send_key,
              self.assertLogs(bridge.LOG, level="INFO") as logs):
            await self.bridge.cmd_key({"key": "right"})
            await self.bridge.cmd_key({"key": "select"})
        send_key.assert_awaited_once_with(self.mrp.protocol, "right", InputAction.SingleTap)
        self.assertEqual(self.api.hid_command.await_args_list, [
            call(True, HidCommand.Select), call(False, HidCommand.Select),
        ])
        self.mrp._send_command.assert_not_awaited()
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)
        self.assertIn("sending button=right action=SingleTap protocol=MRP", logs.output[0])
        self.assertIn("sending button=select action=SingleTap protocol=Companion", logs.output[2])
        self.assertIn("sent button=select action=SingleTap", logs.output[3])

    async def test_select_failure_restores_routing_and_allows_next_button(self):
        self.api.hid_command.side_effect = bridge.exceptions.ConnectionFailedError("lost")
        with self.assertRaises(bridge.exceptions.ConnectionFailedError):
            await self.bridge.cmd_key({"key": "select"})
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)
        with patch("pyatv.protocols.mrp._send_hid_key", new=AsyncMock()) as send_key:
            await asyncio.wait_for(self.bridge.cmd_key({"key": "right"}), timeout=1)
        send_key.assert_awaited_once_with(self.mrp.protocol, "right", InputAction.SingleTap)

    async def test_overlapping_buttons_preserve_order_and_restore_routing(self):
        pressed, finish = asyncio.Event(), asyncio.Event()

        async def hid_command(down, key):
            if down and key == HidCommand.Select:
                pressed.set()
                await finish.wait()

        self.api.hid_command.side_effect = hid_command
        with patch("pyatv.protocols.mrp._send_hid_key", new=AsyncMock()) as send_key:
            select = asyncio.create_task(self.bridge.cmd_key({"key": "select"}))
            self.addAsyncCleanup(self.cancel_task, select)
            await asyncio.wait_for(pressed.wait(), timeout=1)
            right = asyncio.create_task(self.bridge.cmd_key({"key": "right"}))
            toggle = asyncio.create_task(self.bridge.cmd_play_pause({}))
            await asyncio.sleep(0)
            send_key.assert_not_awaited()
            self.api.hid_command.assert_awaited_once_with(True, HidCommand.Select)
            finish.set()
            await asyncio.wait_for(asyncio.gather(select, right, toggle), timeout=1)
        send_key.assert_awaited_once_with(self.mrp.protocol, "right", InputAction.SingleTap)
        self.assertEqual(self.api.hid_command.await_args_list, [
            call(True, HidCommand.Select), call(False, HidCommand.Select),
            call(True, HidCommand.PlayPause), call(False, HidCommand.PlayPause),
        ])
        self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)

    async def cancel_task(self, task):
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)

    async def test_remote_holds_fall_back_to_mrp(self):
        self.atv = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = self.atv
        self.atv.remote_control.register(self.mrp, Protocol.MRP)
        with patch("pyatv.protocols.mrp._send_hid_key", new=AsyncMock()) as send_key:
            for key in ("select", "home", "up", "down", "left", "right"):
                with self.subTest(key=key):
                    send_key.reset_mock()
                    await self.bridge.cmd_key({"key": key, "hold": True})
                    send_key.assert_awaited_once_with(self.mrp.protocol, key, InputAction.Hold)
        self.api.hid_command.assert_not_awaited()

    async def test_remote_holds_send_one_companion_press_and_release(self):
        # Exercise pyatv's real hold implementation when both protocols exist.
        events = []
        self.api.hid_command.side_effect = lambda down, key: events.append((down, key))

        async def sleep(delay):
            events.append(("wait", delay))

        for button in (HidCommand.Select, HidCommand.Home, HidCommand.Up, HidCommand.Down, HidCommand.Left, HidCommand.Right):
            with self.subTest(button=button), patch("pyatv.protocols.companion.asyncio.sleep", side_effect=sleep):
                events.clear()
                await self.bridge.cmd_key({"key": button.name.lower(), "hold": True})
                self.assertEqual(events, [(True, button), ("wait", 1), (False, button)])
                self.assertEqual(self.atv.remote_control.main_protocol, Protocol.MRP)

        events.clear()
        await self.bridge.cmd_key({"key": "select", "hold": False})
        self.assertEqual(events, [(True, HidCommand.Select), (False, HidCommand.Select)])

    async def test_legacy_remote_hold_is_not_sent_as_a_tap(self):
        self.atv = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = self.atv
        legacy = Mock(controlprompt_cmd=AsyncMock())
        self.atv.remote_control.register(DmapRemoteControl(legacy), Protocol.DMAP)
        with self.assertRaisesRegex(bridge.exceptions.NotSupportedError, "Press and hold"):
            await self.bridge.cmd_key({"key": "select", "hold": True})
        legacy.controlprompt_cmd.assert_not_awaited()
        await self.bridge.cmd_key({"key": "select"})
        legacy.controlprompt_cmd.assert_awaited_once_with("select")

    async def test_queued_hold_cannot_send_to_a_replacement_tv(self):
        replacement = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        replacement.remote_control.register(self.companion, Protocol.Companion)
        async with self.bridge.remote_commands:
            hold = asyncio.create_task(self.bridge.cmd_key({"key": "home", "hold": True}))
            self.addAsyncCleanup(self.cancel_task, hold)
            await asyncio.sleep(0)
            self.bridge.atv = replacement
        with self.assertRaisesRegex(bridge.exceptions.ConnectionFailedError, "Apple TV changed"):
            await asyncio.wait_for(hold, timeout=1)
        self.api.hid_command.assert_not_awaited()

    async def test_companion_only_tv_can_select(self):
        self.atv = FacadeAppleTV(device(), self.session, CoreStateDispatcher(), Settings())
        self.bridge.atv = self.atv
        self.atv.remote_control.register(self.companion, Protocol.Companion)
        await self.bridge.cmd_key({"key": "select"})
        self.assertEqual(self.api.hid_command.await_args_list, [
            call(True, HidCommand.Select), call(False, HidCommand.Select),
        ])

    async def test_invalid_key_is_rejected_before_sending(self):
        with self.assertRaisesRegex(ValueError, "unknown key"):
            await self.bridge.cmd_key({"key": "invalid", "hold": True})
        self.api.hid_command.assert_not_awaited()


class PlaybackRefreshTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.bridge = bridge.Bridge(asyncio.get_running_loop(), "unused.conf")
        self.atv = Mock()
        self.bridge.atv = self.atv
        self.bridge.playback_state = DeviceState.Paused
        self.bridge.remote_button = AsyncMock()
        self.bridge.publish_artwork = AsyncMock()
        self.atv.features.in_state.return_value = False
        self.playing = self.atv.metadata.playing = AsyncMock()
        events = patch.object(bridge, "emit")
        self.emit = events.start()
        self.addCleanup(events.stop)

    async def test_immediate_confirmation_has_no_sleep_and_stops_checking(self):
        self.playing.return_value = Playing(device_state=DeviceState.Playing)
        with patch.object(bridge.asyncio, "sleep", new=AsyncMock()) as sleep:
            await self.bridge.cmd_play_pause({})
        self.bridge.remote_button.assert_awaited_once_with("play_pause")
        self.playing.assert_awaited_once()
        sleep.assert_not_awaited()
        self.assertEqual(self.emit.call_args.kwargs["state"], "playing")

    async def test_rechecks_loading_or_unchanged_playback_and_publishes_confirmation(self):
        self.playing.side_effect = [Playing(device_state=state) for state in (
            DeviceState.Paused, DeviceState.Loading, DeviceState.Playing,
        )]
        with patch.object(bridge, "PLAY_PAUSE_REFRESH_DELAYS", (0, 0, 0, 0)):
            await self.bridge.cmd_play_pause({})
        self.assertEqual(self.playing.await_count, 3)
        self.emit.assert_called_once()
        self.assertEqual(self.emit.call_args.kwargs["state"], "playing")

    async def test_ignored_press_does_not_publish_a_toggle(self):
        self.playing.return_value = Playing(device_state=DeviceState.Paused)
        with patch.object(bridge, "PLAY_PAUSE_REFRESH_DELAYS", (0, 0, 0)):
            await self.bridge.cmd_play_pause({})
        self.assertEqual(self.playing.await_count, 3)
        self.emit.assert_not_called()

    async def test_push_confirmation_wins_over_an_in_flight_read(self):
        async def read_old_state():
            await self.bridge.publish(Playing(device_state=DeviceState.Playing))
            return Playing(device_state=DeviceState.Idle)

        self.playing.side_effect = read_old_state
        with patch.object(bridge, "PLAY_PAUSE_REFRESH_DELAYS", (0, 0, 0)):
            await self.bridge.cmd_play_pause({})
        self.playing.assert_awaited_once()
        self.emit.assert_called_once()
        self.assertEqual(self.emit.call_args.kwargs["state"], "playing")

    async def test_superseded_and_disconnected_checks_ignore_their_results(self):
        async def complete_after_new_press():
            self.bridge.play_pause_request += 1
            return Playing(device_state=DeviceState.Playing)

        async def complete_after_disconnect():
            self.bridge.atv = None
            return Playing(device_state=DeviceState.Playing)

        for side_effect in (complete_after_new_press, complete_after_disconnect):
            self.playing.side_effect = side_effect
            await self.bridge.cmd_play_pause({})
        self.assertEqual(self.playing.await_count, 2)
        self.emit.assert_not_called()


if __name__ == "__main__":
    unittest.main()
