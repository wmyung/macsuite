#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacSuite Contributors
"""Persistent local dual-engine TTS worker for MacSuite AI Playlist DJ.

Engines:
  - supertonic: Supertone Supertonic-3 (ONNX Runtime, ~99M / ~400MB, CPU-fast,
                10 base presets F1-F5 / M1-M5 + 20 curated hypersphere-blended
                radio/storytelling styles + standalone JSON export & custom JSON)
  - omnivoice:  OmniVoice 0.6B via mlx-audio (Apple Silicon MLX GPU, instant
                zero-shot voice cloning from user-supplied local WAV sample)

Protocol (JSON-lines):
  - Redirects fd 1 -> fd 2 immediately so third-party library logs (tqdm, HF Hub,
    ONNX, mlx-audio) never corrupt protocol responses written to the saved fd.
  - Exits cleanly on stdin EOF or if parent MacSuite process disappears (getppid).
"""

from __future__ import annotations

import argparse
import errno
import inspect
import json
import math
import os
import re
import stat
import sys
import threading
import time
import traceback
import unicodedata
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
    VALID_BASE_VOICES = frozenset({"F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"})
    PRESET_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")

    def __init__(self) -> None:
        from supertonic import TTS

        self.tts = TTS(auto_download=True)
        self.style_cache = {}
        self.base_ttl = None
        self.base_dp = None
        self.sample_rate = int(getattr(self.tts, "sample_rate", 44100))
        self._synth_params = self._inspect_synth_params()
        self._supported_langs = self._inspect_supported_langs()

    def _inspect_synth_params(self) -> set[str]:
        try:
            return set(inspect.signature(self.tts.synthesize).parameters.keys())
        except Exception:
            return {"text", "voice_style", "lang", "speed", "total_steps", "verbose"}

    def _inspect_supported_langs(self) -> set[str]:
        try:
            from supertonic.config import AVAILABLE_LANGUAGES

            return set(AVAILABLE_LANGUAGES)
        except Exception:
            return {
                "en", "ko", "ja", "fr", "es", "de", "it", "pt", "ru", "el",
                "ar", "hi", "nl", "pl", "sv", "tr", "uk", "vi", "cs", "da",
                "fi", "hu", "id", "ro", "sk", "sl", "bg", "et", "hr", "lt", "lv", "na",
            }

    def _resolve_lang(self, lang: str) -> str:
        code = str(lang or "ko").strip().lower()
        if code in self._supported_langs:
            return code
        return "na" if "na" in self._supported_langs else "en"

    def _sanitize_for_supertonic(self, text: str) -> str:
        """Strips any characters unsupported by Supertonic's unicode_indexer so ONNX never
        receives -1 token IDs or raises IndexError on rare Hanzi/symbols."""
        s = (text or "").strip()
        if not s:
            return ""
        model = getattr(self.tts, "model", None)
        tp = getattr(model, "text_processor", None) if model is not None else None
        validate = getattr(tp, "validate_text", None) if tp is not None else None
        if callable(validate):
            try:
                ok, unsupported = validate(s)
                if not ok and unsupported:
                    bad = set(unsupported)
                    s = "".join(ch for ch in s if ch not in bad)
                    s = re.sub(r"\s+", " ", s).strip()
            except Exception:
                pass
        return s

    def _call_synthesize(
        self,
        text: str,
        style,
        lang: str,
        speed: float,
        steps: int,
        max_chunk_length: int,
        silence_duration: float,
    ):
        kwargs = {
            "text": text,
            "voice_style": style,
            "lang": self._resolve_lang(lang),
            "speed": speed,
            "total_steps": steps,
        }
        if "max_chunk_length" in self._synth_params:
            kwargs["max_chunk_length"] = max_chunk_length
        if "silence_duration" in self._synth_params:
            kwargs["silence_duration"] = silence_duration
        if "verbose" in self._synth_params:
            kwargs["verbose"] = False
        return self.tts.synthesize(**kwargs)

    def _ensure_base_tensors(self) -> None:
        if self.base_ttl is not None and self.base_dp is not None:
            return
        import numpy as np

        style_dir = self.tts.model_dir / "voice_styles"
        ttl_map = {}
        dp_map = {}
        for name in sorted(self.VALID_BASE_VOICES):
            p = style_dir / f"{name}.json"
            if not p.is_file():
                raise FileNotFoundError(f"Supertonic base style missing: {name}.json")
            with open(p, "r", encoding="utf-8") as f:
                raw = json.load(f)
            ttl_map[name] = np.asarray(raw["style_ttl"]["data"], dtype=np.float32)
            dp_map[name] = np.asarray(raw["style_dp"]["data"], dtype=np.float32)
        self.base_ttl = ttl_map
        self.base_dp = dp_map

    @classmethod
    def _normalize_weights(cls, raw_weights) -> dict:
        if not isinstance(raw_weights, dict) or not raw_weights:
            raise ValueError("Style recipe weights must be a non-empty object")
        cleaned = {}
        total = 0.0
        for raw_k, raw_v in raw_weights.items():
            k = str(raw_k).strip().upper()
            if k not in cls.VALID_BASE_VOICES:
                raise ValueError(f"Unknown base voice in style recipe: {k}")
            w = float(raw_v)
            if not math.isfinite(w) or w <= 0.0:
                raise ValueError(f"Invalid weight for {k}: {raw_v}")
            cleaned[k] = cleaned.get(k, 0.0) + w
            total += w
        if total <= 0.0 or not math.isfinite(total):
            raise ValueError("Style recipe total weight must be positive")
        return {k: v / total for k, v in sorted(cleaned.items())}

    @staticmethod
    def _blend_unit_hypersphere(tensors_map: dict, weights: dict):
        import numpy as np

        if len(weights) == 1:
            only_key = next(iter(weights))
            return np.array(tensors_map[only_key], dtype=np.float32, copy=True)
        blended = None
        for key, weight in weights.items():
            term = tensors_map[key].astype(np.float64) * float(weight)
            blended = term if blended is None else (blended + term)
        # Official Supertonic-3 base vectors lie on the per-token unit hypersphere
        # (||v||_2 == 1 along the last axis). Re-project so blends stay on manifold.
        norms = np.linalg.norm(blended, axis=-1, keepdims=True)
        projected = blended / np.maximum(norms, 1e-8)
        return projected.astype(np.float32)

    @staticmethod
    def _normalize_macos_system_prefix(abs_path: str) -> str:
        # On macOS, /var -> /private/var, /tmp -> /private/tmp, /etc -> /private/etc
        # are OS-level root symlinks. Normalize only these system prefixes so user-space
        # symlink ancestors are still rejected strictly via O_NOFOLLOW traversal.
        for prefix, real_prefix in (("/var", "/private/var"), ("/tmp", "/private/tmp"), ("/etc", "/private/etc")):
            if abs_path == prefix or abs_path.startswith(prefix + "/"):
                return real_prefix + abs_path[len(prefix):]
        return abs_path

    @classmethod
    def _open_dir_nofollow(cls, path: str, create_missing: bool = True, dir_mode: int = 0o700) -> int:
        abs_path = cls._normalize_macos_system_prefix(os.path.abspath(path))
        if not abs_path.startswith("/"):
            raise ValueError("Path must be absolute")
        parts = [p for p in abs_path.split("/") if p and p != "."]
        if any(p == ".." for p in parts):
            raise ValueError("Path traversal not allowed")

        open_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
        cur_fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
        try:
            for comp in parts:
                try:
                    next_fd = os.open(comp, open_flags, dir_fd=cur_fd)
                except FileNotFoundError:
                    if not create_missing:
                        raise
                    try:
                        os.mkdir(comp, dir_mode, dir_fd=cur_fd)
                    except FileExistsError:
                        pass
                    next_fd = os.open(comp, open_flags, dir_fd=cur_fd)
                except OSError as exc:
                    if exc.errno in (errno.ELOOP, errno.ENOTDIR):
                        raise ValueError(f"Refusing symlink or non-directory component: {comp}") from exc
                    raise
                os.close(cur_fd)
                cur_fd = next_fd
            return cur_fd
        except Exception:
            os.close(cur_fd)
            raise

    @staticmethod
    def _write_json_in_dir(dir_fd: int, filename: str, payload: dict, mode: int = 0o600, allow_overwrite: bool = False) -> None:
        if not filename or "/" in filename or "\\" in filename or filename in (".", ".."):
            raise ValueError(f"Invalid leaf filename: {filename}")

        try:
            st = os.lstat(filename, dir_fd=dir_fd)
            if stat.S_ISLNK(st.st_mode):
                raise ValueError(f"Refusing to overwrite symlink: {filename}")
            if not allow_overwrite:
                raise FileExistsError(f"Refusing to overwrite existing file: {filename}")
        except FileNotFoundError:
            pass

        tmp_name = f".{filename}.tmp.{os.getpid()}.{time.time_ns()}"
        tmp_created = False
        try:
            fd = os.open(
                tmp_name,
                os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                mode,
                dir_fd=dir_fd,
            )
            tmp_created = True
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(payload, f, ensure_ascii=False)
                f.flush()
                os.fchmod(f.fileno(), mode)
            if allow_overwrite:
                # Re-verify target is not a symlink right before replacing inside pinned dir_fd.
                try:
                    st2 = os.lstat(filename, dir_fd=dir_fd)
                    if stat.S_ISLNK(st2.st_mode):
                        raise ValueError(f"Refusing to overwrite symlink: {filename}")
                except FileNotFoundError:
                    pass
                os.replace(tmp_name, filename, src_dir_fd=dir_fd, dst_dir_fd=dir_fd)
                tmp_created = False
            else:
                # Atomic non-overwriting commit: fails with FileExistsError if filename raced into place.
                os.link(tmp_name, filename, src_dir_fd=dir_fd, dst_dir_fd=dir_fd)
                os.unlink(tmp_name, dir_fd=dir_fd)
                tmp_created = False
        finally:
            if tmp_created:
                try:
                    os.unlink(tmp_name, dir_fd=dir_fd)
                except OSError:
                    pass

    @classmethod
    def _write_json_atomic(cls, path: str, payload: dict, mode: int = 0o600, allow_overwrite: bool = True) -> None:
        abs_path = os.path.abspath(path)
        out_dir = os.path.dirname(abs_path)
        leaf = os.path.basename(abs_path)
        dir_fd = cls._open_dir_nofollow(out_dir, create_missing=True, dir_mode=0o700 if mode == 0o600 else 0o755)
        try:
            cls._write_json_in_dir(dir_fd, leaf, payload, mode=mode, allow_overwrite=allow_overwrite)
        finally:
            os.close(dir_fd)

    def _build_recipe_style(self, recipe: dict):
        self._ensure_base_tensors()
        ttl_w = self._normalize_weights(recipe.get("ttl"))
        dp_w = self._normalize_weights(recipe.get("dp"))
        ttl_arr = self._blend_unit_hypersphere(self.base_ttl, ttl_w)
        dp_arr = self._blend_unit_hypersphere(self.base_dp, dp_w)
        preset_id = str(recipe.get("id") or "custom-blend").strip()
        if not self.PRESET_ID_RE.match(preset_id):
            preset_id = "custom-blend"
        doc = {
            "style_ttl": {
                "dims": [int(x) for x in ttl_arr.shape],
                "data": ttl_arr.tolist(),
                "type": "float32",
            },
            "style_dp": {
                "dims": [int(x) for x in dp_arr.shape],
                "data": dp_arr.tolist(),
                "type": "float32",
            },
            "metadata": {
                "source": "macsuite-voice-style-catalog",
                "preset_id": preset_id,
                "category": str(recipe.get("category") or ""),
                "gender": str(recipe.get("gender") or ""),
                "default_name_ko": str(recipe.get("default_name_ko") or ""),
                "default_name_en": str(recipe.get("default_name_en") or ""),
                "name_ko": str(recipe.get("name_ko") or ""),
                "name_en": str(recipe.get("name_en") or ""),
                "description_ko": str(recipe.get("description_ko") or ""),
                "description_en": str(recipe.get("description_en") or ""),
                "recommended_speed": float(recipe.get("recommended_speed") or 1.05),
                "recipe_ttl": {k: round(v, 4) for k, v in ttl_w.items()},
                "recipe_dp": {k: round(v, 4) for k, v in dp_w.items()},
                "base_model": str(getattr(self.tts, "model_name", "supertonic-3")),
                "base_license": "BigScience Open RAIL-M",
            },
        }
        return doc, ttl_arr, dp_arr, ttl_w, dp_w

    def export_styles(self, req: dict) -> dict:
        out_dir = str(req.get("output_dir") or "").strip()
        if not out_dir:
            raise ValueError("Missing output_dir")
        abs_dir = os.path.abspath(out_dir)
        styles = req.get("styles")
        if not isinstance(styles, list) or not styles:
            raise ValueError("Missing styles list")

        is_private = bool(req.get("private", False))
        allow_overwrite = bool(req.get("allow_overwrite", False))
        file_mode = 0o600 if is_private else 0o644
        dir_mode = 0o700 if is_private else 0o755
        catalog_fp = str(req.get("catalog_fingerprint") or "")

        validated = []
        seen_ids = set()
        for entry in styles:
            if not isinstance(entry, dict):
                continue
            preset_id = str(entry.get("id") or "").strip()
            if not self.PRESET_ID_RE.match(preset_id):
                raise ValueError(f"Invalid preset_id: {preset_id}")
            if preset_id.lower() in seen_ids:
                raise ValueError(f"Duplicate preset_id: {preset_id}")
            seen_ids.add(preset_id.lower())
            validated.append((preset_id, entry))
        if not validated:
            raise ValueError("No valid style entries provided")

        dir_fd = self._open_dir_nofollow(abs_dir, create_missing=True, dir_mode=dir_mode)
        try:
            if is_private:
                try:
                    os.fchmod(dir_fd, 0o700)
                except OSError:
                    pass

            if not allow_overwrite:
                planned_names = [f"{pid}.json" for pid, _ in validated] + ["catalog-index.json"]
                for fname in planned_names:
                    try:
                        os.lstat(fname, dir_fd=dir_fd)
                        raise FileExistsError(f"Refusing to overwrite existing file: {fname}")
                    except FileNotFoundError:
                        pass

            written_files = []
            index_entries = []
            for preset_id, entry in validated:
                doc, _, _, ttl_w, dp_w = self._build_recipe_style(entry)
                filename = f"{preset_id}.json"
                self._write_json_in_dir(dir_fd, filename, doc, mode=file_mode, allow_overwrite=allow_overwrite)
                written_files.append(filename)
                index_entries.append({
                    "id": preset_id,
                    "file": filename,
                    "category": str(entry.get("category") or ""),
                    "gender": str(entry.get("gender") or ""),
                    "default_name_ko": str(entry.get("default_name_ko") or ""),
                    "default_name_en": str(entry.get("default_name_en") or ""),
                    "name_ko": str(entry.get("name_ko") or ""),
                    "name_en": str(entry.get("name_en") or ""),
                    "description_ko": str(entry.get("description_ko") or ""),
                    "description_en": str(entry.get("description_en") or ""),
                    "recommended_speed": float(entry.get("recommended_speed") or 1.05),
                    "recipe_ttl": {k: round(v, 4) for k, v in ttl_w.items()},
                    "recipe_dp": {k: round(v, 4) for k, v in dp_w.items()},
                })

            index_doc = {
                "generator": "MacSuite AI Playlist DJ",
                "base_model": str(getattr(self.tts, "model_name", "supertonic-3")),
                "base_license": "BigScience Open RAIL-M",
                "catalog_fingerprint": catalog_fp,
                "count": len(index_entries),
                "styles": index_entries,
            }
            self._write_json_in_dir(dir_fd, "catalog-index.json", index_doc, mode=file_mode, allow_overwrite=allow_overwrite)
            return {
                "count": len(written_files),
                "files": written_files,
                "output_dir": abs_dir,
            }
        finally:
            os.close(dir_fd)

    def _get_style(self, preset: str, custom_style_path: str, style_recipe, materialize_path: str):
        if custom_style_path and os.path.isfile(custom_style_path):
            st = os.stat(custom_style_path)
            key = ("custom", custom_style_path, st.st_mtime_ns, st.st_size)
            if key not in self.style_cache:
                if len(self.style_cache) > 32:
                    self.style_cache.clear()
                self.style_cache[key] = self.tts.get_voice_style_from_path(custom_style_path)
            return self.style_cache[key]

        if isinstance(style_recipe, dict) and style_recipe.get("ttl") and style_recipe.get("dp"):
            ttl_w = self._normalize_weights(style_recipe.get("ttl"))
            dp_w = self._normalize_weights(style_recipe.get("dp"))
            preset_id = str(style_recipe.get("id") or preset or "blend").strip()
            key = ("recipe", preset_id, tuple(ttl_w.items()), tuple(dp_w.items()))
            if key not in self.style_cache:
                from supertonic.core import Style

                if len(self.style_cache) > 32:
                    self.style_cache.clear()
                doc, ttl_arr, dp_arr, _, _ = self._build_recipe_style(style_recipe)
                if materialize_path:
                    try:
                        self._write_json_atomic(materialize_path, doc, mode=0o600)
                    except Exception:
                        pass
                self.style_cache[key] = Style(ttl_arr, dp_arr)
            elif materialize_path and not os.path.isfile(materialize_path):
                try:
                    doc, _, _, _, _ = self._build_recipe_style(style_recipe)
                    self._write_json_atomic(materialize_path, doc, mode=0o600)
                except Exception:
                    pass
            return self.style_cache[key]

        name = (preset or "F1").strip().upper()
        if name not in self.VALID_BASE_VOICES:
            name = "F1"
        key = ("preset", name)
        if key not in self.style_cache:
            self.style_cache[key] = self.tts.get_voice_style(voice_name=name)
        return self.style_cache[key]

    def synthesize(self, req: dict) -> float:
        import numpy as np

        text = str(req.get("text") or "").strip()
        if not text:
            raise ValueError("Empty text")
        raw_lang = str(req.get("lang") or "ko").strip().lower()
        lang = raw_lang if raw_lang in self._supported_langs or raw_lang == "zh" else "ko"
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
            req.get("style_recipe"),
            str(req.get("materialize_path") or ""),
        )

        segments = split_bilingual_segments(text, default_lang=lang)
        if not segments:
            raise ValueError("Empty text")

        # Single-language fast path:
        # Cap Korean chunk length to 65 chars (instead of Supertonic's 120-char default)
        # so multi-sentence Korean passages (e.g. Star News constellations) never suffer
        # attention/duration collapse or gibberish tails on the 99M ONNX model.
        if len(segments) == 1:
            seg_text, seg_lang = segments[0]
            seg_speed = speed
            seg_steps = steps
            if seg_lang == "en":
                seg_text = normalize_english_tts_text(seg_text)
                seg_steps = max(steps, 10)
                seg_speed = max(0.82, min(1.12, speed * 0.96))
            elif seg_lang != "ko":
                seg_steps = max(steps, 10)
                seg_speed = max(0.82, min(1.08, speed * 0.94))
            seg_text = self._sanitize_for_supertonic(seg_text)
            if not seg_text:
                raise ValueError("Empty text after character sanitization")
            chunk_cap = 65 if seg_lang == "ko" else (80 if seg_lang in {"ja", "zh"} else 150)
            wav, duration = self._call_synthesize(
                text=seg_text,
                style=style,
                lang=seg_lang,
                speed=seg_speed,
                steps=seg_steps,
                max_chunk_length=chunk_cap,
                silence_duration=0.18,
            )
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
                arr = np.asarray(duration, dtype=np.float64).reshape(-1)
                if arr.size > 0 and float(arr[0]) > 0:
                    return float(arr[0])
            except Exception:
                pass
            return 0.0

        # Multilingual code-switched path: synthesize each segment in its native language
        # (`ko`, `en`, `fr`, `es`, `pt`, `it`, `de`, `ja`, `ru`, `el`, ...) using the exact
        # same voice style, trim dead air, and stitch smoothly.
        rendered = []
        sr = self.sample_rate
        prev_ended_sentence = False
        for seg_idx, (seg_text, seg_lang) in enumerate(segments):
            cleaned_seg = normalize_english_tts_text(seg_text) if seg_lang == "en" else seg_text
            cleaned_seg = self._sanitize_for_supertonic(cleaned_seg)
            if not cleaned_seg:
                continue
            if seg_lang == "en":
                seg_steps = max(steps, 10)
                seg_speed = max(0.82, min(1.12, speed * 0.96))
            elif seg_lang != "ko":
                seg_steps = max(steps, 10)
                seg_speed = max(0.82, min(1.08, speed * 0.94))
            else:
                seg_steps = steps
                seg_speed = speed
            chunk_cap = 65 if seg_lang == "ko" else (80 if seg_lang in {"ja", "zh"} else 150)
            wav, _ = self._call_synthesize(
                text=cleaned_seg,
                style=style,
                lang=seg_lang,
                speed=seg_speed,
                steps=seg_steps,
                max_chunk_length=chunk_cap,
                silence_duration=0.16,
            )
            arr = trim_and_fade_audio(wav, sr, lead_ms=22, trail_ms=38, fade_ms=10)
            if arr.size > 0:
                if seg_idx > 0 and rendered:
                    gap_s = 0.12 if prev_ended_sentence else 0.055
                    rendered.append(np.zeros(int(sr * gap_s), dtype=np.float32))
                rendered.append(arr)
                prev_ended_sentence = bool(re.search(r"[.!?。]\s*$", cleaned_seg))

        if not rendered:
            raise RuntimeError("Supertonic generated no audio chunks")
        combined = np.concatenate(rendered)
        return write_pcm16_wav(combined, sr, out_path)


