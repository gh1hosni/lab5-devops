import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { vi, beforeEach, test, expect } from "vitest";
import App from "./App.jsx";

beforeEach(() => {
  global.fetch = vi.fn().mockResolvedValue({
    json: () => Promise.resolve([{ id: 1, title: "Learn K8s", done: false }]),
  });
});

test("renders tasks from the API", async () => {
  render(<App />);
  expect(await screen.findByText("Learn K8s")).toBeInTheDocument();
});

test("adding a task calls POST /api/tasks", async () => {
  render(<App />);
  await screen.findByText("Learn K8s");
  fireEvent.change(screen.getByPlaceholderText("New task"), { target: { value: "x" } });
  fireEvent.click(screen.getByText("Add"));
  await waitFor(() =>
    expect(global.fetch).toHaveBeenCalledWith("/api/tasks", expect.objectContaining({ method: "POST" }))
  );
});
