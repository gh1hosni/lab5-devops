import { useEffect, useState } from "react";

export default function App() {
  const [tasks, setTasks] = useState([]);
  const [title, setTitle] = useState("");

  const load = () =>
    fetch("/api/tasks").then((r) => r.json()).then(setTasks).catch(() => {});

  useEffect(() => { load(); }, []);

  const add = async (e) => {
    e.preventDefault();
    if (!title.trim()) return;
    await fetch("/api/tasks", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ title }),
    });
    setTitle("");
    load();
  };

  const toggle = async (id) => { await fetch(`/api/tasks/${id}`, { method: "PATCH" }); load(); };
  const remove = async (id) => { await fetch(`/api/tasks/${id}`, { method: "DELETE" }); load(); };

  const doneCount = tasks.filter((t) => t.done).length;
  const percent = tasks.length ? Math.round((doneCount / tasks.length) * 100) : 0;

  return (
    <main className="card">
      <header className="header">
        <h1>Task list</h1>
        <p>{doneCount} of {tasks.length} done</p>
      </header>
      <div className="progress"><div className="progress-bar" style={{ width: `${percent}%` }} /></div>
      <form className="add-form" onSubmit={add}>
        <input value={title} onChange={(e) => setTitle(e.target.value)} placeholder="New task" />
        <button type="submit">Add</button>
      </form>
      <ul className="task-list">
        {tasks.map((t) => (
          <li key={t.id} className={`task${t.done ? " done" : ""}`}>
            <button className="check" onClick={() => toggle(t.id)} aria-label="Toggle done">
              {t.done ? "✓" : ""}
            </button>
            <span className="title" onClick={() => toggle(t.id)}>{t.title}</span>
            <button className="delete" onClick={() => remove(t.id)} aria-label="Delete">✕</button>
          </li>
        ))}
      </ul>
      {tasks.length === 0 && <p className="empty">No tasks yet. Add one above.</p>}
      <footer className="footer">Lab 5 · React + Flask + PostgreSQL on Kubernetes</footer>
    </main>
  );
}
