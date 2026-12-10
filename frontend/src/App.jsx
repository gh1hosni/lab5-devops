import { useEffect, useState } from "react";

const PRIORITIES = ["low", "medium", "high"];
const FILTERS = ["all", "active", "done"];
const json = { "Content-Type": "application/json" };

export default function App() {
  const [tasks, setTasks] = useState([]);
  const [title, setTitle] = useState("");
  const [priority, setPriority] = useState("medium");
  const [filter, setFilter] = useState("all");
  const [search, setSearch] = useState("");
  const [editingId, setEditingId] = useState(null);
  const [editTitle, setEditTitle] = useState("");

  const load = () =>
    fetch("/api/tasks").then((r) => r.json()).then(setTasks).catch(() => {});

  useEffect(() => { load(); }, []);

  const add = async (e) => {
    e.preventDefault();
    if (!title.trim()) return;
    await fetch("/api/tasks", { method: "POST", headers: json, body: JSON.stringify({ title, priority }) });
    setTitle("");
    load();
  };

  const toggle = async (id) => { await fetch(`/api/tasks/${id}`, { method: "PATCH" }); load(); };
  const remove = async (id) => { await fetch(`/api/tasks/${id}`, { method: "DELETE" }); load(); };
  const clearDone = async () => { await fetch("/api/tasks/completed", { method: "DELETE" }); load(); };

  const startEdit = (t) => { setEditingId(t.id); setEditTitle(t.title); };
  const saveEdit = async (id) => {
    const value = editTitle.trim();
    setEditingId(null);
    if (value) {
      await fetch(`/api/tasks/${id}`, { method: "PUT", headers: json, body: JSON.stringify({ title: value }) });
      load();
    }
  };
  const cyclePriority = async (t) => {
    const next = PRIORITIES[(PRIORITIES.indexOf(t.priority || "medium") + 1) % PRIORITIES.length];
    await fetch(`/api/tasks/${t.id}`, { method: "PUT", headers: json, body: JSON.stringify({ priority: next }) });
    load();
  };

  const doneCount = tasks.filter((t) => t.done).length;
  const percent = tasks.length ? Math.round((doneCount / tasks.length) * 100) : 0;
  const visible = tasks.filter(
    (t) =>
      (filter === "all" || (filter === "done" ? t.done : !t.done)) &&
      t.title.toLowerCase().includes(search.toLowerCase())
  );

  return (
    <main className="card">
      <header className="header">
        <h1>Task list</h1>
        <p>{doneCount} of {tasks.length} done · {percent}%</p>
      </header>
      <div className="progress"><div className="progress-bar" style={{ width: `${percent}%` }} /></div>

      <form className="add-form" onSubmit={add}>
        <input value={title} onChange={(e) => setTitle(e.target.value)} placeholder="New task" />
        <select value={priority} onChange={(e) => setPriority(e.target.value)} aria-label="Priority">
          {PRIORITIES.map((p) => <option key={p} value={p}>{p}</option>)}
        </select>
        <button type="submit">Add</button>
      </form>

      <div className="toolbar">
        <div className="filters">
          {FILTERS.map((f) => (
            <button key={f} className={filter === f ? "chip active" : "chip"} onClick={() => setFilter(f)}>
              {f}
            </button>
          ))}
        </div>
        <input className="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search..." aria-label="Search" />
      </div>

      <ul className="task-list">
        {visible.map((t) => (
          <li key={t.id} className={`task${t.done ? " done" : ""}`}>
            <button className="check" onClick={() => toggle(t.id)} aria-label="Toggle done">
              {t.done ? "✓" : ""}
            </button>
            {editingId === t.id ? (
              <input
                className="edit-input"
                autoFocus
                value={editTitle}
                onChange={(e) => setEditTitle(e.target.value)}
                onBlur={() => saveEdit(t.id)}
                onKeyDown={(e) => { if (e.key === "Enter") saveEdit(t.id); if (e.key === "Escape") setEditingId(null); }}
              />
            ) : (
              <span className="title" onClick={() => toggle(t.id)} onDoubleClick={() => startEdit(t)} title="Double-click to edit">
                {t.title}
              </span>
            )}
            <button className={`badge ${t.priority || "medium"}`} onClick={() => cyclePriority(t)} title="Click to change priority">
              {t.priority || "medium"}
            </button>
            <button className="delete" onClick={() => remove(t.id)} aria-label="Delete">✕</button>
          </li>
        ))}
      </ul>
      {visible.length === 0 && (
        <p className="empty">{tasks.length === 0 ? "No tasks yet. Add one above." : "No tasks match."}</p>
      )}

      {doneCount > 0 && (
        <button className="clear" onClick={clearDone}>Clear completed ({doneCount})</button>
      )}
      <footer className="footer">Lab 5 · React + Flask + PostgreSQL on Kubernetes</footer>
    </main>
  );
}