# Latin letters including Latin-1 Supplement, Latin Extended-A/B, and Latin Extended Additional
# so European diacritics (é, è, ê, ü, ö, ä, ñ, ç, ã, õ, ò, ř, ł, ō, ...) stay intact in one phrase.
_LATIN_CHAR = r"A-Za-z\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u024F\u1E00-\u1EFF"
_LATIN_RE = re.compile(rf"[{_LATIN_CHAR}]")
_HANGUL_RE = re.compile(r"[가-힣]")
_KANA_RE = re.compile(r"[\u3040-\u309F\u30A0-\u30FF]")
_CJK_RE = re.compile(r"[\u3400-\u4DBF\u4E00-\u9FFF]")
_CYRILLIC_RE = re.compile(r"[\u0400-\u04FF]")
_GREEK_RE = re.compile(r"[\u0370-\u03FF]")

# Unified foreign-run matcher inside Korean sentences:
# 1) Latin / accented-Latin multi-word phrases
# 2) Japanese Kana (with adjacent Kanji / prolonged sound mark) or CJK Hanzi runs
# 3) Cyrillic runs (Russian/Ukrainian)
# 4) Greek runs
_FOREIGN_RUN_RE = re.compile(
    rf"(?P<latin>(?<![{_LATIN_CHAR}가-힣])"
    rf"[{_LATIN_CHAR}][{_LATIN_CHAR}0-9'’-]*"
    rf"(?:(?:\s+|,\s*|\s*&\s*|\s*-\s*)[{_LATIN_CHAR}0-9][{_LATIN_CHAR}0-9'’.-]*)*"
    rf"(?![{_LATIN_CHAR}]))"
    r"|(?P<cjk>[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF]"
    r"[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFFー々・\s]*)"
    r"|(?P<cyrillic>[\u0400-\u04FF][\u0400-\u04FF\s'-]*)"
    r"|(?P<greek>[\u0370-\u03FF][\u0370-\u03FF\s'-]*)"
)

