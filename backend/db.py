"""Database layer: psycopg connection, table creation, retry until Postgres is ready."""
import os
import time

import psycopg
from psycopg.rows import dict_row


def _conninfo():
    return (
        f"host={os.getenv('DB_HOST', 'localhost')} "
        f"port={os.getenv('DB_PORT', '5432')} "
        f"dbname={os.getenv('DB_NAME', 'tasks')} "
        f"user={os.getenv('DB_USER', 'postgres')} "
        f"password={os.getenv('DB_PASSWORD', '')}"
    )


def get_conn():
    return psycopg.connect(_conninfo(), row_factory=dict_row, connect_timeout=3)


initialized = False  # True once the tasks table exists


def init_db(delay=2, max_delay=15):
    """K8s does not guarantee start order, so retry (forever) until Postgres accepts connections."""
    global initialized
    attempt = 0
    while True:
        attempt += 1
        try:
            with get_conn() as conn:
                conn.execute(
                    "CREATE TABLE IF NOT EXISTS tasks ("
                    "id SERIAL PRIMARY KEY, "
                    "title TEXT NOT NULL, "
                    "done BOOLEAN NOT NULL DEFAULT FALSE)"
                )
                # Schema migration that keeps existing rows (data lives on the PVC).
                conn.execute(
                    "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS "
                    "priority TEXT NOT NULL DEFAULT 'medium'"
                )
            initialized = True
            return True
        except psycopg.OperationalError as e:
            print(f"DB not ready (attempt {attempt}): {e}", flush=True)
            time.sleep(delay)
            delay = min(delay * 1.5, max_delay)  # backoff, capped, never gives up


def db_ok():
    if not initialized:
        return False
    try:
        with get_conn() as conn:
            conn.execute("SELECT 1")
        return True
    except Exception:
        return False


COLUMNS = "id, title, done, priority"


def list_tasks():
    with get_conn() as conn:
        return conn.execute(f"SELECT {COLUMNS} FROM tasks ORDER BY id").fetchall()


def add_task(title, priority="medium"):
    with get_conn() as conn:
        return conn.execute(
            f"INSERT INTO tasks (title, priority) VALUES (%s, %s) RETURNING {COLUMNS}",
            (title, priority),
        ).fetchone()


def toggle_task(task_id):
    with get_conn() as conn:
        return conn.execute(
            f"UPDATE tasks SET done = NOT done WHERE id = %s RETURNING {COLUMNS}",
            (task_id,),
        ).fetchone()


def update_task(task_id, title=None, priority=None):
    with get_conn() as conn:
        return conn.execute(
            "UPDATE tasks SET title = COALESCE(%s, title), priority = COALESCE(%s, priority) "
            f"WHERE id = %s RETURNING {COLUMNS}",
            (title, priority, task_id),
        ).fetchone()


def delete_task(task_id):
    with get_conn() as conn:
        cur = conn.execute("DELETE FROM tasks WHERE id = %s", (task_id,))
        return cur.rowcount > 0


def clear_completed():
    with get_conn() as conn:
        return conn.execute("DELETE FROM tasks WHERE done").rowcount
