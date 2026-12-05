#!/bin/sh
# 声で話しかけて、声で返ってくる試作を起動する（TTS サーバーも一緒に起動・終了する）。
# 前提: Ollama が起動していて、モデルが入っている（ollama pull qwen3:4b-instruct-2507-q4_K_M）。
#       models/ に VOICEVOX Core 一式がある（README の「キャラ素材」を参照）。
cd "$(dirname "$0")/.." || exit 1
if ! curl -s -m 1 localhost:50021 >/dev/null 2>&1; then
  scripts/tts_server.sh > /tmp/aun-tts.log 2>&1 &
  TTS_PID=$!
  trap 'kill $TTS_PID 2>/dev/null' EXIT INT TERM
  printf 'TTS サーバーを起動中'
  for _ in $(seq 1 30); do
    grep -q ready /tmp/aun-tts.log 2>/dev/null && break
    printf '.'; sleep 1
  done
  echo
fi
swift run -q aun-talk "$@"