# Curated Korean FM-radio phonetic forms for famous non-English artists, classical composers,
# Japanese Romaji names, and common European loanwords that English TTS mangles when spoken
# inside Korean radio narration. Longest phrases first; exact word-boundary matched.
_KO_NON_ENGLISH_PHONETIC_MAP: list[tuple[str, str]] = [
    ("Antônio Carlos Jobim", "안토니우 카를루스 조빔"),
    ("Antonio Carlos Jobim", "안토니우 카를루스 조빔"),
    ("Wolfgang Amadeus Mozart", "볼프강 아마데우스 모차르트"),
    ("Ludwig van Beethoven", "루트비히 판 베토벤"),
    ("Pyotr Ilyich Tchaikovsky", "표트르 일리치 차이콥스키"),
    ("Johann Sebastian Bach", "요한 제바스티안 바흐"),
    ("Camille Saint-Saëns", "카미유 생상스"),
    ("Camille Saint-Saens", "카미유 생상스"),
    ("Dmitri Shostakovich", "드미트리 쇼스타코비치"),
    ("Sergei Rachmaninoff", "세르게이 라흐마니노프"),
    ("Sergei Prokofiev", "세르게이 프로코피예프"),
    ("Ryuichi Sakamoto", "류이치 사카모토"),
    ("Tatsuro Yamashita", "야마시타 타츠로"),
    ("Yamashita Tatsuro", "야마시타 타츠로"),
    ("Mariya Takeuchi", "타케우치 마리야"),
    ("Takeuchi Mariya", "타케우치 마리야"),
    ("Yumi Matsutoya", "마츠토야 유미"),
    ("Haruomi Hosono", "호소노 하루오미"),
    ("Kenshi Yonezu", "요네즈 켄시"),
    ("Yonezu Kenshi", "요네즈 켄시"),
    ("Hikaru Utada", "우타다 히카루"),
    ("Utada Hikaru", "우타다 히카루"),
    ("Joe Hisaishi", "히사이시 조"),
    ("Hisaishi Joe", "히사이시 조"),
    ("Fujii Kaze", "후지이 카제"),
    ("Studio Ghibli", "스튜디오 지브리"),
    ("Claude Debussy", "클로드 드뷔시"),
    ("Frédéric Chopin", "프레데리크 쇼팽"),
    ("Frederic Chopin", "프레데리크 쇼팽"),
    ("Maurice Ravel", "모리스 라벨"),
    ("Erik Satie", "에릭 사티"),
    ("Gabriel Fauré", "가브리엘 포레"),
    ("Gabriel Faure", "가브리엘 포레"),
    ("Édith Piaf", "에디트 피아프"),
    ("Edith Piaf", "에디트 피아프"),
    ("Charles Aznavour", "샤를 아즈나부르"),
    ("Serge Gainsbourg", "세르주 갱스부르"),
    ("Franz Schubert", "프란츠 슈베르트"),
    ("Johannes Brahms", "요하네스 브람스"),
    ("Gustav Mahler", "구스타프 말러"),
    ("Robert Schumann", "로베르트 슈만"),
    ("Richard Wagner", "리하르트 바그너"),
    ("Antonín Dvořák", "안토닌 드보르자크"),
    ("Antonin Dvorak", "안토닌 드보르자크"),
    ("Igor Stravinsky", "이고르 스트라빈스키"),
    ("Antonio Vivaldi", "안토니오 비발디"),
    ("Giacomo Puccini", "자코모 푸치니"),
    ("Giuseppe Verdi", "주세페 베르디"),
    ("Luciano Pavarotti", "루치아노 파바로티"),
    ("Andrea Bocelli", "안드레아 보첼리"),
    ("Ludovico Einaudi", "루도비코 에이나우디"),
    ("Ennio Morricone", "엔니오 모리코네"),
    ("Astor Piazzolla", "아스토르 피아졸라"),
    ("João Gilberto", "주앙 지우베르투"),
    ("Joao Gilberto", "주앙 지우베르투"),
    ("Astrud Gilberto", "아스트루드 지우베르투"),
    ("Bossa Nova", "보사노바"),
    ("C'est La Vie", "세 라 비"),
    ("Déjà Vu", "데자뷔"),
    ("Deja Vu", "데자뷔"),
    ("Saint-Saëns", "생상스"),
    ("Saint-Saens", "생상스"),
    ("Shostakovich", "쇼스타코비치"),
    ("Rachmaninoff", "라흐마니노프"),
    ("Tchaikovsky", "차이콥스키"),
    ("Stravinsky", "스트라빈스키"),
    ("Prokofiev", "프로코피예프"),
    ("Sakanaction", "사카낙션"),
    ("Libertango", "리베르탱고"),
    ("Gymnopédie", "짐노페디"),
    ("Gymnopedie", "짐노페디"),
    ("Beethoven", "베토벤"),
    ("Pavarotti", "파바로티"),
    ("Morricone", "모리코네"),
    ("Piazzolla", "피아졸라"),
    ("Yorushika", "요루시카"),
    ("Debussy", "드뷔시"),
    ("Schubert", "슈베르트"),
    ("Schumann", "슈만"),
    ("Hisaishi", "히사이시"),
    ("Sakamoto", "사카모토"),
    ("Vivaldi", "비발디"),
    ("Puccini", "푸치니"),
    ("Bocelli", "보첼리"),
    ("Einaudi", "에이나우디"),
    ("Yoasobi", "요아소비"),
    ("Nujabes", "누자베스"),
    ("Radwimps", "래드윔프스"),
    ("Sérénade", "세레나데"),
    ("Nocturne", "녹턴"),
    ("Chanson", "샹송"),
    ("Rêverie", "레브리"),
    ("Saudade", "사우다지"),
    ("Dvořák", "드보르자크"),
    ("Dvorak", "드보르자크"),
    ("Chopin", "쇼팽"),
    ("Mozart", "모차르트"),
    ("Brahms", "브람스"),
    ("Mahler", "말러"),
    ("Wagner", "바그너"),
    ("Yonezu", "요네즈"),
    ("Aimyon", "아이묭"),
    ("Vaundy", "바운디"),
    ("Ghibli", "지브리"),
    ("Boléro", "볼레로"),
    ("Bolero", "볼레로"),
    ("Flamenco", "플라멩코"),
    ("Ravel", "라벨"),
    ("Satie", "사티"),
    ("Fauré", "포레"),
    ("Verdi", "베르디"),
    ("Jobim", "조빔"),
    ("Bach", "바흐"),
    ("Café", "카페"),
    ("Caffè", "카페"),
]

