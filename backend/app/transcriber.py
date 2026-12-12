import subprocess
import tempfile
import wave
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from faster_whisper import WhisperModel

_model: Optional[WhisperModel] = None


def get_whisper_model() -> WhisperModel:
    """Türkçe doğruluğu yüksek small Whisper modelini tek seferliğine belleğe yükler."""
    global _model
    if _model is None:
        _model = WhisperModel("small", device="cpu", compute_type="int8")
    return _model


def extract_audio_wav(source_path: Path, output_wav: Path) -> bool:
    """Videodan veya HLS listesinden 16kHz mono 16-bit PCM WAV ses çıkarır."""
    cmd = [
        "ffmpeg", "-y", "-i", str(source_path),
        "-vn", "-ac", "1", "-ar", "16000", "-acodec", "pcm_s16le", "-f", "wav",
        str(output_wav),
    ]
    try:
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return output_wav.exists() and output_wav.stat().st_size > 1024
    except Exception:
        return False


def load_wav_as_float32(wav_path: Path) -> np.ndarray:
    """WAV dosyasını PyAV kullanmadan doğrudan Whisper'ın beklediği float32 dizisine okur."""
    with wave.open(str(wav_path), "rb") as wf:
        frames = wf.readframes(wf.getnframes())
    return np.frombuffer(frames, dtype=np.int16).astype(np.float32) / 32768.0


def build_chapter_title(text: str) -> str:
    """Konuşma bloğunun ilk birkaç kelimesinden temiz bir bölüm başlığı üretir."""
    cleaned = " ".join(text.strip().split())
    if not cleaned:
        return "Konuşma Bölümü"

    words = cleaned.split(" ")
    short = " ".join(words[:5]).rstrip(".,;:!?")
    if len(words) > 5:
        short += "..."
    return short[0].upper() + short[1:] if len(short) > 1 else short.upper()


def format_vtt_time(seconds: float) -> str:
    """Saniye değerini WebVTT standardına (HH:MM:SS.mmm) çevirir."""
    ms_total = max(0, int(round(seconds * 1000)))
    hours = ms_total // 3_600_000
    minutes = (ms_total % 3_600_000) // 60_000
    secs = (ms_total % 60_000) // 1000
    ms = ms_total % 1000
    return f"{hours:02d}:{minutes:02d}:{secs:02d}.{ms:03d}"


def parse_vtt_time(timestamp: str) -> float:
    """WebVTT zaman damgasını saniye cinsine çevirir."""
    parts = timestamp.strip().split(":")
    if len(parts) == 3:
        h, m, s = parts
        return int(h) * 3600 + int(m) * 60 + float(s)
    if len(parts) == 2:
        m, s = parts
        return int(m) * 60 + float(s)
    return 0.0


def write_vtt_file(cues: List[Dict[str, Any]], vtt_path: Path) -> None:
    """Altyazı satırlarını standart .vtt dosyası olarak diske yazar."""
    lines = ["WEBVTT", ""]
    for cue in cues:
        start = format_vtt_time(cue["start_seconds"])
        end = format_vtt_time(cue["end_seconds"])
        lines.append(f"{start} --> {end}")
        lines.append(cue["text"])
        lines.append("")
    vtt_path.write_text("\n".join(lines), encoding="utf-8")


def read_vtt_cues(vtt_path: Path) -> List[Dict[str, Any]]:
    """Kaydedilmiş .vtt dosyasını iOS oynatıcının okuyacağı JSON altyazı listesine çevirir."""
    if not vtt_path.exists():
        return []

    content = vtt_path.read_text(encoding="utf-8")
    blocks = content.strip().split("\n\n")
    cues: List[Dict[str, Any]] = []
    cue_id = 1

    for block in blocks:
        lines = [line.strip() for line in block.splitlines() if line.strip()]
        if not lines or lines[0].upper().startswith("WEBVTT"):
            continue

        time_idx = next((i for i, line in enumerate(lines) if "-->" in line), None)
        if time_idx is None:
            continue

        start_str, end_str = lines[time_idx].split("-->", 1)
        text = " ".join(lines[time_idx + 1:]).strip()
        if not text:
            continue

        cues.append(
            {
                "id": cue_id,
                "start_seconds": round(parse_vtt_time(start_str), 2),
                "end_seconds": round(parse_vtt_time(end_str), 2),
                "text": text,
            }
        )
        cue_id += 1

    return cues


def transcribe_video_audio(
    source_path: Path,
    language: Optional[str] = "tr",
) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    """Tek analizde hem bölüm listesini hem cümle bazlı altyazı satırlarını üretir."""
    with tempfile.TemporaryDirectory() as tmp_dir:
        wav_path = Path(tmp_dir) / "audio.wav"
        if not extract_audio_wav(source_path, wav_path):
            return [], []

        audio = load_wav_as_float32(wav_path)
        if audio.size == 0:
            return [], []

        model = get_whisper_model()
        segments, _info = model.transcribe(
            audio,
            language=language,
            beam_size=2,
            condition_on_previous_text=False,
        )

        chapters: List[Dict[str, Any]] = []
        cues: List[Dict[str, Any]] = []
        group_start: Optional[float] = None
        group_texts: List[str] = []

        for seg in segments:
            text = " ".join((seg.text or "").strip().split())
            if not text:
                continue

            start_sec = round(float(seg.start), 2)
            end_sec = round(max(float(seg.end), start_sec + 0.5), 2)
            cues.append(
                {
                    "id": len(cues) + 1,
                    "start_seconds": start_sec,
                    "end_seconds": end_sec,
                    "text": text,
                }
            )

            if group_start is None:
                group_start = float(seg.start)
                group_texts = [text]
                continue

            combined_len = sum(len(t) for t in group_texts) + len(text)
            elapsed = float(seg.end) - group_start

            if elapsed >= 15.0 or combined_len >= 150:
                summary = " ".join(group_texts)
                chapters.append(
                    {
                        "title": build_chapter_title(summary),
                        "summary": summary,
                        "timestamp_seconds": round(group_start, 1),
                    }
                )
                group_start = float(seg.start)
                group_texts = [text]
            else:
                group_texts.append(text)

        if group_start is not None and group_texts:
            summary = " ".join(group_texts)
            chapters.append(
                {
                    "title": build_chapter_title(summary),
                    "summary": summary,
                    "timestamp_seconds": round(group_start, 1),
                }
            )

        return chapters, cues