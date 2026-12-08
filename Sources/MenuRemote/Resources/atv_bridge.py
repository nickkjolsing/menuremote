#!/usr/bin/env python3
"""Bridge between the MenuRemote menu bar app and pyatv.

Speaks newline-delimited JSON: commands arrive on stdin, events go to stdout.
Logs go to stderr.
"""

import asyncio
import base64
import json
import logging
import math
import os
import re
import sys
import time
from copy import deepcopy

import pyatv
from pyatv import exceptions
from pyatv.const import (
    DeviceState,
    DeviceModel,
    FeatureName,
    FeatureState,
    InputAction,
    KeyboardFocusState,
    PairingRequirement,
    PowerState,
    Protocol,
)
from pyatv.interface import AudioListener, DeviceListener, KeyboardListener, PowerListener, PushListener, RemoteControl
from pyatv.protocols import PROTOCOLS
from pyatv.storage.file_storage import FileStorage
from zeroconf.asyncio import AsyncServiceBrowser, AsyncZeroconf

LOG = logging.getLogger("atv_bridge")
REMOTE_NAME = "MenuRemote"
PAIR_PROTOCOLS = (Protocol.AirPlay, Protocol.Companion, Protocol.MRP)
NEEDS_PAIRING = (PairingRequirement.Mandatory, PairingRequirement.Optional)
RECONNECT_DELAYS = (2, 5, 10, 30, 60)
POLL_INTERVAL = 5
CONNECT_TIMEOUT = 30
REFRESH_TIMEOUT = 10
PLAY_PAUSE_REFRESH_DELAYS = (0, 0.08, 0.12, 0.20, 0.35, 0.50)
PLAY_PAUSE_REFRESH_TIMEOUT = 0.35
CLOSE_TIMEOUT = 5
# The first search can race macOS's Local Network prompt or interface startup.
# Keep it bounded; subsequent explicit searches remain a single attempt.
INITIAL_SCAN_DELAYS = (0, 1, 2)

KEYS = {"up", "down", "left", "right", "select", "menu", "home", "top_menu"}
FEATURES = {
    "play_pause": FeatureName.PlayPause,
    "skip_forward": FeatureName.SkipForward,
    "skip_backward": FeatureName.SkipBackward,
    "set_position": FeatureName.SetPosition,
    "set_volume": FeatureName.SetVolume,
    "volume": FeatureName.Volume,
    "turn_on": FeatureName.TurnOn,
    "turn_off": FeatureName.TurnOff,
    "artwork": FeatureName.Artwork,
}

TV_MODEL_NAMES = {
    DeviceModel.AppleTVGen1: "Apple TV (1st generation)",
    DeviceModel.Gen2: "Apple TV (2nd generation)",
    DeviceModel.Gen3: "Apple TV (3rd generation)",
    DeviceModel.Gen4: "Apple TV HD",
    DeviceModel.Gen4K: "Apple TV 4K (1st generation)",
    DeviceModel.AppleTV4KGen2: "Apple TV 4K (2nd generation)",
    DeviceModel.AppleTV4KGen3: "Apple TV 4K (3rd generation)",
}
# Hardware identifiers, not software-version gates. Unknown future TVs remain usable.
# https://appledb.dev/device-selection/Apple-TV.html
# https://support.apple.com/en-us/149359
TV_HARDWARE_NAMES = {
    "AppleTV1,1": "Apple TV (1st generation)",
    "AppleTV2,1": "Apple TV (2nd generation)",
    "AppleTV3,1": "Apple TV (3rd generation)",
    "AppleTV3,2": "Apple TV (3rd generation)",
    "AppleTV5,3": "Apple TV HD",
    "AppleTV6,2": "Apple TV 4K (1st generation)",
    "AppleTV11,1": "Apple TV 4K (2nd generation)",
    "AppleTV14,1": "Apple TV 4K (3rd generation)",
    "AppleTV18,1": "Apple TV 4K (4th generation)",
}


def emit(event, **payload):
    sys.stdout.write(json.dumps({"event": event, **payload}) + "\n")
    sys.stdout.flush()


def transport_state(state):
    # Variable-speed playback still shows Pause.
    return DeviceState.Playing if state == DeviceState.Seeking else state


