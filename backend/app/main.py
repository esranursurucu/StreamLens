import shutil
import subprocess
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Optional

from fastapi import BackgroundTasks, FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from app.database import (
    delete_video_record,
    get_all_telemetry,
    get_all_videos,
    get_video,
    get_video_chapters,
    init_db,
    insert_telemetry,
    insert_video,
    replace_video_chapters,
    update_video_status,
    update_video_title,
)
from app.transcriber import read_vtt_cues, transcribe_video_audio, write_vtt_file

BASE_DIR = Path(__file__).resolve().parent.parent
MEDIA_DIR = BASE_DIR / "media"
UPLOAD_DIR = MEDIA_DIR / "uploads"
HLS_DIR = MEDIA_DIR / "hls"
THUMB_DIR = MEDIA_DIR / "thumbnails"
SUBTITLE_DIR = MEDIA_DIR / "subtitles"

for directory in (UPLOAD_DIR, HLS_DIR, THUMB_DIR, SUBTITLE_DIR):
    directory.mkdir(parents=True, exist_ok=True)


def has_audio_stream(source_path: Path) -> bool:
    """Videoda ses kanalı olup olmadığını ffprobe ile kontrol eder."""
    try:
        result = subprocess.run(
            [
                "ffprobe", "-v", "error",
                "-select_streams", "a",
                "-show_entries", "stream=index",
                "-of", "csv=p=0",
                str(source_path),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        return bool(result.stdout.strip())
    except Exception:
        return False


def transcode_to_abr_hls(raw_path: Path, video_hls_dir: Path) -> None:
    """Videoyu 360p (800k) ve 720p (2800k) olarak iki kaliteye çevirip master.m3u8 üretir."""
    audio_exists = has_audio_stream(raw_path)

    filter_complex = (
        "[0:v]split=2[v1][v2];"
        "[v1]scale=640:640:force_original_aspect_ratio=decrease,"
        "scale=trunc(iw/2)*2:trunc(ih/2)*2[v360];"
        "[v2]scale=1280:1280:force_original_aspect_ratio=decrease,"
        "scale=trunc(iw/2)*2:trunc(ih/2)*2[v720]"
    )

    cmd = [
        "ffmpeg", "-y", "-i", str(raw_path),
        "-filter_complex", filter_complex,
    ]

    if audio_exists:
        cmd += [
            "-map", "[v360]", "-map", "0:a:0",
            "-map", "[v720]", "-map", "0:a:0",
        ]
    else:
        cmd += [
            "-map", "[v360]",
            "-map", "[v720]",
        ]

    cmd += [
        "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p",
        "-g", "48", "-keyint_min", "48", "-sc_threshold", "0",
        "-b:v:0", "800k", "-maxrate:v:0", "856k", "-bufsize:v:0", "1200k",
        "-b:v:1", "2800k", "-maxrate:v:1", "2996k", "-bufsize:v:1", "4200k",
    ]

    if audio_exists:
        cmd += [
            "-c:a", "aac", "-b:a:0", "96k", "-b:a:1", "128k", "-ac", "2",
        ]

    var_stream_map = (
        "v:0,a:0,name:360p v:1,a:1,name:720p"
        if audio_exists
        else "v:0,name:360p v:1,name:720p"
    )

    cmd += [
        "-f", "hls",
        "-hls_time", "4",
        "-hls_playlist_type", "vod",
        "-hls_flags", "independent_segments",
        "-hls_segment_filename", str(video_hls_dir / "v%v_seg_%03d.ts"),
        "-master_pl_name", "master.m3u8",
        "-var_stream_map", var_stream_map,
        str(video_hls_dir / "v%v.m3u8"),
    ]

    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)


def generate_thumbnail(source_path: Path, thumb_path: Path) -> bool:
    """Videonun 1. saniyesinden (kısaysa ilk karesinden) 480px genişlikte JPG kapak üretir."""
    commands = [
        [
            "ffmpeg", "-y", "-ss", "00:00:01", "-i", str(source_path),
            "-vframes", "1", "-vf", "scale=480:-1", "-q:v", "3", str(thumb_path),
        ],
        [
            "ffmpeg", "-y", "-i", str(source_path),
            "-vframes", "1", "-vf", "scale=480:-1", "-q:v", "3", str(thumb_path),
        ],
    ]
    for cmd in commands:
        try:
            subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if thumb_path.exists() and thumb_path.stat().st_size > 0:
                return True
        except Exception:
            continue
    return False


def process_video_in_background(
    video_id: str,
    raw_path: Path,
    video_hls_dir: Path,
    thumb_file: Path,
) -> None:
    """FFmpeg ABR dönüşümünü ve Türkçe Whisper (bölüm + WebVTT) analizini arka planda yürütür."""
    vtt_file = SUBTITLE_DIR / f"{video_id}.vtt"
    try:
        video_hls_dir.mkdir(parents=True, exist_ok=True)
        transcode_to_abr_hls(raw_path, video_hls_dir)

        if get_video(video_id) is None:
            shutil.rmtree(video_hls_dir, ignore_errors=True)
            thumb_file.unlink(missing_ok=True)
            vtt_file.unlink(missing_ok=True)
            return

        if has_audio_stream(raw_path):
            try:
                chapters, cues = transcribe_video_audio(raw_path, language="tr")
                if get_video(video_id) is not None:
                    if chapters:
                        replace_video_chapters(video_id, chapters)
                    if cues:
                        write_vtt_file(cues, vtt_file)
            except Exception as whisper_exc:
                print(f"[Whisper Uyarı] {video_id} analiz edilemedi: {whisper_exc}")

        thumb_path: Optional[str] = None
        if thumb_file.exists() or generate_thumbnail(raw_path, thumb_file):
            thumb_path = f"/thumbnails/{video_id}.jpg"

        update_video_status(
            video_id=video_id,
            status="ready",
            thumbnail_path=thumb_path,
            error_message=None,
        )
    except subprocess.CalledProcessError as exc:
        shutil.rmtree(video_hls_dir, ignore_errors=True)
        detail = exc.stderr.decode(errors="ignore").strip()[-200:] or "FFmpeg dönüştürme hatası"
        update_video_status(video_id=video_id, status="failed", error_message=detail)
    except Exception as exc:
        shutil.rmtree(video_hls_dir, ignore_errors=True)
        update_video_status(video_id=video_id, status="failed", error_message=str(exc)[:200])
    finally:
        raw_path.unlink(missing_ok=True)


def sync_existing_hls_videos() -> None:
    """Önceden oluşturulmuş media/hls klasörlerini ilk açılışta SQLite'a aktarır."""
    for folder in sorted(HLS_DIR.iterdir()):
        if not folder.is_dir():
            continue

        master_playlist = folder / "master.m3u8"
        legacy_playlist = folder / "index.m3u8"

        if master_playlist.exists():
            playlist = master_playlist
            stream_path = f"/hls/{folder.name}/master.m3u8"
        elif legacy_playlist.exists():
            playlist = legacy_playlist
            stream_path = f"/hls/{folder.name}/index.m3u8"
        else:
            continue

        video_id = folder.name
        if get_video(video_id) is not None:
            continue

        first_segment = next(folder.glob("*.ts"), playlist)
        thumb_file = THUMB_DIR / f"{video_id}.jpg"
        has_thumb = thumb_file.exists() or generate_thumbnail(first_segment, thumb_file)
        thumb_path = f"/thumbnails/{video_id}.jpg" if has_thumb else None

        insert_video(
            video_id=video_id,
            title=f"Yayın {video_id}",
            stream_path=stream_path,
            thumbnail_path=thumb_path,
            status="ready",
        )


@asynccontextmanager
async def lifespan(_app: FastAPI):
    init_db()
    sync_existing_hls_videos()
    yield


app = FastAPI(title="StreamLens API", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.mount("/hls", StaticFiles(directory=str(HLS_DIR)), name="hls")
app.mount("/thumbnails", StaticFiles(directory=str(THUMB_DIR)), name="thumbnails")
app.mount("/subtitles", StaticFiles(directory=str(SUBTITLE_DIR)), name="subtitles")


class QoEReport(BaseModel):
    video_id: str
    startup_time_seconds: float
    indicated_bitrate_kbps: float
    observed_bitrate_kbps: float
    stall_count: int


class VideoRenameRequest(BaseModel):
    title: str


@app.get("/")
def health_check():
    return {"status": "running", "service": "StreamLens API"}


@app.get("/api/videos")
def list_videos():
    return get_all_videos()


@app.get("/api/videos/{video_id}/chapters")
def list_video_chapters(video_id: str):
    if get_video(video_id) is None:
        raise HTTPException(status_code=404, detail="Video bulunamadı.")
    return get_video_chapters(video_id)


@app.get("/api/videos/{video_id}/subtitles")
def list_video_subtitles(video_id: str):
    if get_video(video_id) is None:
        raise HTTPException(status_code=404, detail="Video bulunamadı.")
    return read_vtt_cues(SUBTITLE_DIR / f"{video_id}.vtt")


@app.post("/api/videos/{video_id}/transcribe")
def transcribe_existing_video(video_id: str, language: Optional[str] = "tr"):
    video = get_video(video_id)
    if video is None:
        raise HTTPException(status_code=404, detail="Video bulunamadı.")

    video_dir = HLS_DIR / video_id
    playlist = video_dir / "master.m3u8"
    if not playlist.exists():
        playlist = video_dir / "index.m3u8"
    if not playlist.exists():
        raise HTTPException(status_code=404, detail="Video akış dosyası bulunamadı.")

    try:
        chapters, cues = transcribe_video_audio(playlist, language=language)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Whisper analiz hatası: {exc}")

    vtt_file = SUBTITLE_DIR / f"{video_id}.vtt"
    if cues:
        write_vtt_file(cues, vtt_file)
    else:
        vtt_file.unlink(missing_ok=True)

    return replace_video_chapters(video_id, chapters)


@app.post("/api/videos/upload", status_code=202)
def upload_and_queue(
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    title: Optional[str] = Form(None),
):
    video_id = uuid.uuid4().hex[:8]
    original_name = file.filename or f"video_{video_id}.mp4"
    extension = Path(original_name).suffix or ".mp4"

    raw_path = UPLOAD_DIR / f"{video_id}{extension}"
    video_hls_dir = HLS_DIR / video_id
    thumb_file = THUMB_DIR / f"{video_id}.jpg"

    with raw_path.open("wb") as buffer:
        shutil.copyfileobj(file.file, buffer)

    has_thumb = generate_thumbnail(raw_path, thumb_file)
    clean_title = (title or "").strip() or Path(original_name).stem

    record = insert_video(
        video_id=video_id,
        title=clean_title,
        stream_path=f"/hls/{video_id}/master.m3u8",
        thumbnail_path=f"/thumbnails/{video_id}.jpg" if has_thumb else None,
        status="processing",
    )

    background_tasks.add_task(
        process_video_in_background,
        video_id,
        raw_path,
        video_hls_dir,
        thumb_file,
    )
    return record


@app.patch("/api/videos/{video_id}")
def rename_video(video_id: str, payload: VideoRenameRequest):
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(status_code=400, detail="Başlık boş olamaz.")

    updated = update_video_title(video_id, clean_title)
    if not updated:
        raise HTTPException(status_code=404, detail="Video bulunamadı.")
    return updated


@app.delete("/api/videos/{video_id}")
def delete_video(video_id: str):
    deleted = delete_video_record(video_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="Video bulunamadı.")

    shutil.rmtree(HLS_DIR / video_id, ignore_errors=True)
    (THUMB_DIR / f"{video_id}.jpg").unlink(missing_ok=True)
    (SUBTITLE_DIR / f"{video_id}.vtt").unlink(missing_ok=True)
    for raw_file in UPLOAD_DIR.glob(f"{video_id}.*"):
        raw_file.unlink(missing_ok=True)
    return {"status": "deleted", "video_id": video_id}


@app.post("/api/telemetry")
def receive_telemetry(report: QoEReport):
    return insert_telemetry(
        video_id=report.video_id,
        startup_time_seconds=report.startup_time_seconds,
        indicated_bitrate_kbps=report.indicated_bitrate_kbps,
        observed_bitrate_kbps=report.observed_bitrate_kbps,
        stall_count=report.stall_count,
    )


@app.get("/api/telemetry")
def list_telemetry():
    return get_all_telemetry()