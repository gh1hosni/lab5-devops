import os

from flask import Flask, jsonify, request

import db

VERSION = os.getenv("APP_VERSION", "v1")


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
        return jsonify(db.add_task(title)), 201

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


# Create tables at startup (retries until Postgres is up), but not during tests.
if os.getenv("SKIP_DB_INIT") != "1":
    db.init_db()

app = create_app()