def is_remote_candidate(conf):
    """Show identified Apple TV hardware, including models newer than pyatv.

    AirPlay, MRP and Companion also occur on other devices. Neither service
    presence nor a user-assigned name is proof that a receiver is an Apple TV.
    This filter applies only to the picker, never to saved-device reconnects.
    """
    if not any(s.enabled for s in conf.services):
        return False
    info = conf.device_info
    if info.model in TV_MODEL_NAMES:
        return True
    if info.model != DeviceModel.Unknown:
        return False
    return bool(re.fullmatch(r"AppleTV\d+,\d+", info.raw_model or "", re.IGNORECASE))


def services_to_pair(conf):
    return [
        s.protocol
        for s in conf.services
        if s.enabled and s.protocol in PAIR_PROTOCOLS and s.pairing in NEEDS_PAIRING
    ]


def is_paired(conf):
    return all(conf.get_service(p).credentials for p in services_to_pair(conf))


def device_dict(conf):
    info = conf.device_info
    model = TV_HARDWARE_NAMES.get(info.raw_model) or TV_MODEL_NAMES.get(info.model) or "Apple TV"
    legacy = info.model in (DeviceModel.AppleTVGen1, DeviceModel.Gen2, DeviceModel.Gen3) or info.raw_model in (
        "AppleTV1,1", "AppleTV2,1", "AppleTV3,1", "AppleTV3,2",
    )
    os_name = "Apple TV Software" if legacy else "tvOS"
    # pyatv can guess a major version from a build (e.g. '23.x'). Do not present
    # that approximation as the actual installed software version.
    version = info.version
    exact_version = version if version and re.fullmatch(r"\d+(?:\.\d+){0,3}", version) else None
    software = f"{os_name} {exact_version}" if exact_version else None
    return {
        "id": conf.identifier,
        "name": conf.name,
        "address": str(conf.address),
        "model": model,
        "software": software,
        "build": info.build_number,
        "paired": is_paired(conf),
    }


class TextEntryError(ValueError):
    """A safe, user-facing text-entry error that never includes submitted text."""