_KO_NON_ENGLISH_PHONETIC_PATTERNS: list[tuple[re.Pattern, str]] = [
    (
        re.compile(rf"(?<![{_LATIN_CHAR}]){re.escape(src)}(?![{_LATIN_CHAR}])", re.IGNORECASE),
        dst,
    )
    for src, dst in _KO_NON_ENGLISH_PHONETIC_MAP
]

_EN_STOPWORDS = {
    "the", "and", "of", "to", "in", "for", "with", "on", "at", "by", "from", "about",
    "you", "your", "me", "my", "we", "our", "they", "their", "this", "that", "these",
    "it", "is", "are", "was", "were", "be", "been", "have", "has", "had", "will", "would",
    "can", "could", "should", "don't", "can't", "won't", "i'm", "it's", "you're", "we're",
    "love", "night", "day", "blue", "song", "music", "heart", "dream", "time", "world",
    "moon", "sun", "star", "rain", "summer", "winter", "spring", "autumn", "featuring",
    "almost", "someone", "like", "just", "way", "let", "forever", "always", "never",
}

_FR_WORDS = {
    "le", "la", "les", "des", "du", "de", "au", "aux", "en", "et", "un", "une",
    "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "je", "tu", "vous", "nous",
    "vie", "rose", "clair", "lune", "amour", "nuit", "coeur", "cœur", "soleil", "pluie",
    "flore", "paris", "pour", "avec", "sans", "sous", "dans", "sur", "comme", "mais",
    "oui", "non", "merci", "bonjour", "bonsoir", "etoile", "étoile", "automne", "printemps",
    "hiver", "été", "rêve", "chanson", "fleur", "mer", "vent", "ciel", "temps", "toujours",
    "jamais", "rien", "tout", "belle", "beau", "petit", "petite", "grand", "grande", "moi", "toi",
}
_ES_WORDS = {
    "el", "la", "los", "las", "del", "un", "una", "con", "sin", "por", "para", "en", "de", "y",
    "mi", "tu", "su", "te", "me", "nos", "amor", "vida", "noche", "sol", "luna", "cielo",
    "corazón", "corazon", "bésame", "besame", "mucho", "señorita", "senorita", "canción", "cancion",
    "contigo", "despacito", "quizás", "quizas", "siempre", "viva", "bailando", "alma", "beso",
    "feliz", "triste", "todo", "nada", "como", "cuando", "donde", "hola", "gracias", "amigo",
}
_PT_WORDS = {
    "garota", "ipanema", "águas", "aguas", "março", "marco", "coração", "coracao", "saudade",
    "você", "voce", "meu", "minha", "noite", "chega", "felicidade", "brasil", "rio", "janeiro",
    "manhã", "manha", "carnaval", "olhar", "coisa", "mais", "linda", "joão", "antônio",
    "não", "nao", "sim", "muito", "com", "sem", "para", "pelo", "pela", "dos", "das", "uma",
}
_IT_WORDS = {
    "con", "te", "partirò", "partiro", "nessun", "dorma", "nel", "nella", "della", "delle",
    "degli", "gli", "che", "non", "per", "più", "piu", "città", "citta", "amore", "notte",
    "sole", "cuore", "bella", "ciao", "vita", "sogno", "vento", "mare", "tempo", "quattro",
    "stagioni", "primavera", "estate", "autunno", "inverno", "volare", "felicità", "felicita",
    "caro", "mio", "mia", "ti", "amo", "senza", "sempre", "ancora", "stella", "luna", "cielo",
    "dolce", "allegro", "adagio", "andante", "cantabile", "vivace", "grazie",
}
_DE_WORDS = {
    "für", "fur", "elise", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen",
    "und", "mit", "von", "aus", "bei", "nach", "über", "uber", "unter", "ich", "du", "wir",
    "nicht", "liebe", "nacht", "mond", "stern", "lied", "lieder", "ständchen", "standchen",
    "traum", "frühling", "fruhling", "winterreise", "schön", "schon", "glück", "gluck",
    "herz", "welt", "zeit", "meer", "sonne", "regen", "musik", "danke", "bitte", "guten",
}


