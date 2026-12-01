import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  // Dev only: proxy /api to a local backend. In containers nginx does this.
  server: { proxy: { "/api": "http://localhost:5000" } },
  test: { environment: "jsdom", setupFiles: "./src/setupTests.js", globals: true },
});