class Bridge(PushListener, DeviceListener, PowerListener, AudioListener, KeyboardListener):
    def __init__(self, loop, storage_path):
        self.loop = loop
        self.storage = FileStorage(storage_path, loop)
        self.configs = {}
        self.atv = None
        self.target_id = None
        self.pairing = None
        self.pair_queue = []
        self.pair_conf = None
        self.pair_step = 0
        self.artwork_key = None
        self.artwork_revision = 0
        self.artwork_loaded = False
        self.artwork_fetching = None
        self.reconnect_task = None
        self.poll_task = None
        self.playback_state = None
        self.play_pause_request = 0
        self.closing = False
        self.connection_commands = asyncio.Lock()
        self.connection_attempt = asyncio.Lock()
        self.text_commands = asyncio.Lock()
        self.remote_commands = asyncio.Lock()
        self.volume_commands = asyncio.Lock()
        self.volume_request = 0
        self.volume_revision = 0
        self.volume_slider_failed = False
        self.discovery_lock = asyncio.Lock()
        self.initial_discovery = True

    # -- lifecycle ---------------------------------------------------------

    async def run(self):
        await self.storage.load()
        emit("ready", version=pyatv.const.__version__)
        reader = asyncio.StreamReader()
        await self.loop.connect_read_pipe(
            lambda: asyncio.StreamReaderProtocol(reader), sys.stdin
        )
        while line := await reader.readline():
            try:
                msg = json.loads(line)
            except json.JSONDecodeError:
                continue
            asyncio.ensure_future(self.handle(msg))
        await self.cmd_disconnect({})

    async def handle(self, msg):
        cmd = msg.get("cmd")
        try:
            handler = getattr(self, f"cmd_{cmd}", None)
            if handler is None:
                raise ValueError(f"unknown command: {cmd}")
            await handler(msg)
        except Exception as ex:  # report everything to the UI
            if cmd == "text":
                # Protocol exceptions may contain the payload. Never log or echo it.
                LOG.warning("text entry failed (%s)", type(ex).__name__)
                message = str(ex) if isinstance(ex, TextEntryError) else (
                    "Couldn't confirm text was sent. Check the TV before trying again."
                )
                emit("error", command=cmd, request=msg.get("request"), message=message)
                return
            LOG.exception("command %s failed", cmd)
            reply = {"request": msg["request"]} if "request" in msg else {}
            emit("error", command=cmd, message=str(ex) or type(ex).__name__, **reply)

    # -- discovery & pairing ----------------------------------------------

    async def scan(self, identifier=None, timeout=5):
        confs = await pyatv.scan(
            self.loop, timeout=timeout, identifier=identifier, storage=self.storage
        )
        if not confs:
            confs = await self.scan_with_zeroconf(identifier, timeout)
            if confs:
                LOG.info("found Apple TV using alternate Bonjour discovery")
        # Unknown model/OS information is never a reason to discard a device.
        # Keep every addressable device for both selection and reconnect scans.
        found = [c for c in confs if c.identifier]
        for conf in found:
            self.configs[conf.identifier] = conf
        return found

    async def scan_with_zeroconf(self, identifier, timeout):
        # pyatv's default scanner and Zeroconf send and assemble mDNS queries
        # differently. Let the browser collect service records before resolving.
        types = {"_sleep-proxy._udp.local."}
        for protocol in PROTOCOLS.values():
            types.update(f"{name}." for name in protocol.scan())
        async with AsyncZeroconf() as zeroconf:
            async with AsyncServiceBrowser(
                zeroconf.zeroconf, sorted(types), handlers=[lambda **_: None]
            ):
                await asyncio.sleep(timeout / 2)
                return await pyatv.scan(
                    self.loop, timeout=timeout, identifier=identifier,
                    storage=self.storage, aiozc=zeroconf,
                )

    async def cmd_scan(self, msg):
        # Coalesce duplicate requests while a search (including retries) is active.
        if self.discovery_lock.locked():
            return
        async with self.discovery_lock:
            delays = INITIAL_SCAN_DELAYS if self.initial_discovery else (0,)
            self.initial_discovery = False
            emit("scanning")
            for attempt, delay in enumerate(delays):
                if delay:
                    await asyncio.sleep(delay)
                try:
                    found = await self.scan()
                except Exception:
                    if attempt == len(delays) - 1:
                        raise
                    LOG.warning("Initial discovery failed; retrying", exc_info=True)
                    continue
                suggested = [c for c in found if is_remote_candidate(c)]
                if suggested or attempt == len(delays) - 1:
                    emit("devices", devices=[device_dict(c) for c in suggested])
                    return

    async def cmd_pair_begin(self, msg):
        await self.cmd_pair_cancel(msg)
        conf = self.configs.get(msg["id"]) or next(iter(await self.scan(msg["id"])), None)
        if conf is None:
            raise exceptions.DeviceIdMissingError("Apple TV not found on the network")
        self.pair_conf = conf
        self.pair_queue = services_to_pair(conf)
        if not self.pair_queue:
            raise exceptions.NotSupportedError(
                "This device does not offer a supported pairing method. "
                "Check its remote access settings and scan again."
            )
        self.pair_step = 0
        await self.pair_next()

    async def pair_next(self):
        protocol = self.pair_queue.pop(0)
        self.pairing = await pyatv.pair(
            self.pair_conf, protocol, self.loop, storage=self.storage, name=REMOTE_NAME
        )
        await self.pairing.begin()
        self.pair_step += 1
        emit("pairing", state="need_pin", protocol=protocol.name, step=self.pair_step)

    async def cmd_pair_pin(self, msg):
        if self.pairing is None:
            raise RuntimeError("no pairing in progress")
        self.pairing.pin(int(msg["pin"]))
        try:
            await self.pairing.finish()
            ok = self.pairing.has_paired
        finally:
            await self.pairing.close()
            self.pairing = None
        if not ok:
            self.pair_queue = []
            emit("pairing", state="failed", message="Pairing was rejected")
            return
        if Protocol.Companion in self.pair_queue and await self.reuse_airplay_credentials():
            self.pair_queue.remove(Protocol.Companion)
        await self.storage.save()
        if self.pair_queue:
            await self.pair_next()
            return
        device_id = self.pair_conf.identifier
        self.pair_conf = None
        emit("pairing", state="done", id=device_id)
        await self.cmd_connect({"id": device_id})

    async def reuse_airplay_credentials(self):
        """Use the AirPlay credentials for Companion too, saving a second PIN.

        tvOS accepts the AirPlay pairing on the Companion channel, but verify it
        with a real connection and fall back to pairing Companion if it's rejected.
        """
        settings = await self.storage.get_settings(self.pair_conf)
        credentials = settings.protocols.airplay.credentials
        if not credentials:
            return False
        conf = deepcopy(self.pair_conf)
        conf.set_credentials(Protocol.Companion, credentials)
        try:
            atv = await asyncio.wait_for(
                pyatv.connect(conf, self.loop, protocol=Protocol.Companion), 10
            )
        except Exception as ex:
            LOG.info("AirPlay credentials not accepted for Companion: %s", ex)
            return False
        await asyncio.gather(*atv.close(), return_exceptions=True)
        settings.protocols.companion.credentials = credentials
        return True

    async def cmd_pair_cancel(self, msg):
        self.pair_queue = []
        if self.pairing is not None:
            await self.pairing.close()
            self.pairing = None

    # -- connection --------------------------------------------------------

    async def cancel_reconnect(self):
        task = self.reconnect_task
        if task is not None:
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)
            if self.reconnect_task is task:
                self.reconnect_task = None

    async def cmd_connect(self, msg):
        # Commands arrive concurrently. Finish cancelling the old attempt before
        # starting another, so its cleanup cannot overwrite the new connection.
        async with self.connection_commands:
            await self.cancel_reconnect()
            self.target_id = msg["id"]
            await self.disconnect()
            await self.connect(wake=msg.get("wake", False))

    async def cmd_disconnect(self, msg):
        async with self.connection_commands:
            self.target_id = None
            await self.cancel_reconnect()
            await self.disconnect()
            emit("disconnected", reason="user")

    async def connect(self, wake=False):
        async with self.connection_attempt:
            try:
                async with asyncio.timeout(CONNECT_TIMEOUT):
                    await self.establish_connection(wake)
            except (Exception, asyncio.CancelledError):
                await self.disconnect()
                # Cancellation means another command is taking over, not a failure.
                if not asyncio.current_task().cancelling():
                    self.schedule_reconnect()
                raise

    async def establish_connection(self, wake=False):
        emit("connecting", id=self.target_id)
        found = await self.scan(self.target_id, timeout=4)
        if not found:
            self.schedule_reconnect()
            raise exceptions.DeviceIdMissingError("Apple TV not found on the network")
        conf = found[0]
        if not is_paired(conf):
            emit("needs_pairing", device=device_dict(conf))
            return
        if conf.deep_sleep and not wake:
            # Connecting would wake the TV; wait until it wakes up by itself.
            emit("asleep", device=device_dict(conf))
            self.schedule_reconnect()
            return
        atv = await pyatv.connect(conf, self.loop, storage=self.storage)
        # An unclassified device may be a streaming-only receiver. Decide from
        # actual features after connecting, never from model or OS guesses.
        # Unavailable controls (e.g. playback while idle) are still supported.
        if atv.features.in_state(
            FeatureState.Unsupported,
            FeatureName.Up, FeatureName.PlayPause, FeatureName.SetPosition,
        ):
            await asyncio.gather(*atv.close(), return_exceptions=True)
            raise exceptions.NotSupportedError(
                "This device does not provide remote controls supported by MenuRemote."
            )
        self.atv = atv
        self.playback_state = None
        self.reset_volume_controls()
        self.atv.listener = self
        self.atv.push_updater.listener = self
        self.atv.power.listener = self
        self.atv.audio.listener = self
        self.atv.keyboard.listener = self
        self.reset_artwork()
        self.atv.push_updater.start()
        emit("connected", device=device_dict(conf))
        self.powerstate_update(None, self.atv.power.power_state)
        self.emit_volume()
        self.emit_keyboard()
        # Metadata is optional: a slow response must not strand an otherwise
        # usable remote, or prevent the polling task from being started.
        try:
            await self.refresh()
        except Exception:
            LOG.debug("initial metadata refresh failed", exc_info=True)
        if self.atv is atv:
            self.poll_task = asyncio.ensure_future(self.poll())
            LOG.info("connected to %s", conf.name)

    async def disconnect(self):
        self.playback_state = None
        self.reset_artwork()
        self.reset_volume_controls()
        if self.poll_task:
            self.poll_task.cancel()
            self.poll_task = None
        if self.atv is not None:
            atv, self.atv = self.atv, None
            self.closing = True
            try:
                # pyatv.close() already stops push updates and is idempotent.
                # Accessing push_updater after a loss raises BlockedStateError.
                atv.listener = None
                async with asyncio.timeout(CLOSE_TIMEOUT):
                    await asyncio.gather(*atv.close(), return_exceptions=True)
            except TimeoutError:
                LOG.warning("timed out closing the previous connection")
            finally:
                self.closing = False

    def schedule_reconnect(self):
        if self.target_id is None or self.reconnect_task:
            return
        self.reconnect_task = asyncio.ensure_future(self.reconnect_loop())

    async def reconnect_loop(self):
        attempt = 0
        try:
            while self.target_id and self.atv is None:
                delay = RECONNECT_DELAYS[min(attempt, len(RECONNECT_DELAYS) - 1)]
                emit("reconnecting", seconds=delay)
                await asyncio.sleep(delay)
                try:
                    await self.connect()
                except Exception as ex:
                    LOG.info("reconnect failed: %s", ex)
                attempt += 1
        finally:
            if self.reconnect_task is asyncio.current_task():
                self.reconnect_task = None

    # -- state -------------------------------------------------------------

    async def poll(self):
        while self.atv is not None:
            await asyncio.sleep(POLL_INTERVAL)
            try:
                await self.refresh()
            except Exception:
                LOG.debug("poll failed", exc_info=True)

    async def refresh(self):
        if self.atv is None:
            return
        atv = self.atv
        self.emit_volume()
        self.emit_keyboard()
        async with asyncio.timeout(REFRESH_TIMEOUT):
            playing = await atv.metadata.playing()
            if self.atv is atv:
                await self.publish(playing)

    def features(self):
        feats = self.atv.features
        return {
            key: feats.in_state(FeatureState.Available, name)
            for key, name in FEATURES.items()
        }

    async def publish(self, playing):
        atv = self.atv
        if atv is None:
            return
        self.playback_state = transport_state(playing.device_state)
        try:
            app = atv.metadata.app
            app_name = app.name if app else None
        except Exception:
            app_name = None
        emit(
            "now_playing",
            state=playing.device_state.name.lower(),
            media_type=playing.media_type.name.lower(),
            title=playing.title,
            artist=playing.artist,
            album=playing.album,
            series=playing.series_name,
            season=playing.season_number,
            episode=playing.episode_number,
            position=playing.position,
            total=playing.total_time,
            app=app_name,
            timestamp=time.time(),
            features=self.features(),
        )
        await self.publish_artwork(playing)

    def reset_artwork(self):
        self.artwork_key = None
        self.artwork_revision += 1
        self.artwork_loaded = False
        emit("artwork", data=None)

    async def publish_artwork(self, playing):
        atv = self.atv
        if atv is None:
            return
        try:
            artwork_id = atv.metadata.artwork_id
        except Exception:
            artwork_id = None
        try:
            app = atv.metadata.app
            app_id = app.identifier if app else None
        except Exception:
            app_id = None
        # Some apps reuse an artwork ID between videos or do not supply one.
        # Playback position/state must not invalidate a successfully loaded image.
        key = (app_id, playing.content_identifier, playing.hash,
               playing.title, playing.artist, playing.album,
               playing.series_name, playing.season_number, playing.episode_number,
               artwork_id)
        if playing.device_state in (DeviceState.Idle, DeviceState.Stopped):
            key = None
        if key != self.artwork_key:
            self.reset_artwork()
            self.artwork_key = key
        revision = self.artwork_revision
        if key is None or self.artwork_loaded or self.artwork_fetching == revision:
            return
        self.artwork_fetching = revision
        try:
            # pyatv 0.18's MRP cache also uses only artwork_id and caches empty
            # responses. Evict on item changes/retries so it can fetch fresh data.
            mrp = atv.metadata.get(Protocol.MRP)
            if mrp is not None:
                mrp.artwork_cache.data.pop(artwork_id, None)
        except Exception:
            LOG.debug("artwork cache invalidation unavailable", exc_info=True)
        try:
            async with asyncio.timeout(REFRESH_TIMEOUT):
                art = await atv.metadata.artwork(width=256)
        except Exception:
            LOG.debug("artwork fetch failed", exc_info=True)
            return
        finally:
            if self.artwork_fetching == revision:
                self.artwork_fetching = None
        # A slow fetch must not replace artwork for a newer item or connection.
        if self.atv is not atv or self.artwork_revision != revision:
            return
        if art and art.bytes:
            self.artwork_loaded = True
            emit("artwork", data=base64.b64encode(art.bytes).decode(), mimetype=art.mimetype)

    def reset_volume_controls(self):
        self.volume_revision += 1
        self.volume_request += 1
        self.volume_slider_failed = False

    def volume_state(self):
        atv = self.atv

        def available(feature):
            try:
                if atv is None:
                    return False
                features = atv.features
                if feature in (FeatureName.VolumeUp, FeatureName.VolumeDown):
                    # Match the protocol used for physical volume buttons. The
                    # default MRP feature map can hide Companion's step controls
                    # when HDMI does not expose an absolute audio level.
                    features = features.get(Protocol.Companion) or features
                return features.in_state(FeatureState.Available, feature)
            except Exception:
                return False

        level = None
        if available(FeatureName.Volume):
            try:
                reported = atv.audio.volume
                if (isinstance(reported, (int, float)) and not isinstance(reported, bool)
                        and math.isfinite(reported) and 0 <= reported <= 100):
                    level = reported
            except Exception:
                pass
        # A slider requires both a readable level and absolute-volume control.
        # Button support is independent and does not prove that HDMI-CEC is working.
        return {
            "level": level,
            "available": (not self.volume_slider_failed
                          and available(FeatureName.SetVolume) and level is not None),
            "up_available": available(FeatureName.VolumeUp),
            "down_available": available(FeatureName.VolumeDown),
        }

    def emit_volume(self):
        emit("volume", device_id=self.target_id, **self.volume_state())

    # -- commands ----------------------------------------------------------

    def emit_keyboard(self):
        available, focused = False, False
        if self.atv is not None:
            try:
                available = self.atv.features.in_state(FeatureState.Available, FeatureName.TextAppend)
                focused = self.atv.keyboard.text_focus_state == KeyboardFocusState.Focused
            except exceptions.NotSupportedError:
                pass
        emit("keyboard", available=available, focused=focused)

    def require_atv(self):
        if self.atv is None:
            raise exceptions.ConnectionFailedError("Not connected to an Apple TV")
        return self.atv

    async def after_command(self):
        await asyncio.sleep(0.4)
        await self.refresh()

    async def cmd_key(self, msg):
        key = msg["key"]
        if key not in KEYS:
            raise ValueError(f"unknown key: {key}")
        if msg.get("hold", False):
            if key == "top_menu":
                raise ValueError("top_menu does not support holding")
            await self.remote_button(key, action=InputAction.Hold)
        else:
            await self.remote_button(key)

    async def remote_button(self, key, *, device_id=None, **kwargs):
        atv = self.require_atv()
        # Commands arrive concurrently. Keep button events in order and prevent
        # overlapping protocol takeovers, including taps queued during a hold.
        async with self.remote_commands:
            if atv is not self.atv:
                raise exceptions.ConnectionFailedError("The selected Apple TV changed. Please try again.")
            if key in ("volume_up", "volume_down"):
                if device_id != self.target_id:
                    raise exceptions.ConnectionFailedError("The selected Apple TV changed. Please try again.")
                capability = "up_available" if key == "volume_up" else "down_available"
                if not self.volume_state()[capability]:
                    raise exceptions.NotSupportedError("Volume control isn't available on this Apple TV.")
            action = kwargs.get("action", InputAction.SingleTap)
            # Prefer physical button events for holds and for controls that
            # need Companion for taps, such as Play/Pause at variable speeds.
            use_companion = action == InputAction.Hold or key in ("select", "play_pause", "volume_up", "volume_down")
            release = atv.takeover(Protocol.Companion, RemoteControl) if use_companion else None
            try:
                protocol = atv.remote_control.main_protocol
                # DMAP treats a hold as a tap on older Apple TVs.
                if action == InputAction.Hold and protocol == Protocol.DMAP:
                    raise exceptions.NotSupportedError("Press and hold isn't available on this Apple TV.")
                LOG.info("sending button=%s action=%s protocol=%s", key, action.name,
                         protocol.name if protocol else "unknown")
                await getattr(atv.remote_control, key)(**kwargs)
                LOG.info("sent button=%s action=%s", key, action.name)
            finally:
                if release:
                    release()

    async def cmd_text(self, msg):
        async with self.text_commands:
            atv = self.require_atv()
            # Reject stale drafts after switching TVs, including a queued command.
            if msg.get("device_id") != self.target_id:
                raise TextEntryError("The selected Apple TV changed. Please try again.")
            if not atv.features.in_state(FeatureState.Available, FeatureName.TextAppend):
                raise TextEntryError("Text entry isn't available on this Apple TV.")
            if atv.keyboard.text_focus_state != KeyboardFocusState.Focused:
                raise TextEntryError("Open a text field on your Apple TV first.")
            text = msg.get("text")
            if not isinstance(text, str) or not text or len(text) > 4096:
                raise TextEntryError("Enter between 1 and 4,096 characters.")
            # Append, never replace, the TV's current text. Do not fetch its contents.
            async with asyncio.timeout(8):
                await atv.keyboard.text_append(text)
            emit("text_sent", request=msg.get("request"))

    async def cmd_play_pause(self, msg):
        atv = self.require_atv()
        previous = self.playback_state
        self.play_pause_request += 1
        request = self.play_pause_request
        await self.remote_button("play_pause")
        await self.refresh_after_play_pause(atv, previous, request)

    async def refresh_after_play_pause(self, atv, previous, request):
        # Push updates are preferred. Check promptly in case one is late or missing.
        for delay in PLAY_PAUSE_REFRESH_DELAYS:
            if delay:
                await asyncio.sleep(delay)
            if self.atv is not atv or self.play_pause_request != request:
                return
            observed = self.playback_state
            if observed not in (previous, DeviceState.Loading):
                return
            try:
                async with asyncio.timeout(PLAY_PAUSE_REFRESH_TIMEOUT):
                    playing = await atv.metadata.playing()
            except exceptions.NotSupportedError:
                return
            except Exception:
                LOG.debug("post-play/pause metadata check failed", exc_info=True)
                continue
            if self.atv is not atv or self.play_pause_request != request:
                return
            if self.playback_state != observed:
                continue  # A push arrived during the read. Keep the newer state.
            if transport_state(playing.device_state) not in (previous, DeviceState.Loading):
                await self.publish(playing)
                return

    async def cmd_skip(self, msg):
        atv = self.require_atv()
        seconds = float(msg.get("seconds", 10))
        rc = atv.remote_control
        feature = FeatureName.SkipForward if seconds > 0 else FeatureName.SkipBackward
        if atv.features.in_state(FeatureState.Available, feature):
            await (rc.skip_forward(seconds) if seconds > 0 else rc.skip_backward(-seconds))
        else:
            playing = await atv.metadata.playing()
            await rc.set_position(max(0, int((playing.position or 0) + seconds)))
        await self.after_command()

    async def cmd_seek(self, msg):
        await self.require_atv().remote_control.set_position(int(msg["position"]))
        await self.after_command()

    async def cmd_volume(self, msg):
        atv = self.require_atv()
        if msg.get("device_id") != self.target_id:
            raise exceptions.ConnectionFailedError("The selected Apple TV changed. Please try again.")
        level = msg.get("level")
        if (not isinstance(level, (int, float)) or isinstance(level, bool)
                or not math.isfinite(level) or not 0 <= level <= 100):
            raise ValueError("Volume must be between 0 and 100.")
        if not self.volume_state()["available"]:
            raise exceptions.NotSupportedError("Setting an exact volume isn't available on this Apple TV.")
        self.volume_request += 1
        request, revision = self.volume_request, self.volume_revision
        # pyatv shares one confirmation event between volume commands. Serialize
        # slider writes and physical steps, retaining only the latest queued level.
        async with self.volume_commands:
            if (self.atv is not atv or self.volume_revision != revision
                    or request != self.volume_request or self.volume_slider_failed):
                return
            current = self.volume_state()["level"]
            if current is not None and math.isclose(current, level, abs_tol=0.1):
                self.emit_volume()
                return
            try:
                await atv.audio.set_volume(float(level))
            except TimeoutError:
                if self.atv is not atv or self.volume_revision != revision:
                    return
                state = self.volume_state()
                # A late/rounded level update can arrive without waking pyatv's
                # waiter. Prefer that reported level over a spurious timeout.
                if state["level"] is None or not math.isclose(state["level"], level, abs_tol=1):
                    self.volume_slider_failed = True
                    LOG.warning("volume change not confirmed; disabling slider for this output")
                    message = "The TV didn't confirm the volume change."
                    if state["up_available"] or state["down_available"]:
                        message += " Try the volume buttons."
                    self.emit_volume()
                    emit("error", command="volume", device_id=self.target_id, message=message)
                    return
            if self.atv is atv and self.volume_revision == revision:
                self.emit_volume()

    async def cmd_volume_step(self, msg):
        direction = msg.get("direction")
        if direction not in ("up", "down"):
            raise ValueError("Volume direction must be up or down.")
        # Send physical buttons through Companion when configured. Its Audio API
        # waits for a level update that CEC receivers may never report. Never send
        # a second command just because feedback is absent.
        self.volume_request += 1
        async with self.volume_commands:
            await self.remote_button(f"volume_{direction}", device_id=msg.get("device_id"))
            self.emit_volume()

    async def cmd_power(self, msg):
        if self.atv is None and msg["on"] and self.target_id:
            await self.cmd_connect({"id": self.target_id, "wake": True})
        power = self.require_atv().power
        await (power.turn_on() if msg["on"] else power.turn_off())

    async def cmd_refresh(self, msg):
        await self.refresh()

    # -- pyatv listeners ---------------------------------------------------

    def playstatus_update(self, updater, playstatus):
        asyncio.ensure_future(self.publish(playstatus))

    def playstatus_error(self, updater, exception):
        LOG.debug("push update error: %s", exception)

    def connection_lost(self, exception):
        if self.closing:
            return
        LOG.info("connection lost: %s", exception)
        self.atv = None
        self.playback_state = None
        self.reset_artwork()
        self.reset_volume_controls()
        if self.poll_task:
            self.poll_task.cancel()
            self.poll_task = None
        emit("disconnected", reason=str(exception))
        self.schedule_reconnect()

    def connection_closed(self):
        if self.closing:
            return
        self.connection_lost("connection closed")

    def powerstate_update(self, old_state, new_state):
        emit("power", on=new_state == PowerState.On, known=new_state != PowerState.Unknown)

    def volume_update(self, old_level, new_level):
        self.emit_volume()

    def focusstate_update(self, old_state, new_state):
        self.emit_keyboard()

    def volume_device_update(self, output_device, old_level, new_level):
        self.emit_volume()

    def outputdevices_update(self, old_devices, new_devices):
        if old_devices != new_devices:
            self.reset_volume_controls()
        self.emit_volume()


