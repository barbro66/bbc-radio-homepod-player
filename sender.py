import asyncio as aio, sys, os, json, pathlib, base64, io
import pyatv, qrcode
from pyatv.const import Protocol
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
    devices = {}
    async def scan():
        try:
            found = await pyatv.scan(loop,protocol=Protocol.RAOP,timeout=4)
            devices.update({d.identifier:d for d in found if d.identifier})
            emit(devices={k:d.name for k,d in devices.items()})
        except Exception as e:
            emit(problem=str(e))
    async def send(key,token):
        client = proc = None
        try:
            if key not in devices:
                await scan()
            if key not in devices:
                raise RuntimeError('Speaker unavailable. Scan again.')
            client = await aio.wait_for(pyatv.connect(devices[key],loop,protocol=Protocol.RAOP),12)
            proc = await aio.create_subprocess_exec('/opt/homebrew/bin/ffmpeg','-nostdin','-loglevel','error','-i',sys.argv[1],'-vn','-ar','44100','-ac','2','-f','s16be','pipe:1',stdout=aio.subprocess.PIPE)
            await client.stream.stream_file(proc.stdout,metadata=MediaMetadata(title='BBC Radio 4'))
            raise RuntimeError('Stream ended')
        except Exception as e:
            emit(token=token,failed=str(e) or type(e).__name__)
        finally:
            if proc and proc.returncode is None:
                proc.kill()
                await proc.communicate()
            if client:
                client.close()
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
                task = aio.create_task(send(msg['speaker'],msg['token']))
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
    async def get_metadata(self):
        return MediaMetadata(title="BBC Radio 4")
    async def readframes(self, nframes):
        try:
            return await aio.wait_for(self.reader.readexactly(4*nframes),20)
        except aio.IncompleteReadError:
            return b""

async def pcm(reader, rate, channels, width):
    if (rate,channels,width) != (44100,2,2):
        raise RuntimeError("Unsupported speaker audio format")
    return LiveAudio(reader)

if __name__ == '__main__':
    raop.open_source = pcm
    aio.run(main())
