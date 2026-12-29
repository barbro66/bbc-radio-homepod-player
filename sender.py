import asyncio as aio, sys, os, json, pathlib, base64, io
import pyatv, qrcode
from pyatv.const import Protocol, PairingRequirement
from pyatv.storage.file_storage import FileStorage
from pyatv.interface import MediaMetadata
from pyhap.accessory import Accessory
from pyhap.accessory_driver import AccessoryDriver
from pyhap.const import CATEGORY_SWITCH

import logging, plistlib, time
from logging.handlers import RotatingFileHandler
from pyatv.protocols.raop.protocols import airplayv2

events = logging.getLogger("radio.events")

def transport_command(request):
    """Only explicit transport commands count. Disconnects still retry."""
    method = request.method.lower()
    if method in ("stop", "pause"):
        return method
    path = request.path.partition("?")[0].lower()
    if method != "post":
        return None
    if path in ("/stop", "/pause", "/ctrl-int/1/stop", "/ctrl-int/1/pause"):
        return path.rsplit("/",1)[1]
    if path not in ("/command", "/event", "/remotecontrol"):
        return None
    body = request.body
    if not body or len(body) > 65536:
        return None
    if isinstance(body, str):
        body = body.encode()
    try:
        payload = plistlib.loads(body) if body.startswith((b"bplist",b"<")) else json.loads(body)
    except Exception:
        return None
    if not isinstance(payload,dict):
        return None
    kind = payload.get("type")
    # HomePod also sends the MediaRemote number as a plist string.
    if kind == "sendMediaRemoteCommand":
        code = payload.get("modernMediaRemoteCommand")
        if isinstance(code,str):
            code = code.strip()
            if code.isdecimal() and len(code) <= 4:
                code = int(code)
            elif code.lower() in ("pause","stop","toggle"):
                return code.lower()
            else:
                events.info("unknown MediaRemote code %.48r",code)
        if type(code) is int:
            events.info("MediaRemote code %d",code)
            return {1:"pause",2:"toggle",3:"stop"}.get(code)
    if kind in ("stop","pause"):
        return kind
    params = payload.get("params",{})
    for obj in (payload,params):
        if isinstance(obj,dict):
            cmd = obj.get("command")
            if isinstance(cmd,str) and cmd.lower() in ("pause","stop"):
                return cmd.lower()
    return None

class RadioEvents(airplayv2.EventChannel):
    """Keep pyatv's normal replies. Capture the session at channel creation."""
    active = None

    def __init__(self,*args,**kwargs):
        super().__init__(*args,**kwargs)
        self.callback = RadioEvents.active
        events.info("channel opened")

    def parse_request(self,data):
        result = super().parse_request(data)
        request = result[0]
        if request:
            cmd = transport_command(request)
            path = request.path.partition("?")[0]
            events.info("event %s bytes=%d command=%s",
                        path if path in ("/command","/event","/pause","/stop","/feedback") else "other",
                        len(request.body or b""),cmd or "-")
            if cmd and self.callback:
                self.callback(cmd)
        return result


FFMPEG = str(pathlib.Path(sys.executable).with_name("ffmpeg")) if getattr(sys,"frozen",False) else "/opt/homebrew/bin/ffmpeg"

def kind(device):
    """A coarse receiver type for the icon beside its name."""
    info = getattr(device,"device_info",None)
    text = (str(getattr(info,"raw_model","") or "")+" "+str(getattr(info,"model","") or "")).lower()
    for word,name in (("audioaccessory5","homepodmini"),("homepodmini","homepodmini"),("audioaccessory","homepod"),
                      ("homepod","homepod"),("appletv","appletv"),("homeaccessory","display"),("airport","airport"),("mac","mac")):
        if word in text:
            return name
    return "speaker"

def emit(**data):
    print(json.dumps(data), flush=True)

class Switch(Accessory):
    category = CATEGORY_SWITCH
    def setup_message(self):
        pass

class Expired(Exception):
    pass

