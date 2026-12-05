"""Database module for Ship Date Engine API."""
import json
import sqlite3
import time
from contextlib import closing
from typing import Any, Dict, Optional

from .config import Config


def get_connection():
    return sqlite3.connect(str(Config.DB_PATH))


def init_db():
    with closing(get_connection()) as conn, conn:
        conn.execute(
            """CREATE TABLE IF NOT EXISTS uploads (
            id INTEGER PRIMARY KEY,
            filename TEXT,
            filepath TEXT,
            metadata TEXT,
            created_at INTEGER DEFAULT (strftime('%s','now'))
            )"""
        )
        conn.execute(
            """CREATE TABLE IF NOT EXISTS lookups (
            shipping_id TEXT PRIMARY KEY,
            result TEXT,
            created_at INTEGER DEFAULT (strftime('%s','now'))
            )"""
        )


def save_upload(filename: str, filepath: str, metadata: Optional[Dict[str, Any]] = None) -> bool:
    try:
        with closing(get_connection()) as conn, conn:
            conn.execute(
                "INSERT INTO uploads (filename, filepath, metadata) VALUES (?, ?, ?)",
                (filename, filepath, json.dumps(metadata) if metadata is not None else None),
            )
        return True
    except sqlite3.Error:
        return False


def get_cached_lookup(shipping_id: str) -> Any:
    """Return the parsed cached result for *shipping_id*, or None if absent."""
    try:
        with closing(get_connection()) as conn:
            row = conn.execute(
                "SELECT result FROM lookups WHERE shipping_id=?", (shipping_id,)
            ).fetchone()
    except sqlite3.Error:
        return None
    if row is None:
        return None
    try:
        return json.loads(row[0])
    except (TypeError, ValueError):
        return None


def get_all_lookups() -> Dict[str, Any]:
    """Return all cached lookups as {shipping_id: parsed_result}."""
    try:
        with closing(get_connection()) as conn:
            rows = conn.execute("SELECT shipping_id, result FROM lookups").fetchall()
    except sqlite3.Error:
        return {}
    results: Dict[str, Any] = {}
    for shipping_id, result in rows:
        try:
            results[shipping_id] = json.loads(result)
        except (TypeError, ValueError):
            continue
    return results


def save_lookup(shipping_id: str, result: Any) -> bool:
    try:
        with closing(get_connection()) as conn, conn:
            conn.execute(
                "INSERT OR REPLACE INTO lookups (shipping_id, result) VALUES (?, ?)",
                (shipping_id, json.dumps(result)),
            )
        return True
    except sqlite3.Error:
        return False


def cleanup_old_lookups(days: int) -> int:
    cutoff = int(time.time() - (days * 24 * 3600))
    try:
        with closing(get_connection()) as conn, conn:
            return conn.execute("DELETE FROM lookups WHERE created_at < ?", (cutoff,)).rowcount or 0
    except sqlite3.Error:
        return 0


init_db()