def normalize_non_english_loanwords_ko(text: str) -> str:
    """Replaces curated non-English classical/world/Japanese-Romaji names and European loanwords
    with natural Korean FM-radio Hangul pronunciation when speaking Korean, leaving genuine
    English artist/song titles untouched."""
    s = (text or "").strip()
    if not s or not _LATIN_RE.search(s):
        return s
    for pat, repl in _KO_NON_ENGLISH_PHONETIC_PATTERNS:
        s = pat.sub(repl, s)
    return re.sub(r"\s+", " ", s).strip()


def detect_latin_phrase_lang(phrase: str) -> str:
    """Classifies a Latin-script phrase into its native TTS language (`en`, `fr`, `es`, `pt`,
    `it`, `de`). Designed for zero false positives on English titles: requires either an
    unambiguous language-specific diacritic or strong non-English cue-word dominance."""
    s = (phrase or "").strip()
    if not s:
        return "en"
    low = s.lower()

    # Fast unambiguous orthographic markers
    if "ß" in low or any(ch in low for ch in ("ä", "ö", "ü")):
        return "de"
    if "ñ" in low or "¿" in low or "¡" in low:
        return "es"
    if "ã" in low or "õ" in low:
        return "pt"
    if "œ" in low or "æ" in low:
        return "fr"

    tokens = re.findall(rf"[{_LATIN_CHAR}']+", low)
    if not tokens:
        return "en"

    en_hits = sum(1 for t in tokens if t in _EN_STOPWORDS)
    scores = {
        "fr": 0,
        "es": 0,
        "pt": 0,
        "it": 0,
        "de": 0,
    }
    if any(ch in low for ch in ("ç", "è", "ê", "ë", "î", "ï", "ô", "û", "ù", "à")):
        scores["fr"] += 2
    if "é" in low:
        scores["fr"] += 1
        scores["es"] += 1
        scores["pt"] += 1
    if any(ch in low for ch in ("ì", "ò")):
        scores["it"] += 2
    if any(ch in low for ch in ("á", "í", "ó", "ú")):
        scores["es"] += 1
        scores["pt"] += 1

    # High-confidence distinctive words get +2; shared Romance function words get +1
    shared_romance = {"la", "de", "en", "con", "por", "para", "un", "una", "mi", "te", "me", "non", "sol", "luna", "amor", "vida", "cielo", "mare", "tempo", "notte", "noche"}
    for t in tokens:
        if t in _FR_WORDS:
            scores["fr"] += 1 if t in shared_romance else 2
        if t in _ES_WORDS:
            scores["es"] += 1 if t in shared_romance else 2
        if t in _PT_WORDS:
            scores["pt"] += 1 if t in shared_romance else 2
        if t in _IT_WORDS:
            scores["it"] += 1 if t in shared_romance else 2
        if t in _DE_WORDS:
            scores["de"] += 2

    best_lang, best_score = max(scores.items(), key=lambda kv: kv[1])
    # Require clear dominance over English stopwords so English songs never misroute.
    if best_score >= 3 and best_score > en_hits * 2:
        return best_lang
    return "en"


def normalize_english_tts_text(text: str) -> str:
    """Normalizes common English music abbreviations and symbols for crisp English TTS."""
    s = (text or "").strip()
    if not s:
        return ""
    replacements = [
        (r"\b(?:feat|ft)\.?\s+", "featuring "),
        (r"\bvs\.?\s+", "versus "),
        (r"\bw/\s*", "with "),
        (r"\bPt\.?\s*([0-9]+|I{1,3}|IV|V)\b", r"Part \1"),
        (r"\bVol\.?\s*([0-9]+|I{1,3}|IV|V)\b", r"Volume \1"),
        (r"\bNo\.?\s*([0-9]+)\b", r"Number \1"),
        (r"\s*&\s*", " and "),
        (r"\bPart\s+II\b", "Part Two"),
        (r"\bPart\s+III\b", "Part Three"),
        (r"\bPart\s+IV\b", "Part Four"),
        (r"\bVolume\s+II\b", "Volume Two"),
        (r"\bVolume\s+III\b", "Volume Three"),
    ]
    for pat, repl in replacements:
        s = re.sub(pat, repl, s, flags=re.IGNORECASE)
    s = re.sub(r"\s+", " ", s).strip()
    return s


def _detect_non_korean_script_lang(text: str) -> str | None:
    if _HANGUL_RE.search(text):
        return None
    has_kana = bool(_KANA_RE.search(text))
    has_cjk = bool(_CJK_RE.search(text))
    has_cyr = bool(_CYRILLIC_RE.search(text))
    has_greek = bool(_GREEK_RE.search(text))
    has_latin = len(_LATIN_RE.findall(text)) >= 2

    # If multiple distinct script families coexist (e.g. "宇多田ヒカル, First Love" or
    # "Чайковский, Swan Lake"), return None so _FOREIGN_RUN_RE splits each script natively.
    families = sum([has_kana or has_cjk, has_cyr, has_greek, has_latin])
    if families != 1:
        return None
    if has_kana:
        return "ja"
    if has_cyr:
        return "ru"
    if has_greek:
        return "el"
    if has_cjk:
        return "zh"
    # For pure Latin sentences with a comma (e.g. "Coldplay, Viva La Vida."), check whether
    # comma-separated clauses belong to different languages (e.g. English artist + Spanish title).
    if "," in text:
        parts = [p.strip() for p in text.split(",") if p.strip()]
        if len(parts) >= 2:
            langs = {detect_latin_phrase_lang(p) for p in parts if len(_LATIN_RE.findall(p)) >= 2}
            if len(langs) > 1:
                return None
    return detect_latin_phrase_lang(text)


