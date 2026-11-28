#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacSuite Contributors
"""Persistent local dual-engine TTS worker for MacSuite AI Playlist DJ.

Engines:
  - supertonic: Supertone Supertonic-3 (ONNX Runtime, ~99M / ~400MB, CPU-fast,
                presets F1-F5 / M1-M5 + optional Voice Builder JSON style)
  - omnivoice:  OmniVoice 0.6B via mlx-audio (Apple Silicon MLX GPU, instant
                zero-shot voice cloning from user-supplied local WAV sample)

Protocol (JSON-lines):
  - Redirects fd 1 -> fd 2 immediately so third-party library logs (tqdm, HF Hub,
    ONNX, mlx-audio) never corrupt protocol responses written to the saved fd.
  - Exits cleanly on stdin EOF or if parent MacSuite process disappears (getppid).
"""

import argparse
import json
import os
import sys
import threading
import time
import traceback
import wave

# Isolate protocol stdout BEFORE importing any noisy ML/download libraries.
_PROTO_FD = os.dup(1)
os.dup2(2, 1)
sys.stdout = sys.stderr
_PROTO_OUT = os.fdopen(_PROTO_FD, "w", encoding="utf-8", buffering=1)
_PROTO_LOCK = threading.Lock()


def send_reply(payload: dict) -> None:
    line = json.dumps(payload, ensure_ascii=False)
    with _PROTO_LOCK:
        _PROTO_OUT.write(line + "\n")
        _PROTO_OUT.flush()


def start_parent_watchdog(initial_ppid: int) -> None:
    def _watch() -> None:
        while True:
            time.sleep(2.0)
            if os.getppid() != initial_ppid:
                os._exit(0)

    t = threading.Thread(target=_watch, daemon=True)
    t.start()