class Sender:
    def __init__(self, loop, url):
        self.loop, self.url = loop, url
        self.title = "BBC Radio 4"
        self.devices = {}
        self.storage = None
        self.deadline = float("inf")
        self.volume_set = False
        self.client = None
        self.volume_job = None
        self.flowing = False
        self.lock = aio.Lock()

    def adjust_volume(self,value):
        if self.volume_job:
            self.volume_job.cancel()
        client = self.client
        async def change():
            try:
                await aio.sleep(0.12)
                if client is not None and client is self.client:
                    await aio.wait_for(client.audio.set_volume(float(max(0,min(100,value)))),4)
            except Exception:
                emit(volumeError=True)
        self.volume_job = aio.create_task(change())

    async def scan(self):
        async with self.lock:
            try:
                found = await aio.wait_for(pyatv.scan(self.loop,protocol=Protocol.RAOP,timeout=4),8)
                self.devices = {d.identifier:d for d in found if d.identifier}
                emit(devices={k:d.name for k,d in self.devices.items()},kinds={k:kind(d) for k,d in self.devices.items()})
            except Exception as e:
                self.devices.clear()
                emit(problem=str(e) or type(e).__name__)

    def check_deadline(self):
        if time.time() >= self.deadline:
            raise Expired()

    async def run(self,key,token,volume,deadline=None):
        self.deadline = deadline if deadline is not None else time.time()+900
        self.volume_set = not volume
        delay = 0
        while True:
            self.flowing = False
            try:
                self.check_deadline()
                if key not in self.devices:
                    await self.scan()
                    self.check_deadline()
                if key not in self.devices:
                    raise RuntimeError("Speaker unavailable")
                device = self.devices[key]
                if self.storage and device.get_service(Protocol.RAOP).pairing == PairingRequirement.Mandatory:
                    settings = await self.storage.get_settings(device)
                    if not settings.protocols.raop.credentials:
                        # The receiver wants a one-time code, which it shows on its screen.
                        emit(token=token,needsPair=True,code=True)
                        return
                await self.play(device,token,0 if self.volume_set else volume)
                raise RuntimeError("Stream ended")
            except Expired:
                events.info("retry deadline reached")
                emit(token=token,expired=True)
                return
            except Exception as e:
                # A DHCP lease can change while streaming or between alarms.
                self.devices.pop(key,None)
                if "470" in str(e) and delay:
                    emit(token=token,needsPair=True)
                    return
                if self.flowing:
                    delay = 0
                events.info("retry after %s, %.0fs remaining",type(e).__name__,max(0,self.deadline-time.time()))
                emit(token=token,retrying=str(e) or type(e).__name__)
                await aio.sleep(min(delay,max(0,self.deadline-time.time())))
                delay = min(30,max(2,delay*2))

    async def play(self,device,token,volume):
        client = proc = None
        owner = aio.current_task()
        def stop_from_receiver(command):
            if RadioEvents.active is stop_from_receiver and not owner.cancelling():
                events.info("receiver %s, ending stream",command)
                emit(token=token,receiverStop=True)
                owner.cancel()
        RadioEvents.active = stop_from_receiver
        events.info("starting stream")
        try:
            client = await aio.wait_for(pyatv.connect(device,self.loop,protocol=Protocol.RAOP,storage=self.storage),12)
            self.check_deadline()
            self.client = client
            if volume:
                await aio.wait_for(client.audio.set_volume(float(max(1,min(100,volume)))),5)
                self.volume_set = True
                emit(token=token,volumeSet=True)
            self.check_deadline()
            proc = await aio.create_subprocess_exec(FFMPEG,'-nostdin','-loglevel','error','-protocol_whitelist','http,https,tcp,tls,crypto,httpproxy','-i',self.url,'-vn','-ar','44100','-ac','2','-f','s16be','pipe:1',stdout=aio.subprocess.PIPE)
            def progress():
                self.check_deadline()
                now = time.time()
                self.deadline = now+900
                if not self.flowing:
                    events.info("audio flowing")
                self.flowing = True
                emit(token=token,flowing=True,at=now)
            proc.stdout.radio_progress = progress
            proc.stdout.station_title = self.title
            await client.stream.stream_file(proc.stdout,metadata=MediaMetadata(title=self.title))
        finally:
            self.client = None
            RadioEvents.active = None
            events.info("stream closed")
            if client:
                client.close()
            if proc and proc.returncode is None:
                try:
                    proc.kill()
                except ProcessLookupError:
                    pass
                await proc.communicate()

