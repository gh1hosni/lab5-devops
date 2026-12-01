import os
import sys

os.environ["SKIP_DB_INIT"] = "1"
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

import pytest

import app as app_module
import db


@pytest.fixture
def client():
    return app_module.create_app().test_client()


def test_health_ok(client, monkeypatch):
    monkeypatch.setattr(db, "db_ok", lambda: True)
    r = client.get("/api/health")
    assert r.status_code == 200
    assert r.get_json()["status"] == "ok"


def test_health_db_down(client, monkeypatch):
    monkeypatch.setattr(db, "db_ok", lambda: False)
    assert client.get("/api/health").status_code == 503


def test_list_tasks(client, monkeypatch):
    monkeypatch.setattr(db, "list_tasks", lambda: [{"id": 1, "title": "a", "done": False}])
    r = client.get("/api/tasks")
    assert r.status_code == 200
    assert r.get_json()[0]["title"] == "a"


def test_add_task(client, monkeypatch):
    monkeypatch.setattr(db, "add_task", lambda t: {"id": 2, "title": t, "done": False})
    r = client.post("/api/tasks", json={"title": "  buy milk "})
    assert r.status_code == 201
    assert r.get_json()["title"] == "buy milk"


def test_add_task_empty_title(client):
    assert client.post("/api/tasks", json={"title": " "}).status_code == 400


def test_toggle_task(client, monkeypatch):
    monkeypatch.setattr(db, "toggle_task", lambda i: {"id": i, "title": "a", "done": True})
    assert client.patch("/api/tasks/1").get_json()["done"] is True


def test_toggle_not_found(client, monkeypatch):
    monkeypatch.setattr(db, "toggle_task", lambda i: None)
    assert client.patch("/api/tasks/9").status_code == 404


def test_delete_task(client, monkeypatch):
    monkeypatch.setattr(db, "delete_task", lambda i: True)
    assert client.delete("/api/tasks/1").status_code == 204


def test_delete_not_found(client, monkeypatch):
    monkeypatch.setattr(db, "delete_task", lambda i: False)
    assert client.delete("/api/tasks/9").status_code == 404


def test_live_does_not_touch_db(client, monkeypatch):
    def boom():
        raise AssertionError("DB must not be called")
    monkeypatch.setattr(db, "db_ok", boom)
    r = client.get("/api/live")
    assert r.status_code == 200
