import asyncio
from types import SimpleNamespace
from unittest import IsolatedAsyncioTestCase
from unittest.mock import patch, AsyncMock, Mock, ANY
import sender

class Recovery(IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.sender = sender.Sender(asyncio.get_running_loop(),'url')
        self.old = SimpleNamespace(identifier='pod',name='Room',address='old')
        self.new = SimpleNamespace(identifier='pod',name='Room',address='new')
        self.sender.devices['pod'] = self.old

    async def test_rescan_after_connection_failure_and_stream_loss(self):
        for reason in (TimeoutError(), RuntimeError("Stream ended")):
            self.sender.devices['pod'] = self.old
            self.sender.play = AsyncMock(side_effect=[reason,asyncio.CancelledError()])
            with patch('sender.pyatv.scan',AsyncMock(return_value=[self.new])) as scan:
                with self.assertRaises(asyncio.CancelledError):
                    await self.sender.run('pod',1,34)
                scan.assert_awaited_once()
                self.assertEqual([c.args[0].address for c in self.sender.play.await_args_list],['old','new'])

    async def test_empty_scan_forgets_old_address(self):
        with patch('sender.pyatv.scan',AsyncMock(return_value=[])):
            await self.sender.scan()
            self.assertFalse(self.sender.devices)

    async def test_volume_and_flow(self):
        reader = asyncio.StreamReader()
        reader.feed_data(bytes(2816))
        client = Mock()
        client.audio.set_volume = AsyncMock()
        async def consume(src,metadata):
            audio = await sender.pcm(src,44100,2,2)
            await audio.readframes(352)
            emit.assert_called_once_with(token=7,volumeSet=True)
            await audio.readframes(352)
            emit.assert_called_with(token=7,flowing=True,at=ANY)
        client.stream.stream_file = consume
        proc = SimpleNamespace(stdout=reader,returncode=0)
        with patch('sender.emit') as emit, patch('sender.pyatv.connect',AsyncMock(return_value=client)), patch('sender.aio.create_subprocess_exec',AsyncMock(return_value=proc)):
            await self.sender.play(self.new,7,32)
            client.audio.set_volume.assert_awaited_once_with(32)
            client.close.assert_called_once()

    async def test_event_ack_and_cancel_without_retry(self):
        import plistlib
        from pyatv.support.http import HttpRequest
        client = Mock()
        client.audio.set_volume = AsyncMock()
        async def consume(src,metadata):
            channel = object.__new__(sender.RadioEvents)
            channel.callback = sender.RadioEvents.active
            channel.send = Mock()
            channel.buffer = b""
            for cmd in ("play","pause"):
                body = plistlib.dumps({"type":"sendMediaRemoteCommand","params":{"command":cmd}},fmt=plistlib.FMT_BINARY)
                request = HttpRequest("POST","/command","RTSP","1.0",{"CSeq":"1","Content-Type":"application/x-apple-binary-plist"},body)
                channel.buffer += channel.format_request(request)
                channel.handle_received()
                self.assertIn(b"200 OK",channel.send.call_args.args[0])
                if cmd == "play":
                    emit.assert_called_once_with(token=9,volumeSet=True)
            await asyncio.sleep(0)
        client.stream.stream_file = consume
        proc = SimpleNamespace(stdout=asyncio.StreamReader(),returncode=0)
        with patch('sender.emit') as emit, patch('sender.pyatv.connect',AsyncMock(return_value=client)), patch('sender.aio.create_subprocess_exec',AsyncMock(return_value=proc)):
            task = asyncio.create_task(self.sender.run('pod',9,35))
            with self.assertRaises(asyncio.CancelledError):
                await asyncio.wait_for(task,2)
            emit.assert_called_with(token=9,receiverStop=True)
            self.assertIsNone(sender.RadioEvents.active)

    def test_media_remote_codes(self):
        import plistlib
        for code, expected in enumerate([None,"pause","toggle","stop",None,None]):
            body = plistlib.dumps(dict(type="sendMediaRemoteCommand",modernMediaRemoteCommand=code),fmt=plistlib.FMT_BINARY)
            request = SimpleNamespace(method="POST",path="/command",body=body)
            self.assertEqual(sender.transport_command(request),expected)
            request.body = plistlib.dumps(dict(type="sendMediaRemoteCommand",modernMediaRemoteCommand=str(code)),fmt=plistlib.FMT_BINARY)
            self.assertEqual(sender.transport_command(request),expected)

    def test_only_explicit_transport_requests(self):
        for method,path,body,result in [
            ("POST","/stop",b"","stop"),("PAUSE","*",b"","pause"),
            ("POST","/event",b'{"type":"stop"}',"stop"),
            ("POST","/event",b'{"title":"pause"}',None),
            ("POST","/command",b"invalid",None),
            ("TEARDOWN","*",b"",None)]:
            req = SimpleNamespace(method=method,path=path,body=body)
            self.assertEqual(sender.transport_command(req),result)

    async def test_wake_after_deadline_never_connects(self):
        self.sender.play = AsyncMock()
        with patch("sender.time.time",return_value=8*3600), patch("sender.emit") as emit:
            await self.sender.run("pod",4,35,deadline=900)
            emit.assert_called_once_with(token=4,expired=True)
            self.sender.play.assert_not_called()

    async def test_expiry_during_scan(self):
        self.sender.devices.clear()
        with patch("sender.time.time",return_value=899) as clock, patch("sender.emit") as emit:
            async def scan():
                clock.return_value = 900
                self.sender.devices["pod"] = self.new
            self.sender.scan = scan
            self.sender.play = AsyncMock()
            await self.sender.run("pod",4,35,deadline=900)
            self.sender.play.assert_not_called()
            emit.assert_called_once_with(token=4,expired=True)

    async def test_volume_only_once_across_disconnects(self):
        client = Mock()
        client.audio.set_volume = AsyncMock()
        client.stream.stream_file = AsyncMock(side_effect=[RuntimeError("dropped"),asyncio.CancelledError()])
        proc = SimpleNamespace(stdout=asyncio.StreamReader(),returncode=0)
        with patch("sender.pyatv.scan",AsyncMock(return_value=[self.new])), patch("sender.pyatv.connect",AsyncMock(return_value=client)), patch("sender.aio.create_subprocess_exec",AsyncMock(return_value=proc)):
            with self.assertRaises(asyncio.CancelledError):
                await self.sender.run("pod",5,35)
            self.assertEqual(client.stream.stream_file.await_count,2)
            client.audio.set_volume.assert_awaited_once_with(35)
            with self.assertRaises(asyncio.CancelledError):
                client.stream.stream_file.side_effect = asyncio.CancelledError()
                await self.sender.run("pod",6,0)
            client.audio.set_volume.assert_awaited_once_with(35)

class HomeStations(IsolatedAsyncioTestCase):
    async def test_switches_keep_ids_and_route_commands(self):
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as folder:
            driver = sender.AccessoryDriver(loop=asyncio.get_running_loop(),address="127.0.0.1",persist_file=str(Path(folder)/"test"))
            accessory = sender.Switch(driver,"BBC Radio")
            switches = sender.StationSwitches(accessory)
            primary = accessory.iid_manager.get_iid(switches.services[""].get_characteristic("On"))
            first = dict(id="one",slot=1,name="Radio One")
            second = dict(id="custom",slot=2,name="Other station")
            switches.configure([first,second])
            driver.add_accessory(accessory=accessory)
            self.assertTrue(driver.accessories_hash)
            other = switches.services["custom"].get_characteristic("On")
            iid = accessory.iid_manager.get_iid(other)
            with patch("sender.emit") as sent:
                other.client_update_value(True)
                sent.assert_called_once_with(command="play",preset="custom")
                switches.update("custom")
                self.assertTrue(other.value)
                self.assertFalse(switches.services["one"].get_characteristic("On").value)
                switches.update(None)
                self.assertFalse(other.value)
            switches.configure([second])
            switches.configure([second,first])
            self.assertEqual(accessory.iid_manager.get_iid(other),iid)
            self.assertEqual(accessory.iid_manager.get_iid(switches.services[""].get_characteristic("On")),primary)

class PairingName(IsolatedAsyncioTestCase):
    async def test_client_name_only_during_pairing(self):
        from pyatv.protocols.airplay.auth import hap
        seen = []
        class Http:
            async def post(self,path,body=None,headers=None):
                seen.append((path,dict(headers)))
                raise RuntimeError("stop")
        original = hap.AirPlayHapPairSetupProcedure.start_pairing
        try:
            sender.name_pairing_client("Radio")
            procedure = hap.AirPlayHapPairSetupProcedure(Http(),Mock())
            with self.assertRaises(RuntimeError):
                await procedure.start_pairing()
        finally:
            hap.AirPlayHapPairSetupProcedure.start_pairing = original
        self.assertEqual(seen[0][0],"/pair-pin-start")
        self.assertEqual(seen[0][1]["X-Apple-Client-Name"],"Radio")
        self.assertNotIn("X-Apple-Client-Name",hap._AIRPLAY_HEADERS)
