import asyncio as a,re
from sender import pcm as open_source
async def run():
 url=re.search('https:[^"]+',open('main.swift').read())[0]
 p=await a.create_subprocess_exec('/opt/homebrew/bin/ffmpeg','-nostdin','-loglevel','error','-i',url,'-vn','-ar','44100','-ac','2','-f','s16be','pipe:1',stdout=a.subprocess.PIPE)
 try:
  src=await open_source(p.stdout,44100,2,2)
  print('Decoded bytes',len(await src.readframes(352)))
  await src.close()
 finally:
  if p.returncode is None:p.kill()
  await p.communicate()
a.run(a.wait_for(run(),20))