class StationSwitches:
    """Preserve the original switch and allocate permanent IDs to optional services."""
    def __init__(self, accessory):
        self.accessory = accessory
        self.services = {}
        self.active = None
        original = accessory.add_preload_service("Switch")
        original.is_primary_service = True
        self.bind("", original)

    def bind(self, key, service):
        self.services[key] = service
        def changed(value):
            events.info("Home %s switch %s", "station" if key else "default", "on" if value else "off")
            emit(command="play" if value else "stop",preset=key)
        service.get_characteristic("On").setter_callback = changed

    def configure(self, choices):
        wanted = {item["id"] for item in choices}
        manager = self.accessory.iid_manager
        changed = False
        for key in list(self.services):
            if key and key not in wanted:
                service = self.services.pop(key)
                self.accessory.services.remove(service)
                for obj in [service, *service.characteristics]:
                    manager.remove_obj(obj)
                changed = True
        for item in choices:
            key = item["id"]
            if key in self.services:
                continue
            # Reserve ten IIDs per slot, never reuse a slot for a different station.
            manager.counter = 100 + 10 * item["slot"]
            service = self.accessory.add_preload_service("Switch",chars=["Name"],unique_id=key)
            service.display_name = item["name"]
            service.configure_char("Name", value=item["name"])
            self.bind(key,service)
            changed = True
        return changed

    def update(self, active):
        self.active = active
        for key,service in self.services.items():
            service.get_characteristic("On").set_value(active == key)