def _is_primarily_english(text: str) -> bool:
    return _detect_non_korean_script_lang(text) == "en"


def split_bilingual_segments(text: str, default_lang: str = "ko") -> list[tuple[str, str]]:
    """Splits mixed Korean + foreign-language DJ scripts into clean `(segment, lang)` pairs
    so English, French, Spanish, Portuguese, Italian, German, Japanese, Chinese, Russian,
    and Greek artists/titles are spoken natively (or via Korean FM-radio phonetic forms)
    using the exact same voice style / speaker embedding.
    """
    cleaned = re.sub(r"\s+", " ", (text or "").strip())
    if not cleaned:
        return []
    base = "en" if str(default_lang or "ko").lower().startswith("en") else str(default_lang or "ko").lower()
    if base != "ko":
        if base == "en":
            whole_non_en = _detect_non_korean_script_lang(cleaned)
            if whole_non_en and whole_non_en != "en":
                return [(cleaned, whole_non_en)]
        return [(cleaned, base)]

    # In Korean radio narration, convert curated non-English classical/Japanese-Romaji/loanword
    # names into natural Korean announcer Hangul before script segmentation.
    cleaned = normalize_non_english_loanwords_ko(cleaned)

    has_foreign = bool(
        _LATIN_RE.search(cleaned)
        or _KANA_RE.search(cleaned)
        or _CJK_RE.search(cleaned)
        or _CYRILLIC_RE.search(cleaned)
        or _GREEK_RE.search(cleaned)
    )
    if not has_foreign:
        return [(cleaned, "ko")]
    whole_lang = _detect_non_korean_script_lang(cleaned)
    if whole_lang is not None:
        return [(cleaned, whole_lang)]

    # Split on sentence boundaries so pure foreign sentences (e.g. "Coldplay, Viva La Vida."
    # or "La Vie en Rose.") stay intact as single high-fluency segments.
    raw_sentences = [
        s.strip()
        for s in re.split(r"(?<=[.!?。])\s+", cleaned)
        if s and s.strip()
    ]
    if not raw_sentences:
        raw_sentences = [cleaned]

    segments: list[tuple[str, str]] = []
    for sent in raw_sentences:
        sent_whole = _detect_non_korean_script_lang(sent)
        if sent_whole is not None:
            segments.append((sent, sent_whole))
            continue
        if not (
            _LATIN_RE.search(sent)
            or _KANA_RE.search(sent)
            or _CJK_RE.search(sent)
            or _CYRILLIC_RE.search(sent)
            or _GREEK_RE.search(sent)
        ):
            segments.append((sent, "ko"))
            continue

        # Inside a mixed Korean + foreign sentence, isolate every foreign-script run
        # (accented Latin phrases >= 3 letters, Japanese Kana/Kanji, CJK Hanzi, Cyrillic, Greek).
        cursor = 0
        sent_parts: list[tuple[str, str]] = []
        for match in _FOREIGN_RUN_RE.finditer(sent):
            start, end = match.span()
            raw_run = match.group(0).strip(" ,.-")
            if not raw_run:
                continue

            if match.group("latin") is not None:
                latin_count = len(_LATIN_RE.findall(raw_run))
                if latin_count < 3 and " " not in raw_run:
                    continue
                run_lang = detect_latin_phrase_lang(raw_run)
            elif match.group("cjk") is not None:
                run_lang = "ja" if _KANA_RE.search(raw_run) else "zh"
            elif match.group("cyrillic") is not None:
                run_lang = "ru"
            else:
                run_lang = "el"

            before = sent[cursor:start].strip()
            if before:
                if not _HANGUL_RE.search(before) and not _LATIN_RE.search(before) and _detect_non_korean_script_lang(before) is None and sent_parts:
                    prev_t, prev_l = sent_parts[-1]
                    sent_parts[-1] = (prev_t + before, prev_l)
                else:
                    before_foreign = _detect_non_korean_script_lang(before)
                    sent_parts.append((before, before_foreign if before_foreign else "ko"))

            if match.group("latin") is not None and "," in raw_run:
                sub_clauses = [c.strip() for c in raw_run.split(",") if c.strip()]
                sub_langs = [detect_latin_phrase_lang(c) for c in sub_clauses]
                if len(sub_clauses) >= 2 and len(set(sub_langs)) > 1:
                    for sub_i, (sub_c, sub_l) in enumerate(zip(sub_clauses, sub_langs)):
                        suffix = "," if sub_i < len(sub_clauses) - 1 else ""
                        sent_parts.append((sub_c + suffix, sub_l))
                else:
                    sent_parts.append((raw_run, run_lang))
            else:
                sent_parts.append((raw_run, run_lang))
            cursor = end

        tail = sent[cursor:].strip()
        if tail:
            # Attach trailing bare punctuation to previous segment instead of synthesizing "." alone
            if not _HANGUL_RE.search(tail) and _detect_non_korean_script_lang(tail) is None and not _LATIN_RE.search(tail) and sent_parts:
                prev_t, prev_l = sent_parts[-1]
                sent_parts[-1] = (prev_t + tail, prev_l)
            else:
                tail_foreign = _detect_non_korean_script_lang(tail)
                sent_parts.append((tail, tail_foreign if tail_foreign else "ko"))

        if not sent_parts:
            segments.append((sent, "ko"))
        else:
            # Guard against toxic 1-2 syllable orphan Korean particles/copulas ("의", "예요.")
            # between/after foreign phrases — synthesizing a standalone 1-2 char Korean chunk
            # forces neural/diffusion TTS to fill leftover frames with nonsensical tail babbling.
            cleaned_parts: list[tuple[str, str]] = []
            idx_p = 0
            while idx_p < len(sent_parts):
                p_text, p_lang = sent_parts[idx_p]
                if p_lang == "ko":
                    hangul_only = "".join(_HANGUL_RE.findall(p_text))
                    prev_is_foreign = bool(cleaned_parts and cleaned_parts[-1][1] != "ko")
                    next_is_foreign = (idx_p + 1 < len(sent_parts) and sent_parts[idx_p + 1][1] != "ko")
                    if prev_is_foreign and next_is_foreign and hangul_only in {"의", "과", "와", "및"}:
                        prev_t, prev_l = cleaned_parts[-1]
                        next_t, next_l = sent_parts[idx_p + 1]
                        if prev_l == next_l:
                            cleaned_parts[-1] = (f"{prev_t.rstrip(' ,.')}, {next_t}", prev_l)
                            idx_p += 2
                        else:
                            # Different foreign languages: drop the bare 1-char Korean connector
                            # so each foreign segment speaks cleanly in its own native language.
                            idx_p += 1
                        continue
                    if prev_is_foreign and idx_p == len(sent_parts) - 1 and hangul_only in {"예요", "에요", "야", "요", "이"}:
                        prev_t, prev_l = cleaned_parts[-1]
                        end_punct = "." if re.search(r"[.!?。]\s*$", p_text) else ""
                        if end_punct and not re.search(r"[.!?。]\s*$", prev_t):
                            cleaned_parts[-1] = (prev_t + end_punct, prev_l)
                        idx_p += 1
                        continue
                cleaned_parts.append((p_text, p_lang))
                idx_p += 1
            segments.extend(cleaned_parts)

    # Coalesce adjacent segments with identical language
    merged: list[tuple[str, str]] = []
    for seg_text, seg_lang in segments:
        seg_clean = seg_text.strip()
        if not seg_clean:
            continue
        if merged and merged[-1][1] == seg_lang:
            merged[-1] = (f"{merged[-1][0]} {seg_clean}", seg_lang)
        else:
            merged.append((seg_clean, seg_lang))
    return merged


