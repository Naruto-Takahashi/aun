#!/bin/sh
# VOICEVOX Core の wheel は models/ に置く（Git 管理外）。
cd "$(dirname "$0")/.." || exit 1
exec uv run -q --with ./models/voicevox_core-0.17.1-cp310-abi3-macosx_11_0_arm64.whl python scripts/tts_server.py "$@"