async def main():
    os.umask(0o077)
    # A test copy of the app passes its own folder, port and name, so it starts
    # as a fresh install and leaves the real pairing alone.
    support = pathlib.Path.home()/'Library/Application Support'
    folder = support/os.environ.get("RADIO_FOLDER","BBC Radio HomePod Player")
    old = support/"Radio4"
    if "RADIO_FOLDER" not in os.environ and old.is_dir() and not folder.exists():
        # The name from before version 1.0.1. Moving it keeps the Apple Home pairing.
        old.rename(folder)
    folder.mkdir(parents=True, exist_ok=True)
    log = RotatingFileHandler(folder/"events.log",maxBytes=65536,backupCount=1)
    log.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
    events.addHandler(log)
    events.setLevel(logging.INFO)
    events.info("helper started")
    loop = aio.get_running_loop()
    driver = AccessoryDriver(loop=loop, port=int(os.environ.get("RADIO_PORT","51848")), persist_file=str(folder/'pairing'))
    switch = Switch(driver,os.environ.get("RADIO_NAME","BBC Radio"))
    controls = StationSwitches(switch)
    reader = aio.StreamReader()
    await loop.connect_read_pipe(lambda:aio.StreamReaderProtocol(reader),sys.stdin)
    first = await reader.readline()
    if not first:
        return
    controls.configure(json.loads(first)["switches"])
    driver.add_accessory(accessory=switch)
    stations = {s["id"]:s for s in json.loads(pathlib.Path(__file__).with_name("stations.json").read_text())}
    sender = Sender(loop,stations["bbc_radio_fourfm"]["url"])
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
            handler = await pyatv.pair(sender.devices[key],Protocol.RAOP,loop,storage=sender.storage,name="BBC Radio HomePod Player")
            await aio.wait_for(handler.begin(),15)
            events.info("pairing code requested")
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
            events.info("pairing saved")
            emit(pairStatus="AirPlay paired. Press Play.")
        except Exception as e:
            events.info("pairing failed: %s %.120s",type(e).__name__,e)
            emit(pairStatus="Pairing failed: " + (str(e) or type(e).__name__))
        finally:
            if handler:
                await handler.close()
    pairing_task = None
    async def pairing():
        last = None
        while True:
            # A paired home hub normally keeps a connection open.
            value = ("connected" if driver.http_server.connections else "paired") if driver.state.paired else "unpaired"
            if last != value:
                last = value
                code = ""
                if value == "unpaired":
                    buf = io.BytesIO()
                    qrcode.make(switch.xhm_uri()).save(buf,format="PNG")
                    code = base64.b64encode(buf.getvalue()).decode()
                events.info("Apple Home %s",value)
                emit(home=value,homeState=value,qr=code)
            await aio.sleep(1)
    task = None
    scan_task = aio.create_task(scan())
    try:
        await driver.async_start()
        monitor = aio.create_task(pairing())
    except Exception as e:
        emit(home='Apple Home unavailable: '+str(e),homeState='error',qr='')
        monitor = None
    while line := await reader.readline():
        msg = json.loads(line)
        if "switches" in msg and controls.configure(msg["switches"]):
            if driver.state.set_accessories_hash(driver.accessories_hash):
                driver.persist()
                if monitor:
                    driver.update_advertisement()
            events.info("Home station count %d",len(msg["switches"]))
        if "liveVolume" in msg:
            sender.adjust_volume(msg["liveVolume"])
        if 'pair' in msg:
            if pairing_task and not pairing_task.done():
                pairing_task.cancel()
                await aio.gather(pairing_task,return_exceptions=True)
            pin_queue = aio.Queue()
            pairing_task = aio.create_task(authorize(msg['pair']))
        if 'pin' in msg:
            pin_queue.put_nowait(msg['pin'])
        if 'on' in msg:
            controls.update(msg.get('active','') if msg['on'] else None)
            events.info('switch state %s', 'on' if msg['on'] else 'off')
        if 'scan' in msg and scan_task.done():
            scan_task = aio.create_task(scan())
        if 'speaker' in msg:
            if task:
                task.cancel()
                await aio.gather(task,return_exceptions=True)
            task = None
            if msg['speaker']:
                station = stations.get(msg["station"])
                if station is None or station["url"] != msg["url"]:
                    from urllib.parse import urlsplit
                    try:
                        url = urlsplit(msg["url"])
                        if url.scheme not in ("https","http") or not url.hostname or url.username or url.password:
                            raise ValueError()
                    except (KeyError,ValueError):
                        emit(token=msg["token"],receiverStop=True)
                        continue
                    station = {"url":msg["url"],"name":msg["title"]}
                sender.url, sender.title = station["url"], station["name"]
                events.info("station %s",sender.title)
                task = aio.create_task(sender.run(msg['speaker'],msg['token'],msg['volume'],msg['deadline']))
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
        return MediaMetadata(title=getattr(self.reader,"station_title","BBC Radio 4"))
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

def name_pairing_client(name="BBC Radio HomePod Player"):
    """Receivers on OS 27 (HomeView, Apple TV) show the pairing code only when
    the request names the client. pyatv 0.18.0 sends no name: postlund/pyatv#2894.
    The header is present only while a pairing step runs."""
    from pyatv.protocols.airplay.auth import hap
    def named(method):
        async def run(self,*args,**kwargs):
            hap._AIRPLAY_HEADERS["X-Apple-Client-Name"] = name
            try:
                return await method(self,*args,**kwargs)
            finally:
                hap._AIRPLAY_HEADERS.pop("X-Apple-Client-Name",None)
        return run
    setup = hap.AirPlayHapPairSetupProcedure
    setup.start_pairing = named(setup.start_pairing)
    setup.finish_pairing = named(setup.finish_pairing)

async def pcm(reader, rate, channels, width):
    if (rate,channels,width) != (44100,2,2):
        raise RuntimeError("Unsupported speaker audio format")
    return LiveAudio(reader)

if __name__ == '__main__':
    airplayv2.EventChannel = RadioEvents
    raop.open_source = pcm
    name_pairing_client()
    if "--self-test" in sys.argv:
        import subprocess
        assert len(json.loads(pathlib.Path(__file__).with_name("stations.json").read_text())) >= 20
        qrcode.make("radio-test").save(io.BytesIO(),format="PNG")
        subprocess.run([FFMPEG,"-v","error","-f","lavfi","-i","anullsrc","-t","0.1","-f","null","-"],check=True)
        print("Station catalogue, QR generation and FFmpeg OK")
    else:
        aio.run(main())