def _omnivoice_char_weight(ch: str) -> float:
    code = ord(ch)
    if (65 <= code <= 90) or (97 <= code <= 122) or (0x00C0 <= code <= 0x024F) or (0x1E00 <= code <= 0x1EFF):
        return 1.0
    if (0x0400 <= code <= 0x04FF) or (0x0370 <= code <= 0x03FF):
        return 1.05
    if ch.isspace():
        return 0.18
    if (0xAC00 <= code <= 0xD7A3) or (0x1100 <= code <= 0x11FF) or (0x3130 <= code <= 0x318F):
        # Tightly calibrated for natural Korean radio speech (~7.8-8.5 syllables/sec at 1.0x),
        # preventing OmniVoice NAR masked-diffusion from having spare tail frames that get
        # filled with nonsensical babbling/gibberish after the sentence ends.
        return 1.68
    if (0x4E00 <= code <= 0x9FFF) or (0x3400 <= code <= 0x4DBF):
        return 2.4
    if 0x3040 <= code <= 0x30FF:
        return 1.9
    cat = unicodedata.category(ch)
    if cat.startswith("M"):
        return 0.0
    if cat.startswith("N"):
        return 2.6
    if cat.startswith("P") or cat.startswith("S"):
        return 0.45
    return 1.0


def _omnivoice_text_weight(text: str) -> float:
    return sum(_omnivoice_char_weight(ch) for ch in text)


def split_omnivoice_chunks(text: str, lang_code: str = "ko") -> list[str]:
    """Splits multi-sentence DJ scripts into concise sentence-level chunks for OmniVoice.

    mlx-audio's OmniVoice generate() does not implement official OmniVoice's chunking;
    sending 3-4 sentences in a single NAR diffusion pass magnifies duration drift and
    causes trailing repetition/mumbling.
    """
    cleaned = re.sub(r"\s+", " ", (text or "").strip())
    if not cleaned:
        return []

    lc = str(lang_code or "ko").lower()
    is_cjk_or_ko = lc.startswith(("ko", "ja", "zh"))
    max_chars = 52 if is_cjk_or_ko else 125
    min_chars = 14 if is_cjk_or_ko else 18

    # First split on sentence-ending punctuation (keeping punctuation attached).
    raw_sentences = [
        s.strip()
        for s in re.split(r"(?<=[.!?。])\s+", cleaned)
        if s and s.strip()
    ]
    if not raw_sentences:
        raw_sentences = [cleaned]

    # Break any overly long single sentence on commas/clauses or whitespace.
    pieces: list[str] = []
    for sent in raw_sentences:
        if len(sent) <= max_chars:
            pieces.append(sent)
            continue
        clauses = [c.strip() for c in re.split(r"(?<=[,;:、])\s*", sent) if c and c.strip()]
        buf = ""
        for clause in clauses:
            if not buf:
                buf = clause
            elif len(buf) + 1 + len(clause) <= max_chars:
                buf = f"{buf} {clause}"
            else:
                pieces.append(buf)
                buf = clause
        if buf:
            if len(buf) <= max_chars:
                pieces.append(buf)
            else:
                # Hard wrap on whitespace as last resort
                wbuf = ""
                for word in buf.split(" "):
                    if not wbuf:
                        wbuf = word
                    elif len(wbuf) + 1 + len(word) <= max_chars:
                        wbuf = f"{wbuf} {word}"
                    else:
                        pieces.append(wbuf)
                        wbuf = word
                if wbuf:
                    pieces.append(wbuf)

    # Merge tiny fragments (< min_chars) with an adjacent chunk to avoid OmniVoice's
    # documented <1.5s ultra-short instability.
    merged: list[str] = []
    for piece in pieces:
        if not merged:
            merged.append(piece)
            continue
        if len(piece) < min_chars and len(merged[-1]) + 1 + len(piece) <= int(max_chars * 1.25):
            merged[-1] = f"{merged[-1]} {piece}"
        elif len(merged[-1]) < min_chars and len(merged[-1]) + 1 + len(piece) <= int(max_chars * 1.25):
            merged[-1] = f"{merged[-1]} {piece}"
        else:
            merged.append(piece)
    return merged


def estimate_omnivoice_duration_s(
    text: str,
    lang_code: str = "ko",
    speed: float = 1.0,
    ref_text: str = "",
    ref_duration_s: float = 0.0,
) -> float:
    """Computes a tight, natural target duration in seconds for OmniVoice NAR decoding."""
    clamped_speed = max(0.75, min(1.35, float(speed or 1.0)))
    target_weight = _omnivoice_text_weight(text)
    if target_weight <= 0.0:
        return 0.75

    lc = str(lang_code or "ko").lower()
    if lc.startswith("ko"):
        base_weight_per_sec = 15.6
    elif lc.startswith(("ja", "zh")):
        base_weight_per_sec = 13.8
    else:
        base_weight_per_sec = 14.4

    clean_ref = (ref_text or "").strip()
    if len(clean_ref) >= 6 and ref_duration_s >= 1.2:
        ref_weight = _omnivoice_text_weight(clean_ref)
        if ref_weight > 0.0:
            measured_wps = ref_weight / float(ref_duration_s)
            # Keep speaker calibration floor tight (>= 14.0) so silent pauses in a cloned
            # reference recording cannot over-allocate duration and cause NAR tail babbling.
            base_weight_per_sec = max(14.0, min(20.5, measured_wps))

    raw_s = (target_weight / base_weight_per_sec) / clamped_speed
    # Minimal natural decay room (+0.10s) and proportional short-phrase floor (0.65s instead of 1.2s)
    # so short phrases or song titles never leave spare masked diffusion tokens at the end.
    est_s = raw_s + 0.10
    return round(max(0.65, min(11.0, est_s)), 3)


def trim_omnivoice_tail_hallucination(samples, sample_rate: int):
    """Conservatively trims a short, disconnected NAR hallucination tail that resumes only
    after >= 600ms of near-total dead silence in the final 28% of a >= 2.6s chunk, leaving
    normal dramatic pauses or ellipses untouched."""
    import numpy as np

    arr = np.asarray(samples, dtype=np.float32).reshape(-1)
    if arr.size == 0 or sample_rate <= 0:
        return arr
    dur_s = arr.size / float(sample_rate)
    if dur_s < 2.6:
        return arr

    frame = max(1, int(sample_rate * 0.010))  # 10ms frames
    n_frames = arr.size // frame
    if n_frames < 260:
        return arr
    reshaped = arr[: n_frames * frame].reshape(n_frames, frame)
    rms = np.sqrt(np.mean(reshaped * reshaped, axis=1))
    peak_rms = float(np.max(rms)) if rms.size > 0 else 0.0
    if peak_rms < 0.015:
        return arr

    # Require near-total dead silence (~ -36 dB below peak) for >= 600ms in the final 28%
    # AND only trim when the post-gap tail is brief (<= 1.1s), characteristic of stray
    # leftover masked-diffusion frames rather than genuine continuing speech.
    sil_thresh = max(0.0035, peak_rms * 0.015)
    min_gap_frames = 60  # 600ms dead silence
    max_tail_frames = 110  # <= 1.1s stray tail
    search_start = int(n_frames * 0.72)

    silent = rms <= sil_thresh
    run_len = 0
    for idx in range(search_start, n_frames):
        if silent[idx]:
            run_len += 1
        else:
            if run_len >= min_gap_frames:
                remaining_frames = n_frames - idx
                if remaining_frames <= max_tail_frames:
                    cut_frame = idx - run_len + 6  # keep 60ms natural reverb tail
                    cut_sample = min(arr.size, max(frame, cut_frame * frame))
                    return arr[:cut_sample].copy()
            run_len = 0
    return arr


