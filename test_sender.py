import asyncio
from types import SimpleNamespace
from unittest import IsolatedAsyncioTestCase
from unittest.mock import patch, AsyncMock, Mock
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
            emit.assert_not_called()
            await audio.readframes(352)
            emit.assert_called_once_with(token=7,flowing=True)
        client.stream.stream_file = consume
        proc = SimpleNamespace(stdout=reader,returncode=0)
        with patch('sender.emit') as emit, patch('sender.pyatv.connect',AsyncMock(return_value=client)), patch('sender.aio.create_subprocess_exec',AsyncMock(return_value=proc)):
            await self.sender.play(self.new,7,32)
            client.audio.set_volume.assert_awaited_once_with(32)
            client.close.assert_called_once()
