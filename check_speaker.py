"""Send five seconds of silence to a named receiver without changing volume."""
import asyncio, sys
import sender
from pyatv.const import Protocol

async def check(name):
    loop = asyncio.get_running_loop()
    devices = await sender.pyatv.scan(loop,protocol=Protocol.RAOP)
    device, = [d for d in devices if d.name == name]
    client = await sender.pyatv.connect(device,loop,protocol=Protocol.RAOP)
    try:
        reader = asyncio.StreamReader()
        reader.feed_data(bytes(44100*4*5))
        reader.feed_eof()
        reader.radio_progress = lambda: print("Sending silent frames",flush=True)
        sender.raop.open_source = sender.pcm
        sender.airplayv2.EventChannel = sender.RadioEvents
        await client.stream.stream_file(reader,metadata=sender.MediaMetadata(title="Radio 4 silent test"))
        print("Completed silent AirPlay stream")
    finally:
        tasks = client.close()
        if tasks:
            await asyncio.gather(*tasks,return_exceptions=True)

if __name__ == "__main__":
    asyncio.run(asyncio.wait_for(check(sys.argv[1]),35))