def trim_and_fade_audio(samples, sample_rate: int, lead_ms: int = 40, trail_ms: int = 75, fade_ms: int = 16):
    import numpy as np

    arr = np.asarray(samples, dtype=np.float32).reshape(-1)
    if arr.size == 0 or sample_rate <= 0:
        return arr

    # Remove dead leading/trailing near-silence (< -46 dBFS RMS) in 10ms frames.
    frame = max(1, int(sample_rate * 0.010))
    n_frames = arr.size // frame
    if n_frames >= 4:
        reshaped = arr[: n_frames * frame].reshape(n_frames, frame)
        rms = np.sqrt(np.mean(reshaped * reshaped, axis=1))
        thresh = 0.005  # ~ -46 dBFS
        active = np.flatnonzero(rms > thresh)
        if active.size > 0:
            start_sample = max(0, int(active[0]) * frame - int(sample_rate * lead_ms / 1000.0))
            end_sample = min(arr.size, (int(active[-1]) + 1) * frame + int(sample_rate * trail_ms / 1000.0))
            if end_sample > start_sample:
                arr = arr[start_sample:end_sample].copy()

    fade_n = min(int(sample_rate * fade_ms / 1000.0), arr.size // 4)
    if fade_n > 1:
        ramp = np.linspace(0.0, 1.0, fade_n, dtype=np.float32)
        arr[:fade_n] *= ramp
        arr[-fade_n:] *= ramp[::-1]
    return arr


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
        self._generate_params = self._inspect_generate_params()

    def _inspect_generate_params(self) -> set[str]:
        try:
            sig = inspect.signature(self.tts.generate)
            return set(sig.parameters.keys())
        except Exception:
            return {"text", "ref_tokens", "ref_text", "lang_code", "num_steps", "duration_s"}

    def _ref_tokens(self, ref_audio_path: str, ref_text: str):
        from mlx_audio.tts.models.omnivoice.utils import create_voice_clone_prompt

        st = os.stat(ref_audio_path)
        clean_ref_text = (ref_text or "").strip()
        # Official OmniVoice recommends 3-10s reference clips; keep shorter cap when
        # no transcript is provided so unaligned prefix tokens do not cause tail drift.
        max_dur = 9.5 if clean_ref_text else 6.5
        key = (ref_audio_path, st.st_mtime_ns, st.st_size, clean_ref_text, max_dur)
        if key not in self.ref_cache:
            if len(self.ref_cache) > 16:
                self.ref_cache.clear()
            tokens = create_voice_clone_prompt(
                ref_audio_path,
                tokenizer=self.tts.audio_tokenizer,
                ref_text=clean_ref_text or None,
                max_duration_s=max_dur,
            )
            tokens_per_sec = float(self.sample_rate) / 960.0
            try:
                tok_len = int(tokens.shape[0])
                max_tokens = int(max_dur * tokens_per_sec)
                # mlx-audio's _trim_long_audio skips trimming clips <= 20s; enforce hard cap here
                # so long untrimmed reference prompts never bloat context or skew duration scaling.
                if max_tokens > 0 and tok_len > max_tokens:
                    tokens = tokens[:max_tokens]
                    tok_len = int(tokens.shape[0])
            except Exception:
                tok_len = 0
            ref_dur_s = float(tok_len) / tokens_per_sec if tokens_per_sec > 0 else 0.0
            self.ref_cache[key] = (tokens, ref_dur_s)
        return self.ref_cache[key]

    def _generate_chunk(
        self,
        chunk_text: str,
        lang_code: str,
        steps: int,
        duration_s: float,
        ref_tokens=None,
        ref_text: str = "",
    ):
        import numpy as np

        kwargs = {"text": chunk_text}
        if "lang_code" in self._generate_params:
            kwargs["lang_code"] = lang_code
        elif "language" in self._generate_params:
            kwargs["language"] = lang_code

        if "num_steps" in self._generate_params:
            kwargs["num_steps"] = steps
        elif "num_step" in self._generate_params:
            kwargs["num_step"] = steps

        if "duration_s" in self._generate_params:
            kwargs["duration_s"] = duration_s
        elif "duration" in self._generate_params:
            kwargs["duration"] = duration_s

        if ref_tokens is not None:
            kwargs["ref_tokens"] = ref_tokens
            if "ref_text" in self._generate_params:
                kwargs["ref_text"] = ref_text or None

        results = self.tts.generate(**kwargs)
        parts = []
        sr = self.sample_rate
        for r in results:
            if getattr(r, "audio", None) is not None:
                parts.append(np.ravel(np.array(r.audio, dtype=np.float32)))
            r_sr = getattr(r, "sample_rate", None)
            if r_sr:
                sr = int(r_sr)
        if not parts:
            raise RuntimeError("OmniVoice generated no audio chunks")
        raw_audio = np.concatenate(parts)
        cleaned_audio = trim_omnivoice_tail_hallucination(raw_audio, sr)
        return trim_and_fade_audio(cleaned_audio, sr), sr

    def synthesize(self, req: dict) -> float:
        import numpy as np

        text = str(req.get("text") or "").strip()
        if not text:
            raise ValueError("Empty text")
        lang = str(req.get("lang") or "ko").strip().lower()
        allowed_ov_langs = {"ko", "en", "ja", "zh", "fr", "es", "de", "it", "pt", "ru", "el"}
        lang_code = lang if lang in allowed_ov_langs else ("en" if lang.startswith("en") else "ko")
        speed = float(req.get("speed") or 1.0)
        speed = max(0.75, min(1.35, speed))
        steps = int(req.get("steps") or 28)
        steps = max(16, min(32, steps))
        out_path = str(req.get("output_path") or "").strip()
        if not out_path:
            raise ValueError("Missing output_path")

        ref_audio = str(req.get("ref_audio_path") or "").strip()
        ref_text = str(req.get("ref_text") or "").strip()
        ref_tokens = None
        ref_duration_s = 0.0

        if ref_audio:
            if not os.path.isfile(ref_audio):
                raise FileNotFoundError(f"Reference audio sample not found: {os.path.basename(ref_audio)}")
            ref_tokens, ref_duration_s = self._ref_tokens(ref_audio, ref_text)

        bilingual_segments = split_bilingual_segments(text, default_lang=lang_code)
        chunk_specs: list[tuple[str, str]] = []
        for seg_text, seg_lang in bilingual_segments:
            norm_seg = normalize_english_tts_text(seg_text) if seg_lang == "en" else seg_text
            for sub in split_omnivoice_chunks(norm_seg, lang_code=seg_lang):
                if sub:
                    chunk_specs.append((sub, seg_lang))
        if not chunk_specs:
            raise ValueError("Empty text")

        rendered_segments = []
        sr = self.sample_rate
        prev_lang = None
        for idx, (chunk, chunk_lang) in enumerate(chunk_specs):
            if chunk_lang == "en":
                chunk_speed = max(0.78, min(1.12, speed * 0.96))
                chunk_steps = max(steps, 30)
            elif chunk_lang != "ko":
                chunk_speed = max(0.78, min(1.08, speed * 0.94))
                chunk_steps = max(steps, 30)
            else:
                chunk_speed = speed
                chunk_steps = steps
            est_dur = estimate_omnivoice_duration_s(
                chunk,
                lang_code=chunk_lang,
                speed=chunk_speed,
                ref_text=ref_text,
                ref_duration_s=ref_duration_s,
            )
            seg_audio, sr = self._generate_chunk(
                chunk_text=chunk,
                lang_code=chunk_lang,
                steps=chunk_steps,
                duration_s=est_dur,
                ref_tokens=ref_tokens,
                ref_text=ref_text,
            )
            if seg_audio.size > 0:
                if idx > 0 and rendered_segments:
                    pause_s = 0.075 if (prev_lang is not None and prev_lang != chunk_lang) else 0.14
                    pause = np.zeros(int(sr * pause_s), dtype=np.float32)
                    rendered_segments.append(pause)
                rendered_segments.append(seg_audio)
                prev_lang = chunk_lang

        if not rendered_segments:
            raise RuntimeError("OmniVoice generated no audio chunks")
        audio = np.concatenate(rendered_segments)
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
            if cmd == "export_styles":
                if not hasattr(backend, "export_styles"):
                    send_reply({"id": req_id, "ok": False, "error": "export_styles is only supported by Supertonic"})
                    continue
                res = backend.export_styles(req)
                send_reply({"id": req_id, "ok": True, **res})
                continue
            send_reply({"id": req_id, "ok": False, "error": f"Unknown command: {cmd}"})
        except Exception as exc:
            traceback.print_exc(file=sys.stderr)
            send_reply({"id": req_id, "ok": False, "error": f"{type(exc).__name__}: {exc}"})
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
