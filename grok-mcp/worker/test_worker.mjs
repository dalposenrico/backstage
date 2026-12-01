import test from "node:test";
import assert from "node:assert/strict";
import worker from "./src/index.js";

function createMockEnv() {
  const store = new Map();
  return {
    MCP_TOKEN: "mcp-secret-token",
    SYNC_TOKEN: "sync-secret-token",
    BACKSTAGE_KV: {
      async get(key) {
        return store.has(key) ? store.get(key) : null;
      },
      async put(key, value) {
        store.set(key, value);
      },
    },
  };
}

function makeRequest(path, { method = "POST", token = null, body = null } = {}) {
  const headers = { "Content-Type": "application/json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  return new Request(`https://example.workers.dev${path}`, {
    method,
    headers,
    body: body !== null ? JSON.stringify(body) : undefined,
  });
}

const SAMPLE_SNAPSHOT = {
  version: 1,
  syncedAt: "2026-12-01T16:30:00Z",
  libraryUpdatedAt: "2026-12-01T16:25:00Z",
  currentlyWorkingOn: {
    abletonRunning: true,
    abletonApp: "Ableton Live 12 Suite",
    projectName: "Solar Drift",
    relativePath: "2026/Solar Drift",
    activeDocument: "Solar Drift v3.als",
    detectedAt: "2026-12-01T16:30:00Z",
  },
  projects: [
    {
      name: "Solar Drift",
      relativePath: "2026/Solar Drift",
      isFavourite: true,
      stage: "Mix",
      sparkRating: 5,
      nextMove: "Automate sub bass transition",
      rating: "A",
      priority: "P1",
      bpm: 124,
      key: "F♯ minor",
      musicalKey: null,
      tags: ["Ambient"],
      plugins: ["ValhallaVintageVerb"],
      notes: "Try wider chorus on bridge",
      todos: [
        { title: "Print vocal stems", isCompleted: false, createdAt: "2026-12-01T10:00:00Z" },
        { title: "Fix snare transient", isCompleted: true, createdAt: "2026-12-01T09:00:00Z" },
      ],
      exports: [{ name: "Solar Drift v3.wav", folder: "Exports", modifiedAt: "2026-12-01T15:00:00Z" }],
      versions: [{ name: "Solar Drift v3.als", modifiedAt: "2026-12-01T14:00:00Z" }],
      creationDate: "2026-11-28T10:00:00Z",
      latestModification: "2026-12-01T15:00:00Z",
      activity: {
        backupCount: 12,
        sessionCount: 4,
        estimatedWorkTimeSeconds: 9000,
        firstSave: "2026-11-28T10:00:00Z",
        latestSave: "2026-12-01T14:00:00Z",
      },
    },
    {
      name: "Night Pulse",
      relativePath: "2026/Night Pulse",
      isFavourite: false,
      stage: "Idea / Loop",
      sparkRating: 3,
      nextMove: "",
      bpm: 130,
      key: "C minor",
      tags: ["Techno"],
      plugins: [],
      notes: "",
      todos: [],
      exports: [],
      versions: [],
      latestModification: "2026-11-20T12:00:00Z",
    },
  ],
  dailyFocus: [
    {
      title: "Finish Solar Drift mixdown",
      projectName: "Solar Drift",
      relativePath: "2026/Solar Drift",
      isCompleted: false,
    },
  ],
};

test("rejects unauthorized /sync and /mcp requests", async () => {
  const env = createMockEnv();

  const syncRes = await worker.fetch(
    makeRequest("/sync", { token: "wrong", body: SAMPLE_SNAPSHOT }),
    env
  );
  assert.equal(syncRes.status, 401);

  const mcpRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.SYNC_TOKEN, // SYNC_TOKEN must NOT work on /mcp
      body: { jsonrpc: "2.0", id: 1, method: "tools/list" },
    }),
    env
  );
  assert.equal(mcpRes.status, 401);
});

test("syncs snapshot and serves MCP initialize, tools/list, and tools/call", async () => {
  const env = createMockEnv();

  const syncRes = await worker.fetch(
    makeRequest("/sync", { token: env.SYNC_TOKEN, body: SAMPLE_SNAPSHOT }),
    env
  );
  assert.equal(syncRes.status, 200);
  const syncJson = await syncRes.json();
  assert.equal(syncJson.projectCount, 2);

  // Initialize handshake
  const initRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.MCP_TOKEN,
      body: {
        jsonrpc: "2.0",
        id: 1,
        method: "initialize",
        params: { protocolVersion: "2025-11-25" },
      },
    }),
    env
  );
  assert.equal(initRes.status, 200);
  const initJson = await initRes.json();
  assert.equal(initJson.result.protocolVersion, "2025-11-25");
  assert.equal(initJson.result.serverInfo.name, "goodvibrations-hq");

  // Notification returns 202 with empty body
  const notifRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.MCP_TOKEN,
      body: { jsonrpc: "2.0", method: "notifications/initialized" },
    }),
    env
  );
  assert.equal(notifRes.status, 202);

  // List tools
  const listRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.MCP_TOKEN,
      body: { jsonrpc: "2.0", id: 2, method: "tools/list" },
    }),
    env
  );
  const listJson = await listRes.json();
  assert.equal(listJson.result.tools.length, 6);

  // get_current_session
  const currentRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.MCP_TOKEN,
      body: {
        jsonrpc: "2.0",
        id: 20,
        method: "tools/call",
        params: { name: "get_current_session", arguments: {} },
      },
    }),
    env
  );
  const currentPayload = JSON.parse((await currentRes.json()).result.content[0].text);
  assert.equal(currentPayload.currentlyWorkingOn.abletonRunning, true);
  assert.equal(currentPayload.project.name, "Solar Drift");

  // search_projects with modified_after
  const searchRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.MCP_TOKEN,
      body: {
        jsonrpc: "2.0",
        id: 3,
        method: "tools/call",
        params: {
          name: "search_projects",
          arguments: {
            favourite_only: true,
            min_bpm: 120,
            max_bpm: 126,
            modified_after: "2026-12-01",
          },
        },
      },
    }),
    env
  );
  const searchPayload = JSON.parse((await searchRes.json()).result.content[0].text);
  assert.equal(searchPayload.totalMatches, 1);
  assert.equal(searchPayload.projects[0].name, "Solar Drift");
  assert.equal(searchPayload.projects[0].latestExport.name, "Solar Drift v3.wav");
  assert.equal(searchPayload.projects[0].activity.backupCount, 12);

  // list_open_todos
  const todosRes = await worker.fetch(
    makeRequest("/mcp", {
      token: env.MCP_TOKEN,
      body: {
        jsonrpc: "2.0",
        id: 4,
        method: "tools/call",
        params: { name: "list_open_todos", arguments: {} },
      },
    }),
    env
  );
  const todosPayload = JSON.parse((await todosRes.json()).result.content[0].text);
  assert.equal(todosPayload.totalOpen, 1);
  assert.equal(todosPayload.todos[0].title, "Print vocal stems");
});