def main():
    if sys.argv[1:] == ["--self-test"]:
        # Offline release check: exercise native crypto, models, and protocol imports.
        from cryptography.hazmat.primitives.asymmetric import ed25519, x25519
        from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
        from pyatv.auth.hap_srp import SRPAuthHandler
        from pyatv.protocols import PROTOCOLS
        from pyatv.protocols.airplay.srp import LegacySRPAuthHandler, new_credentials
        from pyatv.storage import StorageModel
        from zeroconf import DNSOutgoing

        payload = b"MenuRemote helper check"
        key = ed25519.Ed25519PrivateKey.generate()
        key.public_key().verify(key.sign(payload), payload)
        alice, bob = x25519.X25519PrivateKey.generate(), x25519.X25519PrivateKey.generate()
        if alice.exchange(bob.public_key()) != bob.exchange(alice.public_key()):
            raise RuntimeError("Key exchange failed")
        cipher = ChaCha20Poly1305(bytes(32))
        nonce = bytes(12)
        if cipher.decrypt(nonce, cipher.encrypt(nonce, payload, None), None) != payload:
            raise RuntimeError("Encryption failed")
        StorageModel.model_validate({"version": 1, "devices": []})
        DNSOutgoing(0).packets()
        # Imports alone missed a dependency API break that prevented new pairing.
        hap = SRPAuthHandler()
        hap.initialize()
        hap.step1("1234")
        legacy = LegacySRPAuthHandler(new_credentials())
        legacy.initialize()
        legacy.step1("MenuRemote", "1234")
        emit("self_test", version=pyatv.const.__version__, python=sys.version.split()[0],
             protocols=sorted(protocol.name for protocol in PROTOCOLS), pairing=["HAP", "Legacy"])
        return
    logging.basicConfig(
        stream=sys.stderr,
        level=logging.DEBUG if os.environ.get("ATV_BRIDGE_DEBUG") else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    storage_path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/.pyatv.conf")
    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    try:
        loop.run_until_complete(Bridge(loop, storage_path).run())
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
