import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

BASE_DIR = Path(__file__).resolve().parent.parent
DB_PATH = BASE_DIR / "streamlens.db"


def get_connection() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    return conn


def init_db() -> None:
    with get_connection() as conn:
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS videos (
                video_id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                stream_path TEXT NOT NULL,
                thumbnail_path TEXT,
                created_at TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'ready',
                error_message TEXT
            )
            """
        )

        columns = {
            row["name"]
            for row in conn.execute("PRAGMA table_info(videos)").fetchall()
        }
        if "status" not in columns:
            conn.execute(
                "ALTER TABLE videos ADD COLUMN status TEXT NOT NULL DEFAULT 'ready'"
            )
        if "error_message" not in columns:
            conn.execute("ALTER TABLE videos ADD COLUMN error_message TEXT")

        conn.execute(
            """
            UPDATE videos
            SET status = 'failed',
                error_message = 'Sunucu yeniden başlatıldığı için işlem yarım kaldı.'
            WHERE status = 'processing'
            """
        )

        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS telemetry (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                video_id TEXT NOT NULL,
                startup_time_seconds REAL NOT NULL,
                indicated_bitrate_kbps REAL NOT NULL,
                observed_bitrate_kbps REAL NOT NULL,
                stall_count INTEGER NOT NULL,
                created_at TEXT NOT NULL
            )
            """
        )

        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS chapters (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                video_id TEXT NOT NULL,
                title TEXT NOT NULL,
                summary TEXT NOT NULL,
                timestamp_seconds REAL NOT NULL
            )
            """
        )


def insert_video(
    video_id: str,
    title: str,
    stream_path: str,
    thumbnail_path: Optional[str],
    status: str = "ready",
    error_message: Optional[str] = None,
) -> Dict[str, Any]:
    created_at = datetime.now(timezone.utc).isoformat()
    with get_connection() as conn:
        conn.execute(
            """
            INSERT OR REPLACE INTO videos (
                video_id, title, stream_path, thumbnail_path, created_at, status, error_message
            )
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            (video_id, title, stream_path, thumbnail_path, created_at, status, error_message),
        )
    return {
        "video_id": video_id,
        "title": title,
        "stream_path": stream_path,
        "thumbnail_path": thumbnail_path,
        "created_at": created_at,
        "status": status,
        "error_message": error_message,
    }


def update_video_status(
    video_id: str,
    status: str,
    thumbnail_path: Optional[str] = None,
    error_message: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    with get_connection() as conn:
        if thumbnail_path is not None:
            cursor = conn.execute(
                """
                UPDATE videos
                SET status = ?, thumbnail_path = ?, error_message = ?
                WHERE video_id = ?
                """,
                (status, thumbnail_path, error_message, video_id),
            )
        else:
            cursor = conn.execute(
                """
                UPDATE videos
                SET status = ?, error_message = ?
                WHERE video_id = ?
                """,
                (status, error_message, video_id),
            )
        if cursor.rowcount == 0:
            return None
    return get_video(video_id)


def get_all_videos() -> List[Dict[str, Any]]:
    with get_connection() as conn:
        rows = conn.execute(
            """
            SELECT video_id, title, stream_path, thumbnail_path, created_at, status, error_message
            FROM videos
            ORDER BY created_at DESC
            """
        ).fetchall()
    return [dict(row) for row in rows]


def get_video(video_id: str) -> Optional[Dict[str, Any]]:
    with get_connection() as conn:
        row = conn.execute(
            """
            SELECT video_id, title, stream_path, thumbnail_path, created_at, status, error_message
            FROM videos
            WHERE video_id = ?
            """,
            (video_id,),
        ).fetchone()
    return dict(row) if row else None


def update_video_title(video_id: str, new_title: str) -> Optional[Dict[str, Any]]:
    with get_connection() as conn:
        cursor = conn.execute(
            "UPDATE videos SET title = ? WHERE video_id = ?",
            (new_title, video_id),
        )
        if cursor.rowcount == 0:
            return None
    return get_video(video_id)


def delete_video_record(video_id: str) -> bool:
    with get_connection() as conn:
        cursor = conn.execute("DELETE FROM videos WHERE video_id = ?", (video_id,))
        conn.execute("DELETE FROM telemetry WHERE video_id = ?", (video_id,))
        conn.execute("DELETE FROM chapters WHERE video_id = ?", (video_id,))
        return cursor.rowcount > 0


def replace_video_chapters(video_id: str, chapters: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    with get_connection() as conn:
        conn.execute("DELETE FROM chapters WHERE video_id = ?", (video_id,))
        for ch in chapters:
            conn.execute(
                """
                INSERT INTO chapters (video_id, title, summary, timestamp_seconds)
                VALUES (?, ?, ?, ?)
                """,
                (
                    video_id,
                    ch["title"],
                    ch["summary"],
                    float(ch["timestamp_seconds"]),
                ),
            )
    return get_video_chapters(video_id)


def get_video_chapters(video_id: str) -> List[Dict[str, Any]]:
    with get_connection() as conn:
        rows = conn.execute(
            """
            SELECT id, video_id, title, summary, timestamp_seconds
            FROM chapters
            WHERE video_id = ?
            ORDER BY timestamp_seconds ASC
            """,
            (video_id,),
        ).fetchall()
    return [dict(row) for row in rows]


def insert_telemetry(
    video_id: str,
    startup_time_seconds: float,
    indicated_bitrate_kbps: float,
    observed_bitrate_kbps: float,
    stall_count: int,
) -> Dict[str, Any]:
    created_at = datetime.now(timezone.utc).isoformat()
    with get_connection() as conn:
        conn.execute(
            """
            INSERT INTO telemetry (
                video_id, startup_time_seconds, indicated_bitrate_kbps,
                observed_bitrate_kbps, stall_count, created_at
            )
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            (
                video_id,
                startup_time_seconds,
                indicated_bitrate_kbps,
                observed_bitrate_kbps,
                stall_count,
                created_at,
            ),
        )
    return {
        "video_id": video_id,
        "startup_time_seconds": startup_time_seconds,
        "indicated_bitrate_kbps": indicated_bitrate_kbps,
        "observed_bitrate_kbps": observed_bitrate_kbps,
        "stall_count": stall_count,
        "created_at": created_at,
    }


def get_all_telemetry() -> List[Dict[str, Any]]:
    with get_connection() as conn:
        rows = conn.execute(
            """
            SELECT video_id, startup_time_seconds, indicated_bitrate_kbps,
                   observed_bitrate_kbps, stall_count, created_at
            FROM telemetry
            ORDER BY id DESC
            """
        ).fetchall()
    return [dict(row) for row in rows]