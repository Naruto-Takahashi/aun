import asyncio, time, glob, json
from pathlib import Path
from voicevox_core.blocking import Onnxruntime, OpenJtalk, Synthesizer, VoiceModelFile
V=str(Path(__file__).resolve().parents[2]/"models/voicevox_core")
ort=Onnxruntime.load_once(filename=glob.glob(V+"/onnxruntime/lib/libvoicevox_onnxruntime*.dylib")[0])
oj=OpenJtalk(glob.glob(V+"/dict/*")[0])
syn=Synthesizer(ort,oj)
found=None
for f in sorted(glob.glob(V+"/models/vvms/*.vvm")):
    m=VoiceModelFile.open(f)
    for c in m.metas:
        if "WhiteCUL" in c.name:
            found=(f,m,c); 
    if found: break
f,m,c=found
print("model",Path(f).name,[ (s.name,s.id) for s in c.styles])
t=time.perf_counter(); syn.load_voice_model(m); print("load_model ms",round((time.perf_counter()-t)*1000))
sid=c.styles[0].id
texts=["おはよう、","今日は会議が2件あるよ。","来週の火曜日、15時に歯医者を入れておくね。"]
for r in range(3):
    for tx in texts:
        t0=time.perf_counter()
        q=syn.create_audio_query(tx,sid)
        t1=time.perf_counter()
        w=syn.synthesis(q,sid)
        t2=time.perf_counter()
        dur=len(w)  # bytes
        moras=sum(len(p.moras) for p in q.accent_phrases)
        print(f"r{r} chars={len(tx)} query={1000*(t1-t0):.0f}ms synth={1000*(t2-t1):.0f}ms total={1000*(t2-t0):.0f}ms moras={moras} wavbytes={dur}")
