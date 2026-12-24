"""Verify speech synthesis -> PCM -> streaming recognition without speaker/mic."""

import base64
import io
import json
import re
import subprocess
import sys
import time
import wave
from pathlib import Path

import numpy as np

project = Path(__file__).resolve().parents[1]
models = Path.home() / "Library/Application Support/Swoop/models"
binary = (
    Path(sys.argv[1]).resolve()
    if len(sys.argv) > 1
    else project / ".build/release/VoiceWorker"
)
proc = subprocess.Popen(
    [project / "Tools/confined", binary, models],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
)


def call(**data):
    proc.stdin.write(json.dumps(data).encode() + b"\n")
    proc.stdin.flush()
    while True:
        line = proc.stdout.readline()
        if not line:
            raise RuntimeError(f"Speech process stopped: {proc.poll()}")
        if line.startswith(b"{"):
            break
    response = json.loads(line)
    if "error" in response:
        raise RuntimeError(response["error"])
    return response


def normalize(text):
    return re.sub("[^a-z ]", "", text.lower()).strip()


try:
    init = time.monotonic()
    assert call(op="warm")["text"] == "ready"
    assert call(op="warmOutput")["text"] == "ready"
    print(f"Warm voice models: {time.monotonic() - init:.3f}s", flush=True)
    endpoints = 0
    voices = []
    for phrase in [
        "My name is Swoop.",
        "Open Finder.",
        "Scroll down.",
        "Show me the next page.",
        "Scroll down then move the window to the right.",
        # The "then"/"than" fixture is checked against the real Swift router by --check.
    ]:
        start = time.monotonic()
        data = base64.b64decode(call(op="speak", text=phrase)["audio"])
        with wave.open(io.BytesIO(data)) as f:
            rate = f.getframerate()
            assert rate == 24000 and f.getsampwidth() == 2 and f.getnchannels() == 1
            audio = (
                np.frombuffer(f.readframes(f.getnframes()), dtype="<i2").astype("<f4")
                / 32768
            )
        assert np.max(np.abs(audio)) > 0.02
        spoken = time.monotonic()
        call(op="begin", who=True)
        partial = False
        ended = False
        with_silence = np.pad(audio, (0, rate * 2))
        for offset in range(0, len(with_silence), 3840):
            raw = with_silence[offset : offset + 3840].tobytes()
            part = call(op="chunk", samples=base64.b64encode(raw).decode(), rate=rate)
            partial |= bool(part.get("text"))
            if part.get("ended") and part.get("text"):
                ended = True
                endpoints += 1
                break
        found = call(op="voice")
        if found.get("seconds", 0) >= 0.8:
            voice = np.array(found["voice"])
            assert voice.shape == (192,)
            voices.append(voice / np.linalg.norm(voice))
        heard = call(op="finish")["text"]
        print(
            f"{phrase!r} -> {heard!r}, audio={len(audio) / rate:.2f}s TTS={spoken - start:.3f}s ASR={time.monotonic() - spoken:.3f}s partial={partial} endpoint={ended}",
            flush=True,
        )
        assert normalize(heard) == normalize(phrase), heard
    assert endpoints >= 1, "No speech endpoints detected"
    alike = [float(a @ b) for i, a in enumerate(voices) for b in voices[:i]]
    print(f"The same voice in {len(voices)} sentences: {min(alike):.2f} or more alike")
    assert len(voices) >= 3 and min(alike) > 0.35, "Voices aren't told apart"
finally:
    proc.stdin.close()
    proc.wait(timeout=15)
