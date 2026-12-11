import os
import threading

from flask import Flask, jsonify, request

import db

VERSION = os.getenv("APP_VERSION", "v11")
PRIORITIES = ("low", "medium", "high")


def create_app():
    app = Flask(__name__)

    @app.get("/api/live")
    def live():
        # Liveness probe: process is up. Deliberately does NOT touch the DB.
        return jsonify(status="alive")

    @app.get("/api/health")
    def health():
        # Readiness probe: only healthy once the DB is reachable.
        if not db.db_ok():
            return jsonify(status="unavailable", version=VERSION), 503
        return jsonify(status="ok", version=VERSION)

    @app.get("/api/tasks")
    def list_tasks():
        return jsonify(db.list_tasks())

    @app.post("/api/tasks")
    def add_task():
        data = request.get_json(silent=True) or {}
        title = (data.get("title") or "").strip()
        if not title:
            return jsonify(error="title is required"), 400
        priority = data.get("priority", "medium")
        if priority not in PRIORITIES:
            return jsonify(error="invalid priority"), 400
        return jsonify(db.add_task(title, priority)), 201

    @app.put("/api/tasks/<int:task_id>")
    def update_task(task_id):
        data = request.get_json(silent=True) or {}
        title = data.get("title")
        priority = data.get("priority")
        if title is not None:
            title = title.strip()
            if not title:
                return jsonify(error="title is required"), 400
        if priority is not None and priority not in PRIORITIES:
            return jsonify(error="invalid priority"), 400
        task = db.update_task(task_id, title, priority)
        if task is None:
            return jsonify(error="not found"), 404
        return jsonify(task)

    @app.delete("/api/tasks/completed")
    def clear_completed():
        return jsonify(deleted=db.clear_completed())

    @app.patch("/api/tasks/<int:task_id>")
    def toggle_task(task_id):
        task = db.toggle_task(task_id)
        if task is None:
            return jsonify(error="not found"), 404
        return jsonify(task)

    @app.delete("/api/tasks/<int:task_id>")
    def delete_task(task_id):
        if not db.delete_task(task_id):
            return jsonify(error="not found"), 404
        return "", 204

    return app


# Create tables in the background (retries until Postgres is up) so the server starts
# listening at once: /api/live answers immediately, /api/health stays 503 until the DB is ready.
if os.getenv("SKIP_DB_INIT") != "1":
    threading.Thread(target=db.init_db, daemon=True).start()

app = create_app()