def write_pcm16_wav(samples, sample_rate: int, output_path: str) -> float:
    import numpy as np

    arr = np.asarray(samples, dtype=np.float32).reshape(-1)
    if arr.size == 0:
        raise RuntimeError("Empty audio output from TTS engine")
    peak = float(np.max(np.abs(arr)))
    if peak > 1.0:
        arr = arr / peak * 0.98
    pcm = np.clip(arr * 32767.0, -32768.0, 32767.0).astype("<i2")

    out_dir = os.path.dirname(os.path.abspath(output_path))
    os.makedirs(out_dir, exist_ok=True)
    tmp_path = f"{output_path}.tmp.{os.getpid()}.{time.time_ns()}"
    try:
        with wave.open(tmp_path, "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(int(sample_rate))
            wf.writeframes(pcm.tobytes())
        os.replace(tmp_path, output_path)
    finally:
        if os.path.exists(tmp_path):
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
    return float(arr.size) / float(sample_rate)


class SupertonicBackend:
    def __init__(self) -> None:
        from supertonic import TTS

        self.tts = TTS(auto_download=True)
        self.style_cache = {}
        self.sample_rate = int(getattr(self.tts, "sample_rate", 44100))

    def _get_style(self, preset: str, custom_style_path: str):
        if custom_style_path and os.path.isfile(custom_style_path):
            st = os.stat(custom_style_path)
            key = ("custom", custom_style_path, st.st_mtime_ns, st.st_size)
            if key not in self.style_cache:
                if len(self.style_cache) > 16:
                    self.style_cache.clear()
                self.style_cache[key] = self.tts.get_voice_style_from_path(custom_style_path)
            return self.style_cache[key]
        name = (preset or "F1").strip().upper()
        if name not in {"F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"}:
            name = "F1"
        key = ("preset", name)
        if key not in self.style_cache:
            self.style_cache[key] = self.tts.get_voice_style(voice_name=name)
        return self.style_cache[key]

    def synthesize(self, req: dict) -> float:
        text = str(req.get("text") or "").strip()
        if not text:
            raise ValueError("Empty text")
        lang = str(req.get("lang") or "ko").strip().lower()
        if lang not in {"ko", "en", "ja", "es", "fr", "de", "pt", "it", "zh", "na"}:
            lang = "ko"
        speed = float(req.get("speed") or 1.05)
        speed = max(0.7, min(1.5, speed))
        steps = int(req.get("steps") or 8)
        steps = max(5, min(12, steps))
        out_path = str(req.get("output_path") or "").strip()
        if not out_path:
            raise ValueError("Missing output_path")

        style = self._get_style(
            str(req.get("preset") or "F1"),
            str(req.get("custom_style_path") or ""),
        )
        wav, duration = self.tts.synthesize(
            text=text,
            voice_style=style,
            lang=lang,
            speed=speed,
            total_steps=steps,
            verbose=False,
        )
        # Prefer Supertonic's native save_audio via atomic temp file when available.
        out_dir = os.path.dirname(os.path.abspath(out_path))
        os.makedirs(out_dir, exist_ok=True)
        tmp_path = f"{out_path}.tmp.{os.getpid()}.{time.time_ns()}.wav"
        try:
            self.tts.save_audio(wav, tmp_path)
            os.replace(tmp_path, out_path)
        finally:
            if os.path.exists(tmp_path):
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass
        try:
            import numpy as np

            arr = np.asarray(duration, dtype=np.float64).reshape(-1)
            if arr.size > 0 and float(arr[0]) > 0:
                return float(arr[0])
        except Exception:
            pass
        return 0.0


class OmniVoiceBackend:
    DEFAULT_MODEL = "mlx-community/OmniVoice-bf16"

    def __init__(self, model_id: str) -> None:
        # Pre-import AutoTokenizer on main thread to avoid transformers lazy import races.
        try:
            from transformers import AutoTokenizer  # noqa: F401
        except Exception:
            pass
        from mlx_audio.tts.utils import load_model

        self.model_id = model_id or self.DEFAULT_MODEL
        self.tts = load_model(self.model_id)
        self.ref_cache = {}
        self.sample_rate = int(getattr(self.tts, "sample_rate", 24000))

    def _ref_tokens(self, ref_audio_path: str, ref_text: str):
        from mlx_audio.tts.models.omnivoice.utils import create_voice_clone_prompt

        st = os.stat(ref_audio_path)
        clean_ref_text = (ref_text or "").strip()
        key = (ref_audio_path, st.st_mtime_ns, st.st_size, clean_ref_text)
        if key not in self.ref_cache:
            if len(self.ref_cache) > 16:
                self.ref_cache.clear()
            self.ref_cache[key] = create_voice_clone_prompt(
                ref_audio_path,
                tokenizer=self.tts.audio_tokenizer,
                ref_text=clean_ref_text or None,
                max_duration_s=30.0,
            )
        return self.ref_cache[key]

    def synthesize(self, req: dict) -> float:
        import numpy as np

        text = str(req.get("text") or "").strip()
        if not text:
            raise ValueError("Empty text")
        lang = str(req.get("lang") or "ko").strip().lower()
        lang_code = "en" if lang.startswith("en") else "ko"
        steps = int(req.get("steps") or 16)
        steps = max(8, min(32, steps))
        out_path = str(req.get("output_path") or "").strip()
        if not out_path:
            raise ValueError("Missing output_path")

        ref_audio = str(req.get("ref_audio_path") or "").strip()
        ref_text = str(req.get("ref_text") or "").strip()

        if ref_audio:
            if not os.path.isfile(ref_audio):
                raise FileNotFoundError(f"Reference audio sample not found: {os.path.basename(ref_audio)}")
            tokens = self._ref_tokens(ref_audio, ref_text)
            results = self.tts.generate(
                text=text,
                ref_tokens=tokens,
                ref_text=ref_text or None,
                lang_code=lang_code,
                num_steps=steps,
            )
        else:
            results = self.tts.generate(
                text=text,
                lang_code=lang_code,
                num_steps=steps,
            )

        chunks = []
        sr = self.sample_rate
        for r in results:
            if getattr(r, "audio", None) is not None:
                chunks.append(np.ravel(np.array(r.audio, dtype=np.float32)))
            r_sr = getattr(r, "sample_rate", None)
            if r_sr:
                sr = int(r_sr)
        if not chunks:
            raise RuntimeError("OmniVoice generated no audio chunks")
        audio = np.concatenate(chunks)
        return write_pcm16_wav(audio, sr, out_path)


def main() -> int:
    parser = argparse.ArgumentParser(description="MacSuite AI DJ dual-engine voice worker")
    parser.add_argument("--engine", choices=["supertonic", "omnivoice"], required=True)
    parser.add_argument("--model", default="")
    args = parser.parse_args()

    start_parent_watchdog(os.getppid())

    try:
        if args.engine == "supertonic":
            backend = SupertonicBackend()
        else:
            backend = OmniVoiceBackend(args.model)
    except Exception as exc:
        send_reply({"ready": False, "engine": args.engine, "error": f"{type(exc).__name__}: {exc}"})
        traceback.print_exc(file=sys.stderr)
        return 1

    send_reply({"ready": True, "engine": args.engine, "sample_rate": backend.sample_rate})

    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        req_id = ""
        try:
            req = json.loads(line)
            if not isinstance(req, dict):
                continue
            req_id = str(req.get("id") or "")
            cmd = str(req.get("cmd") or "")
            if cmd == "quit":
                send_reply({"id": req_id, "ok": True})
                return 0
            if cmd == "ping":
                send_reply({"id": req_id, "ok": True, "engine": args.engine})
                continue
            if cmd == "synthesize":
                dur = backend.synthesize(req)
                send_reply({
                    "id": req_id,
                    "ok": True,
                    "output_path": req.get("output_path"),
                    "duration": round(dur, 2),
                })
                continue
            send_reply({"id": req_id, "ok": False, "error": f"Unknown command: {cmd}"})
        except Exception as exc:
            traceback.print_exc(file=sys.stderr)
            send_reply({"id": req_id, "ok": False, "error": f"{type(exc).__name__}: {exc}"})
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
