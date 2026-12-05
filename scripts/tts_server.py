"""VOICEVOX Core（WhiteCUL）を localhost で動かす TTS サーバー（試作用）。

Swift から C API を直接呼ぶ実装ができるまでのつなぎ。
起動: scripts/tts_server.sh
POST /synth  body: {"text": "...", "style": 23}  →  WAV（24kHz mono 16bit）
  レスポンスヘッダ X-Moras: JSON [{"t": "コ", "s": 0.0, "e": 0.12}, ...]（秒）
"""
import glob
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from voicevox_core.blocking import Onnxruntime, OpenJtalk, Synthesizer, VoiceModelFile

V = Path(__file__).resolve().parents[1] / "models" / "voicevox_core"
ort = Onnxruntime.load_once(filename=glob.glob(str(V / "onnxruntime/lib/libvoicevox_onnxruntime*.dylib"))[0])
syn = Synthesizer(ort, OpenJtalk(glob.glob(str(V / "dict/*"))[0]))
WHITECUL = None
for f in sorted(glob.glob(str(V / "models/vvms/*.vvm"))):
    m = VoiceModelFile.open(f)
    if any("WhiteCUL" in c.name for c in m.metas):
        syn.load_voice_model(m)
        WHITECUL = m
        break
assert WHITECUL, "WhiteCUL のモデルが見つからない"
DEFAULT_STYLE = 23  # ノーマル（24 たのしい / 25 かなしい / 26 びえーん）


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        style = body.get("style", DEFAULT_STYLE)
        q = syn.create_audio_query(body["text"], style)
        q.speed_scale = body.get("speed", 1.1)  # VoxMate は 1.12 だった
        wav = syn.synthesis(q, style)
        sp = q.speed_scale or 1.0
        t = (q.pre_phoneme_length or 0) / sp   # 先頭の無音
        moras = []
        for p in q.accent_phrases:
            for mo in p.moras:
                d = ((mo.consonant_length or 0) + (mo.vowel_length or 0)) / sp
                moras.append({"t": mo.text, "v": mo.vowel, "s": round(t, 3), "e": round(t + d, 3)})
                t += d
            pm = p.pause_mora
            if pm:
                t += ((pm["vowel_length"] if isinstance(pm, dict) else pm.vowel_length) or 0) / sp
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        style = body.get("style", DEFAULT_STYLE)
        q = syn.create_audio_query(body["text"], style)
        q.speed_scale = body.get("speed", 1.1)  # VoxMate は 1.12 だった
        wav = syn.synthesis(q, style)
        t = 0.0
        moras = []
        for p in q.accent_phrases:
            for mo in p.moras:
                d = (mo.consonant_length or 0) + (mo.vowel_length or 0)
                moras.append({"t": mo.text, "v": mo.vowel, "s": round(t, 3), "e": round(t + d, 3)})
                t += d
            pm = p.pause_mora
            if pm:
                t += (pm["vowel_length"] if isinstance(pm, dict) else pm.vowel_length) or 0
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(wav)))
        self.send_header("X-Moras", json.dumps(moras, ensure_ascii=True))
        self.end_headers()
        self.wfile.write(wav)


port = int(sys.argv[1]) if len(sys.argv) > 1 else 50021
print(f"tts_server: WhiteCUL ready on :{port}", flush=True)
ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
