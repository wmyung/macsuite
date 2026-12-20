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
            req.get("style_recipe"),
            str(req.get("materialize_path") or ""),
        )

        segments = split_bilingual_segments(text, default_lang=lang)
        if not segments:
            raise ValueError("Empty text")

        # Single-language fast path (pure Korean or pure English)
        if len(segments) == 1:
            seg_text, seg_lang = segments[0]
            seg_speed = speed
            seg_steps = steps
            if seg_lang == "en":
                seg_text = normalize_english_tts_text(seg_text)
                seg_steps = max(steps, 10)
                seg_speed = max(0.82, min(1.12, speed * 0.96))
            wav, duration = self.tts.synthesize(
                text=seg_text,
                voice_style=style,
                lang=seg_lang,
                speed=seg_speed,
                total_steps=seg_steps,
                verbose=False,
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

        # Bilingual code-switched path: synthesize each Korean/English segment in its native
        # language mode using the exact same voice style, trim dead air, and stitch smoothly.
        rendered = []
        sr = self.sample_rate
        prev_ended_sentence = False
        for seg_idx, (seg_text, seg_lang) in enumerate(segments):
            cleaned_seg = normalize_english_tts_text(seg_text) if seg_lang == "en" else seg_text
            if not cleaned_seg:
                continue
            seg_steps = max(steps, 10) if seg_lang == "en" else steps
            seg_speed = max(0.82, min(1.12, speed * 0.96)) if seg_lang == "en" else speed
            wav, _ = self.tts.synthesize(
                text=cleaned_seg,
                voice_style=style,
                lang=seg_lang,
                speed=seg_speed,
                total_steps=seg_steps,
                verbose=False,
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


_EN_PHRASE_RE = re.compile(
    r"(?<![A-Za-z가-힣])"
    r"([A-Za-z][A-Za-z0-9'’-]*(?:(?:\s+|,\s*|\s*&\s*|\s*-\s*)[A-Za-z0-9][A-Za-z0-9'’.-]*)*)"
    r"(?![A-Za-z])"
)
_HANGUL_RE = re.compile(r"[가-힣]")
_LATIN_RE = re.compile(r"[A-Za-z]")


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


def _is_primarily_english(text: str) -> bool:
    latin = len(_LATIN_RE.findall(text))
    hangul = len(_HANGUL_RE.findall(text))
    return latin >= 2 and hangul == 0


def split_bilingual_segments(text: str, default_lang: str = "ko") -> list[tuple[str, str]]:
    """Splits mixed Korean+English DJ scripts into clean (segment, lang) pairs so English
    artist names, song titles, and phrases are synthesized in native `en` mode using the
    exact same voice style / speaker embedding.
    """
    cleaned = re.sub(r"\s+", " ", (text or "").strip())
    if not cleaned:
        return []
    base = "en" if str(default_lang or "ko").lower().startswith("en") else str(default_lang or "ko").lower()
    if base != "ko":
        return [(cleaned, base)]
    if not _LATIN_RE.search(cleaned):
        return [(cleaned, "ko")]
    if _is_primarily_english(cleaned):
        return [(cleaned, "en")]

    # First split on sentence boundaries so pure English sentences (e.g. "Coldplay, Viva La Vida.")
    # stay intact as single high-fluency English segments.
    raw_sentences = [
        s.strip()
        for s in re.split(r"(?<=[.!?。])\s+", cleaned)
        if s and s.strip()
    ]
    if not raw_sentences:
        raw_sentences = [cleaned]

    segments: list[tuple[str, str]] = []
    for sent in raw_sentences:
        if _is_primarily_english(sent):
            segments.append((sent, "en"))
            continue
        if not _LATIN_RE.search(sent):
            segments.append((sent, "ko"))
            continue

        # Inside a mixed Korean+English sentence, isolate every English word/phrase
        # (>= 3 Latin letters or multi-word English phrase) so English names/titles are ALWAYS
        # synthesized in native English mode, even when followed by a Korean particle (e.g. "Coldplay의", "Radiohead는").
        cursor = 0
        sent_parts: list[tuple[str, str]] = []
        for match in _EN_PHRASE_RE.finditer(sent):
            start, end = match.span(1)
            phrase = match.group(1).strip(" ,.-")
            latin_count = len(_LATIN_RE.findall(phrase))
            # Skip single-letter initials or 2-letter short codes unless multi-word
            if latin_count < 3 and " " not in phrase:
                continue

            before = sent[cursor:start].strip()
            if before:
                if _HANGUL_RE.search(before) or len(_LATIN_RE.findall(before)) < 2:
                    sent_parts.append((before, "ko"))
                else:
                    sent_parts.append((before, "en"))
            sent_parts.append((phrase, "en"))
            cursor = end

        tail = sent[cursor:].strip()
        if tail:
            # Attach trailing bare punctuation to previous segment instead of synthesizing "." alone
            if not _HANGUL_RE.search(tail) and not _LATIN_RE.search(tail) and sent_parts:
                prev_t, prev_l = sent_parts[-1]
                sent_parts[-1] = (prev_t + tail, prev_l)
            else:
                sent_parts.append((tail, "en" if _is_primarily_english(tail) else "ko"))

        if not sent_parts:
            segments.append((sent, "ko"))
        else:
            segments.extend(sent_parts)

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
    if (65 <= code <= 90) or (97 <= code <= 122):
        return 1.0
    if ch.isspace():
        return 0.18
    if (0xAC00 <= code <= 0xD7A3) or (0x1100 <= code <= 0x11FF) or (0x3130 <= code <= 0x318F):
        # Calibrated for natural Korean radio speech (~6.5-7.2 syllables/sec at 1.0x),
        # avoiding mlx-audio's oversized 2.5 * 1.15 (= 2.875) duration allocation that
        # forces NAR masked-diffusion frames to repeat phrases and mumble at the tail.
        return 1.95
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

    is_ko = str(lang_code or "ko").lower().startswith("ko")
    max_chars = 68 if is_ko else 135
    min_chars = 10 if is_ko else 18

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
        clauses = [c.strip() for c in re.split(r"(?<=[,;:])\s+", sent) if c and c.strip()]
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
        return 1.2

    is_ko = str(lang_code or "ko").lower().startswith("ko")
    base_weight_per_sec = 14.8 if is_ko else 14.1

    clean_ref = (ref_text or "").strip()
    if len(clean_ref) >= 4 and ref_duration_s >= 1.0:
        ref_weight = _omnivoice_text_weight(clean_ref)
        if ref_weight > 0.0:
            measured_wps = ref_weight / float(ref_duration_s)
            # Clamp speaker calibration to sane conversational bounds so silent pauses
            # in reference audio cannot inflate or crush target duration.
            base_weight_per_sec = max(11.5, min(19.5, measured_wps))

    raw_s = (target_weight / base_weight_per_sec) / clamped_speed
    # Small natural tail room (~0.20s) without mlx-audio's 1.15x multiplicative bloat.
    est_s = raw_s + 0.20
    return round(max(1.2, min(14.0, est_s)), 3)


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
        max_dur = 10.0 if clean_ref_text else 8.0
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
        return trim_and_fade_audio(raw_audio, sr), sr

    def synthesize(self, req: dict) -> float:
        import numpy as np

        text = str(req.get("text") or "").strip()
        if not text:
            raise ValueError("Empty text")
        lang = str(req.get("lang") or "ko").strip().lower()
        lang_code = "en" if lang.startswith("en") else "ko"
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
            chunk_speed = max(0.78, min(1.12, speed * 0.96)) if chunk_lang == "en" else speed
            chunk_steps = max(steps, 30) if chunk_lang == "en" else steps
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
