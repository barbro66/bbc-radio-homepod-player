import asyncio as aio, sys, os, json, pathlib, base64, io
import pyatv, qrcode
from pyatv.const import Protocol, PairingRequirement
from pyatv.storage.file_storage import FileStorage
from pyatv.interface import MediaMetadata
from pyhap.accessory import Accessory
from pyhap.accessory_driver import AccessoryDriver
from pyhap.const import CATEGORY_SWITCH

def emit(**data):
    print(json.dumps(data), flush=True)

class Switch(Accessory):
    category = CATEGORY_SWITCH
    def setup_message(self):
        pass

class Sender:
    def __init__(self, loop, url):
        self.loop, self.url = loop, url
        self.devices = {}
        self.storage = None
        self.lock = aio.Lock()

    async def scan(self):
        async with self.lock:
            try:
                found = await aio.wait_for(pyatv.scan(self.loop,protocol=Protocol.RAOP,timeout=4),8)
                self.devices = {d.identifier:d for d in found if d.identifier}
                emit(devices={k:d.name for k,d in self.devices.items()})
            except Exception as e:
                self.devices.clear()
                emit(problem=str(e) or type(e).__name__)

    async def run(self,key,token,volume):
        delay = 0
        while True:
            self.flowing = False
            try:
                if key not in self.devices:
                    await self.scan()
                if key not in self.devices:
                    raise RuntimeError("Speaker unavailable")
                device = self.devices[key]
                if self.storage and device.get_service(Protocol.RAOP).pairing == PairingRequirement.Mandatory:
                    settings = await self.storage.get_settings(device)
                    if not settings.protocols.raop.credentials:
                        emit(token=token,needsPair=True)
                        return
                await self.play(device,token,volume)
                raise RuntimeError("Stream ended")
            except Exception as e:
                # A DHCP lease can change while streaming or between alarms.
                self.devices.pop(key,None)
                if "470" in str(e) and delay:
                    emit(token=token,needsPair=True)
                    return
                if self.flowing:
                    delay = 0
                emit(token=token,retrying=str(e) or type(e).__name__)
                await aio.sleep(delay)
                delay = min(30,max(2,delay*2))

    async def play(self,device,token,volume):
        client = proc = None
        try:
            client = await aio.wait_for(pyatv.connect(device,self.loop,protocol=Protocol.RAOP,storage=self.storage),12)
            await aio.wait_for(client.audio.set_volume(float(max(1,min(100,volume)))),5)
            proc = await aio.create_subprocess_exec('/opt/homebrew/bin/ffmpeg','-nostdin','-loglevel','error','-i',self.url,'-vn','-ar','44100','-ac','2','-f','s16be','pipe:1',stdout=aio.subprocess.PIPE)
            def progress():
                self.flowing = True
                emit(token=token,flowing=True)
            proc.stdout.radio_progress = progress
            await client.stream.stream_file(proc.stdout,metadata=MediaMetadata(title='BBC Radio 4'))
        finally:
            if client:
                client.close()
            if proc and proc.returncode is None:
                try:
                    proc.kill()
                except ProcessLookupError:
                    pass
                await proc.communicate()

