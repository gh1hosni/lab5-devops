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


def list_tasks():
    with get_conn() as conn:
        return conn.execute("SELECT id, title, done FROM tasks ORDER BY id").fetchall()


def add_task(title):
    with get_conn() as conn:
        return conn.execute(
            "INSERT INTO tasks (title) VALUES (%s) RETURNING id, title, done", (title,)
        ).fetchone()


def toggle_task(task_id):
    with get_conn() as conn:
        return conn.execute(
            "UPDATE tasks SET done = NOT done WHERE id = %s RETURNING id, title, done",
            (task_id,),
        ).fetchone()


def delete_task(task_id):
    with get_conn() as conn:
        cur = conn.execute("DELETE FROM tasks WHERE id = %s", (task_id,))
        return cur.rowcount > 0