async def main():
    os.umask(0o077)
    folder = pathlib.Path.home()/'Library/Application Support/Radio4'
    folder.mkdir(parents=True, exist_ok=True)
    loop = aio.get_running_loop()
    driver = AccessoryDriver(loop=loop, port=51848, persist_file=str(folder/'pairing'))
    switch = Switch(driver,'Radio Four')
    on = switch.add_preload_service('Switch').get_characteristic('On')
    on.setter_callback = lambda value: emit(command='play' if value else 'stop')
    driver.add_accessory(accessory=switch)
    reader = aio.StreamReader()
    await loop.connect_read_pipe(lambda:aio.StreamReaderProtocol(reader),sys.stdin)
    sender = Sender(loop,sys.argv[1])
    sender.storage = FileStorage(str(folder/'airplay.json'),loop)
    await sender.storage.load()
    scan = sender.scan
    pin_queue = aio.Queue()
    async def authorize(key):
        handler = None
        try:
            await scan()
            if key not in sender.devices:
                raise RuntimeError("Speaker unavailable")
            handler = await pyatv.pair(sender.devices[key],Protocol.RAOP,loop,storage=sender.storage,name="Radio 4")
            await aio.wait_for(handler.begin(),15)
            emit(pinRequested=key)
            pin = await aio.wait_for(pin_queue.get(),90)
            if not pin:
                emit(pairStatus="Pairing cancelled")
                return
            handler.pin(int(pin))
            await aio.wait_for(handler.finish(),15)
            if not handler.has_paired:
                raise RuntimeError("Pairing incomplete")
            await sender.storage.save()
            emit(pairStatus="AirPlay paired. Press Play.")
        except Exception as e:
            emit(pairStatus="Pairing failed · " + (str(e) or type(e).__name__))
        finally:
            if handler:
                await handler.close()
    pairing_task = None
    async def pairing():
        last = None
        while True:
            if last != driver.state.paired:
                last = driver.state.paired
                buf = io.BytesIO()
                if not last:
                    qrcode.make(switch.xhm_uri()).save(buf,format='PNG')
                emit(home='Paired with Apple Home' if last else 'Add Accessory in Apple Home',qr=base64.b64encode(buf.getvalue()).decode())
            await aio.sleep(1)
    task = None
    scan_task = aio.create_task(scan())
    try:
        await driver.async_start()
        monitor = aio.create_task(pairing())
    except Exception as e:
        emit(home='HomeKit unavailable · '+str(e))
        monitor = None
    while line := await reader.readline():
        msg = json.loads(line)
        if 'pair' in msg:
            if pairing_task and not pairing_task.done():
                pairing_task.cancel()
                await aio.gather(pairing_task,return_exceptions=True)
            pin_queue = aio.Queue()
            pairing_task = aio.create_task(authorize(msg['pair']))
        if 'pin' in msg:
            pin_queue.put_nowait(msg['pin'])
        if 'on' in msg:
            on.set_value(msg['on'])
        if 'scan' in msg and scan_task.done():
            scan_task = aio.create_task(scan())
        if 'speaker' in msg:
            if task:
                task.cancel()
                await aio.gather(task,return_exceptions=True)
            task = None
            if msg['speaker']:
                task = aio.create_task(sender.run(msg['speaker'],msg['token'],msg['volume']))
    if task:
        task.cancel()
        await aio.gather(task,return_exceptions=True)
    if monitor:
        monitor.cancel()
        await driver.async_stop()

# pyatv 0.18.0 normally probes seekable files. FFmpeg already decodes the
# live playlist. Feed network-order samples directly into its RAOP packetizer.
from pyatv.protocols import raop
class LiveAudio(raop.AudioSource):
    sample_rate, channels, sample_size, duration = 44100, 2, 2, 0
    def __init__(self, reader):
        self.reader = reader
        self.last = None
    async def get_metadata(self):
        return MediaMetadata(title="BBC Radio 4")
    async def readframes(self, nframes):
        try:
            data = await aio.wait_for(self.reader.readexactly(4*nframes),20)
            # RAOP requests another frame only after sending the prior packet.
            now = aio.get_running_loop().time()
            if self.last is None:
                self.last = 0
            elif now - self.last >= 3:
                self.last = now
                getattr(self.reader,"radio_progress",lambda:None)()
            return data
        except aio.IncompleteReadError:
            return b""

async def pcm(reader, rate, channels, width):
    if (rate,channels,width) != (44100,2,2):
        raise RuntimeError("Unsupported speaker audio format")
    return LiveAudio(reader)

if __name__ == '__main__':
    raop.open_source = pcm
    aio.run(main())
