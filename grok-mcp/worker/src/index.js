const SNAPSHOT_KV_KEY = "snapshot:v1";
const PENDING_KV_KEY = "pending:v1";
const WRITE_LOG_KV_KEY = "write-log:v1";
const MAX_WRITE_LOG_ENTRIES = 200;

const SUPPORTED_PROTOCOL_VERSIONS = [
  "2026-07-28",
  "2025-11-25",
  "2025-06-18",
  "2025-03-26",
];

const STAGE_ORDER = [
  "Idea / Loop",
  "Structure",
  "Full Track",
  "Mix",
  "Master",
  "Done",
];

const VALID_RATINGS = new Set(["S", "A", "B", "C", "D", "F"]);
const VALID_PRIORITIES = new Set(["P1", "P2", "P3", "P4", "P5"]);
const VALID_PROJECT_KINDS = new Set(["Personal", "Client"]);

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: corsHeaders(),
      });
    }

    if (url.pathname === "/health" && request.method === "GET") {
      const [snapshot, pending] = await Promise.all([
        loadSnapshot(env),
        loadPending(env),
      ]);
      return jsonResponse({
        ok: true,
        hasSnapshot: snapshot !== null,
        syncedAt: snapshot?.syncedAt ?? null,
        projectCount: snapshot?.projects?.length ?? 0,
        pendingMutations: pending.length,
      });
    }

    if (url.pathname === "/pending") {
      return handlePending(request, env);
    }

    if (url.pathname === "/sync") {
      return handleSync(request, env);
    }

    if (url.pathname === "/mcp") {
      return handleMcp(request, env);
    }

    return new Response("Not Found", { status: 404 });
  },
};

async function handlePending(request, env) {
  if (request.method !== "GET") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { Allow: "GET" },
    });
  }

  if (!isAuthorized(request, env.SYNC_TOKEN)) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  const pending = await loadPending(env);
  return jsonResponse({
    ok: true,
    pending,
  });
}

async function handleSync(request, env) {
  if (request.method !== "POST") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { Allow: "POST" },
    });
  }

  if (!isAuthorized(request, env.SYNC_TOKEN)) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  let payload;
  try {
    payload = await request.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  if (!payload || typeof payload !== "object" || !Array.isArray(payload.projects)) {
    return jsonResponse(
      { error: "Invalid snapshot: expected object with projects array" },
      400
    );
  }

  const ackIds = new Set(
    Array.isArray(payload.ackMutationIds)
      ? payload.ackMutationIds.filter((id) => typeof id === "string")
      : []
  );

  const existingPending = await loadPending(env);
  const remainingPending = existingPending.filter((m) => !ackIds.has(m.id));

  let normalized = {
    version: payload.version ?? 1,
    syncedAt: payload.syncedAt ?? new Date().toISOString(),
    libraryUpdatedAt: payload.libraryUpdatedAt ?? null,
    currentlyWorkingOn:
      payload.currentlyWorkingOn && typeof payload.currentlyWorkingOn === "object"
        ? payload.currentlyWorkingOn
        : null,
    projects: payload.projects,
    dailyFocus: Array.isArray(payload.dailyFocus) ? payload.dailyFocus : [],
  };

  // Re-apply any un-acked mutations (e.g. written while the Mac was mid-sync)
  // so remote edits are never overwritten by a snapshot upload.
  for (const mutation of remainingPending) {
    try {
      applyMutationToSnapshot(normalized, mutation);
    } catch {
      // Keep snapshot valid even if a target project was deleted locally.
    }
  }

  await Promise.all([
    env.BACKSTAGE_KV.put(SNAPSHOT_KV_KEY, JSON.stringify(normalized)),
    remainingPending.length !== existingPending.length
      ? env.BACKSTAGE_KV.put(PENDING_KV_KEY, JSON.stringify(remainingPending))
      : Promise.resolve(),
  ]);

  return jsonResponse({
    ok: true,
    syncedAt: normalized.syncedAt,
    projectCount: normalized.projects.length,
    dailyFocusCount: normalized.dailyFocus.length,
    ackedCount: existingPending.length - remainingPending.length,
    remainingPendingCount: remainingPending.length,
  });
}

async function handleMcp(request, env) {
  if (!isAuthorized(request, env.MCP_TOKEN)) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: {
        "Content-Type": "application/json",
        "WWW-Authenticate": 'Bearer realm="goodvibrations-mcp"',
        ...corsHeaders(),
      },
    });
  }

  if (request.method === "DELETE") {
    return new Response(null, { status: 204, headers: corsHeaders() });
  }

  if (request.method !== "POST") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { Allow: "POST, DELETE, OPTIONS", ...corsHeaders() },
    });
  }

  let body;
  try {
    body = await request.json();
  } catch {
    return mcpJsonResponse(jsonRpcError(null, -32700, "Parse error"), 400);
  }

  if (Array.isArray(body)) {
    if (body.length === 0) {
      return mcpJsonResponse(jsonRpcError(null, -32600, "Invalid Request"), 400);
    }
    const responses = [];
    for (const msg of body) {
      const res = await dispatchRpcMessage(msg, env);
      if (res !== null) responses.push(res);
    }
    if (responses.length === 0) {
      return new Response(null, { status: 202, headers: corsHeaders() });
    }
    return mcpJsonResponse(responses.length === 1 ? responses[0] : responses);
  }

  const response = await dispatchRpcMessage(body, env);
  if (response === null) {
    return new Response(null, { status: 202, headers: corsHeaders() });
  }
  return mcpJsonResponse(response);
}

async function dispatchRpcMessage(msg, env) {
  if (!msg || typeof msg !== "object" || msg.jsonrpc !== "2.0" || !msg.method) {
    return jsonRpcError(msg?.id ?? null, -32600, "Invalid Request");
  }

  const { id, method, params } = msg;
  const isNotification = id === undefined || id === null;

  if (method.startsWith("notifications/")) {
    return isNotification ? null : jsonRpcResult(id, {});
  }

  switch (method) {
    case "initialize": {
      const requested = params?.protocolVersion;
      const protocolVersion = SUPPORTED_PROTOCOL_VERSIONS.includes(requested)
        ? requested
        : "2025-03-26";
      return jsonRpcResult(id, {
        protocolVersion,
        capabilities: {
          tools: { listChanged: false },
        },
        serverInfo: {
          name: "goodvibrations-hq",
          version: "1.1.0",
        },
      });
    }

    case "ping":
      return jsonRpcResult(id, {});

    case "tools/list":
      return jsonRpcResult(id, { tools: TOOL_DEFINITIONS });

    case "tools/call": {
      const toolName = params?.name;
      const args = params?.arguments ?? {};
      try {
        const result = await executeTool(toolName, args, env);
        return jsonRpcResult(id, {
          content: [{ type: "text", text: JSON.stringify(result, null, 2) }],
          isError: false,
        });
      } catch (err) {
        if (err instanceof ToolNotFoundError) {
          return jsonRpcError(id, -32601, err.message);
        }
        return jsonRpcResult(id, {
          content: [{ type: "text", text: err?.message || "Tool execution error" }],
          isError: true,
        });
      }
    }

    default:
      return isNotification ? null : jsonRpcError(id, -32601, `Method not found: ${method}`);
  }
}

class ToolNotFoundError extends Error {}

const TOOL_DEFINITIONS = [
  {
    name: "get_studio_summary",
    description:
      "Get an overview of synced goodvibrations HQ projects: currently open Ableton session (if any), sync timestamp, total counts, favourites, open todos, daily focus count, recent projects, and breakdown by stage.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false,
    },
  },
  {
    name: "get_current_session",
    description:
      "Check what the user is currently working on (whether any Ableton Live version is open, active .als file, and full details for the matched project if found).",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false,
    },
  },
  {
    name: "search_projects",
    description:
      "Search synced music projects by name, folder, tags, plugins, notes, next move, BPM range, completion percentage range, musical key, stage, favourite status, or edit date range.",
    inputSchema: {
      type: "object",
      properties: {
        query: {
          type: "string",
          description: "Free-text search against name, folder, notes, nextMove, tags, plugins, and client.",
        },
        stage: {
          type: "string",
          description: "Filter by stage title (e.g. 'Idea / Loop', 'Structure', 'Full Track', 'Mix', 'Master', 'Done').",
        },
        favourite_only: {
          type: "boolean",
          description: "If true, return only favourite projects.",
        },
        min_bpm: { type: "number", description: "Minimum BPM filter." },
        max_bpm: { type: "number", description: "Maximum BPM filter." },
        min_completion: {
          type: "integer",
          description: "Minimum estimated completion percentage (0..100).",
        },
        max_completion: {
          type: "integer",
          description: "Maximum estimated completion percentage (0..100).",
        },
        musical_key: { type: "string", description: "Case-insensitive substring match against musical key." },
        has_open_todos: { type: "boolean", description: "If true, only projects with open todos." },
        modified_after: {
          type: "string",
          description: "ISO date/timestamp filter (inclusive), e.g. '2026-11-25' or '2026-11-25T00:00:00Z'.",
        },
        modified_before: {
          type: "string",
          description: "ISO date/timestamp filter (inclusive), e.g. '2026-12-01'.",
        },
        limit: {
          type: "integer",
          description: "Maximum results to return (default 20, max 100).",
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: "get_project_details",
    description:
      "Get full synced details for a specific project (metadata, stage, completionPercent, nextMove, notes, todos, audio exports, Ableton versions, client info).",
    inputSchema: {
      type: "object",
      properties: {
        project: {
          type: "string",
          description: "Exact or partial project name or relativePath.",
        },
      },
      required: ["project"],
      additionalProperties: false,
    },
  },
  {
    name: "list_open_todos",
    description:
      "List open (incomplete) todos across synced projects, optionally filtered by project name.",
    inputSchema: {
      type: "object",
      properties: {
        project: {
          type: "string",
          description: "Optional project name filter.",
        },
        limit: {
          type: "integer",
          description: "Maximum todos to return (default 50, max 200).",
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: "list_daily_focus",
    description:
      "List today's synced daily focus tasks from goodvibrations HQ.",
    inputSchema: {
      type: "object",
      properties: {
        include_completed: {
          type: "boolean",
          description: "Include completed focus items (default false).",
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: "update_project",
    description:
      "Update metadata, stage, completion percentage, notes, or favourite status on a project. Queued so the Mac app applies it on next sync without being overwritten. Returns the updated project.",
    inputSchema: {
      type: "object",
      properties: {
        project: {
          type: "string",
          description: "Exact or partial project name or relativePath.",
        },
        stage: {
          type: "string",
          enum: STAGE_ORDER,
          description: "Project workflow stage.",
        },
        completionPercent: {
          type: ["integer", "null"],
          description: "Estimated completion percentage (0..100), or null to clear.",
        },
        nextMove: { type: "string", description: "Short concrete next action." },
        notes: { type: "string", description: "Full notes text for the project." },
        isFavourite: { type: "boolean", description: "Mark or unmark project as favourite." },
        rating: {
          type: ["string", "null"],
          description: "Rating letter ('S', 'A', 'B', 'C', 'D', 'F') or null to clear.",
        },
        priority: {
          type: ["string", "integer", "null"],
          description: "Priority ('P1'..'P5' or 1..5) or null to clear.",
        },
        clientName: {
          type: ["string", "null"],
          description: "Client name, or null/empty string to clear.",
        },
        projectKind: {
          type: ["string", "null"],
          description: "'Personal' or 'Client', or null to clear.",
        },
        targetDeadline: {
          type: ["string", "null"],
          description: "ISO date ('YYYY-MM-DD' or ISO timestamp), or null to clear.",
        },
        musicalKey: {
          type: ["string", "null"],
          description: "Musical key label (e.g. 'F♯ minor'), or null to clear.",
        },
      },
      required: ["project"],
      additionalProperties: false,
    },
  },
  {
    name: "add_todo",
    description:
      "Add a new todo item to a project. Queued for the Mac app and returns the updated project.",
    inputSchema: {
      type: "object",
      properties: {
        project: { type: "string", description: "Exact or partial project name or relativePath." },
        title: { type: "string", description: "Todo title." },
      },
      required: ["project", "title"],
      additionalProperties: false,
    },
  },
  {
    name: "complete_todo",
    description:
      "Mark a project todo as completed (or incomplete when completed=false). Returns the updated project.",
    inputSchema: {
      type: "object",
      properties: {
        project: { type: "string", description: "Exact or partial project name or relativePath." },
        title: { type: "string", description: "Exact or partial todo title to match." },
        completed: { type: "boolean", description: "Completion state (default true)." },
      },
      required: ["project", "title"],
      additionalProperties: false,
    },
  },
  {
    name: "delete_todo",
    description:
      "Delete a todo item from a project by title. Returns the updated project.",
    inputSchema: {
      type: "object",
      properties: {
        project: { type: "string", description: "Exact or partial project name or relativePath." },
        title: { type: "string", description: "Exact or partial todo title to delete." },
      },
      required: ["project", "title"],
      additionalProperties: false,
    },
  },
  {
    name: "add_daily_focus",
    description:
      "Add a daily focus task (optionally linked to a project). Returns the created item and updated dailyFocus list.",
    inputSchema: {
      type: "object",
      properties: {
        title: { type: "string", description: "Daily focus task title." },
        project: {
          type: "string",
          description: "Optional project name or relativePath to link the focus task to.",
        },
      },
      required: ["title"],
      additionalProperties: false,
    },
  },
  {
    name: "complete_daily_focus",
    description:
      "Mark a daily focus task as completed (or incomplete when completed=false). Returns the updated item and dailyFocus list.",
    inputSchema: {
      type: "object",
      properties: {
        title: { type: "string", description: "Exact or partial daily focus title." },
        completed: { type: "boolean", description: "Completion state (default true)." },
      },
      required: ["title"],
      additionalProperties: false,
    },
  },
];

async function executeTool(name, args, env) {
  const snapshot = await loadSnapshot(env);
  if (!snapshot) {
    throw new Error(
      "No snapshot synced yet. Run sync_snapshot.py on your Mac to upload a snapshot."
    );
  }

  const projects = snapshot.projects || [];
  const dailyFocus = snapshot.dailyFocus || [];

  switch (name) {
    case "get_studio_summary": {
      const byStage = {};
      for (const stage of STAGE_ORDER) byStage[stage] = 0;

      let favouritesCount = 0;
      let openTodosCount = 0;
      let projectsWithNotes = 0;

      for (const p of projects) {
        const stage = p.stage || "Idea / Loop";
        byStage[stage] = (byStage[stage] || 0) + 1;
        if (p.isFavourite) favouritesCount += 1;
        openTodosCount += (p.todos || []).filter((t) => !t.isCompleted).length;
        if (p.notes && p.notes.trim().length > 0) projectsWithNotes += 1;
      }

      const openFocusCount = dailyFocus.filter((item) => !item.isCompleted).length;

      return {
        syncedAt: snapshot.syncedAt,
        libraryUpdatedAt: snapshot.libraryUpdatedAt,
        currentlyWorkingOn: snapshot.currentlyWorkingOn ?? null,
        totalProjects: projects.length,
        favouritesCount,
        openTodosCount,
        projectsWithNotes,
        openDailyFocusCount: openFocusCount,
        byStage,
        recentProjects: [...projects]
          .sort((a, b) => compareIsoDesc(a.latestModification, b.latestModification))
          .slice(0, 8)
          .map(compactProjectSummary),
      };
    }

    case "get_current_session": {
      const current = snapshot.currentlyWorkingOn ?? {
        abletonRunning: false,
        abletonApp: null,
        projectName: null,
        relativePath: null,
        activeDocument: null,
        detectedAt: snapshot.syncedAt,
      };
      let matchedProject = null;
      if (current.relativePath) {
        matchedProject =
          projects.find((p) => p.relativePath === current.relativePath) || null;
      }
      if (!matchedProject && current.projectName) {
        matchedProject =
          projects.find(
            (p) => p.name.toLowerCase() === current.projectName.toLowerCase()
          ) || null;
      }
      return {
        syncedAt: snapshot.syncedAt,
        currentlyWorkingOn: current,
        project: matchedProject,
      };
    }

    case "search_projects": {
      const q = (args.query || "").trim().toLowerCase();
      const stageFilter = (args.stage || "").trim().toLowerCase();
      const keyFilter = (args.musical_key || "").trim().toLowerCase();
      const modifiedAfter = parseBoundIso(args.modified_after, false);
      const modifiedBefore = parseBoundIso(args.modified_before, true);
      const limit = clampInt(args.limit, 20, 1, 100);

      const matches = projects
        .filter((p) => {
          if (args.favourite_only && !p.isFavourite) return false;
          if (stageFilter && (p.stage || "").toLowerCase() !== stageFilter) return false;
          if (typeof args.min_bpm === "number" && (p.bpm ?? -Infinity) < args.min_bpm) {
            return false;
          }
          if (typeof args.max_bpm === "number" && (p.bpm ?? Infinity) > args.max_bpm) {
            return false;
          }
          if (typeof args.min_completion === "number") {
            if (typeof p.completionPercent !== "number" || p.completionPercent < args.min_completion) {
              return false;
            }
          }
          if (typeof args.max_completion === "number") {
            if (typeof p.completionPercent !== "number" || p.completionPercent > args.max_completion) {
              return false;
            }
          }
          if (modifiedAfter && (!p.latestModification || p.latestModification < modifiedAfter)) {
            return false;
          }
          if (modifiedBefore && (!p.latestModification || p.latestModification > modifiedBefore)) {
            return false;
          }
          const effectiveKey = (p.musicalKey || p.key || "").toLowerCase();
          if (keyFilter && !effectiveKey.includes(keyFilter)) return false;
          if (args.has_open_todos) {
            const hasOpen = (p.todos || []).some((t) => !t.isCompleted);
            if (!hasOpen) return false;
          }
          if (q) {
            const haystack = [
              p.name,
              p.relativePath,
              p.notes,
              p.nextMove,
              p.clientName,
              p.personalCategory,
              ...(p.tags || []),
              ...(p.plugins || []),
            ]
              .filter(Boolean)
              .join(" ")
              .toLowerCase();
            if (!haystack.includes(q)) return false;
          }
          return true;
        })
        .sort((a, b) => compareIsoDesc(a.latestModification, b.latestModification));

      return {
        syncedAt: snapshot.syncedAt,
        totalMatches: matches.length,
        projects: matches.slice(0, limit).map(compactProjectSummary),
      };
    }

    case "get_project_details": {
      const match = findProject(projects, args.project);
      if (!match) {
        return {
          syncedAt: snapshot.syncedAt,
          found: false,
          message: `No synced project matched '${args.project}'.`,
        };
      }

      return {
        syncedAt: snapshot.syncedAt,
        found: true,
        project: match,
      };
    }

    case "list_open_todos": {
      const projectFilter = (args.project || "").trim().toLowerCase();
      const limit = clampInt(args.limit, 50, 1, 200);
      const todos = [];

      for (const p of projects) {
        if (projectFilter && !p.name.toLowerCase().includes(projectFilter)) {
          continue;
        }
        for (const todo of p.todos || []) {
          if (!todo.isCompleted) {
            todos.push({
              project: p.name,
              relativePath: p.relativePath,
              stage: p.stage,
              title: todo.title,
              createdAt: todo.createdAt || null,
            });
          }
        }
      }

      return {
        syncedAt: snapshot.syncedAt,
        totalOpen: todos.length,
        todos: todos.slice(0, limit),
      };
    }

    case "list_daily_focus": {
      const includeCompleted = Boolean(args.include_completed);
      const filtered = includeCompleted
        ? dailyFocus
        : dailyFocus.filter((item) => !item.isCompleted);

      return {
        syncedAt: snapshot.syncedAt,
        total: filtered.length,
        items: filtered,
      };
    }

    case "update_project": {
      const target = requireProject(projects, args.project);
      const fields = validateProjectUpdateFields(args);
      const timestamp = new Date().toISOString();
      const mutation = {
        id: crypto.randomUUID(),
        timestamp,
        tool: "update_project",
        projectName: target.name,
        relativePath: target.relativePath,
        fields,
      };

      const updatedProject = applyMutationToSnapshot(snapshot, mutation);
      await persistWrite(env, snapshot, mutation);

      return {
        ok: true,
        mutationId: mutation.id,
        timestamp,
        project: updatedProject,
      };
    }

    case "add_todo": {
      const target = requireProject(projects, args.project);
      const title = requireNonEmptyString(args.title, "title");
      const timestamp = new Date().toISOString();
      const mutation = {
        id: crypto.randomUUID(),
        timestamp,
        tool: "add_todo",
        projectName: target.name,
        relativePath: target.relativePath,
        title,
      };

      const updatedProject = applyMutationToSnapshot(snapshot, mutation);
      await persistWrite(env, snapshot, mutation);

      return {
        ok: true,
        mutationId: mutation.id,
        timestamp,
        todo: updatedProject.todos[updatedProject.todos.length - 1],
        project: updatedProject,
      };
    }

    case "complete_todo": {
      const target = requireProject(projects, args.project);
      const title = requireNonEmptyString(args.title, "title");
      const completed = args.completed === undefined ? true : Boolean(args.completed);
      if (args.completed !== undefined && typeof args.completed !== "boolean") {
        throw new Error("'completed' must be a boolean.");
      }

      // Pre-validate match exists cleanly before queueing mutation.
      const matchedTodo = findByTitle(target.todos || [], title, "todo");

      const timestamp = new Date().toISOString();
      const mutation = {
        id: crypto.randomUUID(),
        timestamp,
        tool: "complete_todo",
        projectName: target.name,
        relativePath: target.relativePath,
        title: matchedTodo.title,
        completed,
      };

      const updatedProject = applyMutationToSnapshot(snapshot, mutation);
      await persistWrite(env, snapshot, mutation);

      const updatedTodo = (updatedProject.todos || []).find(
        (t) => t.title.toLowerCase() === matchedTodo.title.toLowerCase()
      );

      return {
        ok: true,
        mutationId: mutation.id,
        timestamp,
        todo: updatedTodo,
        project: updatedProject,
      };
    }

    case "delete_todo": {
      const target = requireProject(projects, args.project);
      const title = requireNonEmptyString(args.title, "title");
      const matchedTodo = findByTitle(target.todos || [], title, "todo");

      const timestamp = new Date().toISOString();
      const mutation = {
        id: crypto.randomUUID(),
        timestamp,
        tool: "delete_todo",
        projectName: target.name,
        relativePath: target.relativePath,
        title: matchedTodo.title,
      };

      const updatedProject = applyMutationToSnapshot(snapshot, mutation);
      await persistWrite(env, snapshot, mutation);

      return {
        ok: true,
        mutationId: mutation.id,
        timestamp,
        deletedTitle: matchedTodo.title,
        project: updatedProject,
      };
    }

    case "add_daily_focus": {
      const title = requireNonEmptyString(args.title, "title");
      let linkedProject = null;
      if (args.project !== undefined && args.project !== null && String(args.project).trim() !== "") {
        linkedProject = requireProject(projects, args.project);
      }

      const timestamp = new Date().toISOString();
      const mutation = {
        id: crypto.randomUUID(),
        timestamp,
        tool: "add_daily_focus",
        title,
        projectName: linkedProject ? linkedProject.name : null,
        relativePath: linkedProject ? linkedProject.relativePath : null,
      };

      const createdItem = applyMutationToSnapshot(snapshot, mutation);
      await persistWrite(env, snapshot, mutation);

      return {
        ok: true,
        mutationId: mutation.id,
        timestamp,
        item: createdItem,
        dailyFocus: snapshot.dailyFocus,
      };
    }

    case "complete_daily_focus": {
      const title = requireNonEmptyString(args.title, "title");
      const completed = args.completed === undefined ? true : Boolean(args.completed);
      if (args.completed !== undefined && typeof args.completed !== "boolean") {
        throw new Error("'completed' must be a boolean.");
      }

      const matched = findByTitle(dailyFocus, title, "daily focus item");
      const timestamp = new Date().toISOString();
      const mutation = {
        id: crypto.randomUUID(),
        timestamp,
        tool: "complete_daily_focus",
        title: matched.title,
        completed,
      };

      const updatedItem = applyMutationToSnapshot(snapshot, mutation);
      await persistWrite(env, snapshot, mutation);

      return {
        ok: true,
        mutationId: mutation.id,
        timestamp,
        item: updatedItem,
        dailyFocus: snapshot.dailyFocus,
      };
    }

    default:
      throw new ToolNotFoundError(`Tool not found: ${name}`);
  }
}

function validateProjectUpdateFields(args) {
  const fields = {};

  if (args.stage !== undefined) {
    if (typeof args.stage !== "string" || !STAGE_ORDER.includes(args.stage)) {
      throw new Error(
        `Invalid stage '${args.stage}'. Must be one of: ${STAGE_ORDER.join(", ")}.`
      );
    }
    fields.stage = args.stage;
  }

  if (args.completionPercent !== undefined) {
    if (args.completionPercent === null || args.completionPercent === "") {
      fields.completionPercent = null;
    } else if (
      typeof args.completionPercent === "number" &&
      Number.isInteger(args.completionPercent) &&
      args.completionPercent >= 0 &&
      args.completionPercent <= 100
    ) {
      fields.completionPercent = args.completionPercent;
    } else {
      throw new Error("Invalid completionPercent. Must be an integer from 0 to 100, or null.");
    }
  }

  if (args.nextMove !== undefined) {
    if (typeof args.nextMove !== "string") {
      throw new Error("'nextMove' must be a string.");
    }
    fields.nextMove = args.nextMove.trim();
  }

  if (args.notes !== undefined) {
    if (typeof args.notes !== "string") {
      throw new Error("'notes' must be a string.");
    }
    fields.notes = args.notes;
  }

  if (args.isFavourite !== undefined) {
    if (typeof args.isFavourite !== "boolean") {
      throw new Error("'isFavourite' must be a boolean.");
    }
    fields.isFavourite = args.isFavourite;
  }

  if (args.rating !== undefined) {
    if (args.rating === null || args.rating === "") {
      fields.rating = null;
    } else if (typeof args.rating === "string" && VALID_RATINGS.has(args.rating.toUpperCase())) {
      fields.rating = args.rating.toUpperCase();
    } else {
      throw new Error("Invalid rating. Must be one of: S, A, B, C, D, F, or null.");
    }
  }

  if (args.priority !== undefined) {
    if (args.priority === null || args.priority === "") {
      fields.priority = null;
    } else if (typeof args.priority === "number" && Number.isInteger(args.priority) && args.priority >= 1 && args.priority <= 5) {
      fields.priority = `P${args.priority}`;
    } else if (typeof args.priority === "string" && VALID_PRIORITIES.has(args.priority.toUpperCase())) {
      fields.priority = args.priority.toUpperCase();
    } else {
      throw new Error("Invalid priority. Must be P1..P5, 1..5, or null.");
    }
  }

  if (args.clientName !== undefined) {
    if (args.clientName === null) {
      fields.clientName = null;
    } else if (typeof args.clientName === "string") {
      const trimmed = args.clientName.trim();
      fields.clientName = trimmed || null;
    } else {
      throw new Error("'clientName' must be a string or null.");
    }
  }

  if (args.projectKind !== undefined) {
    if (args.projectKind === null || args.projectKind === "") {
      fields.projectKind = null;
    } else if (typeof args.projectKind === "string") {
      const normalized =
        args.projectKind.trim().toLowerCase() === "personal"
          ? "Personal"
          : args.projectKind.trim().toLowerCase() === "client"
          ? "Client"
          : null;
      if (!normalized || !VALID_PROJECT_KINDS.has(normalized)) {
        throw new Error("Invalid projectKind. Must be 'Personal', 'Client', or null.");
      }
      fields.projectKind = normalized;
    } else {
      throw new Error("'projectKind' must be a string or null.");
    }
  }

  if (args.targetDeadline !== undefined) {
    if (args.targetDeadline === null || args.targetDeadline === "") {
      fields.targetDeadline = null;
    } else if (typeof args.targetDeadline === "string") {
      const trimmed = args.targetDeadline.trim();
      let iso = trimmed;
      if (/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) {
        iso = `${trimmed}T12:00:00Z`;
      }
      const parsed = Date.parse(iso);
      if (Number.isNaN(parsed)) {
        throw new Error(`Invalid targetDeadline '${args.targetDeadline}'. Use YYYY-MM-DD or ISO-8601.`);
      }
      fields.targetDeadline = new Date(parsed).toISOString().replace(/\.\d{3}Z$/, "Z");
    } else {
      throw new Error("'targetDeadline' must be an ISO date string or null.");
    }
  }

  if (args.musicalKey !== undefined) {
    if (args.musicalKey === null) {
      fields.musicalKey = null;
    } else if (typeof args.musicalKey === "string") {
      const trimmed = args.musicalKey.trim();
      fields.musicalKey = trimmed || null;
    } else {
      throw new Error("'musicalKey' must be a string or null.");
    }
  }

  if (Object.keys(fields).length === 0) {
    throw new Error("Provide at least one field to update.");
  }

  return fields;
}

function applyMutationToSnapshot(snapshot, mutation) {
  const projects = snapshot.projects || [];
  if (!Array.isArray(snapshot.dailyFocus)) {
    snapshot.dailyFocus = [];
  }

  switch (mutation.tool) {
    case "update_project": {
      const project = findProjectForMutation(projects, mutation);
      const fields = mutation.fields || {};
      if ("stage" in fields) {
        if (project.stage !== fields.stage) {
          project.stageChangedAt = mutation.timestamp;
        }
        project.stage = fields.stage;
      }
      if ("completionPercent" in fields) project.completionPercent = fields.completionPercent;
      if ("nextMove" in fields) project.nextMove = fields.nextMove;
      if ("notes" in fields) project.notes = fields.notes;
      if ("isFavourite" in fields) project.isFavourite = fields.isFavourite;
      if ("rating" in fields) project.rating = fields.rating;
      if ("priority" in fields) project.priority = fields.priority;
      if ("clientName" in fields) project.clientName = fields.clientName;
      if ("projectKind" in fields) project.projectKind = fields.projectKind;
      if ("targetDeadline" in fields) project.targetDeadline = fields.targetDeadline;
      if ("musicalKey" in fields) project.musicalKey = fields.musicalKey;
      return project;
    }

    case "add_todo": {
      const project = findProjectForMutation(projects, mutation);
      if (!Array.isArray(project.todos)) project.todos = [];
      project.todos.push({
        title: mutation.title,
        isCompleted: false,
        createdAt: mutation.timestamp,
      });
      return project;
    }

    case "complete_todo": {
      const project = findProjectForMutation(projects, mutation);
      if (!Array.isArray(project.todos)) project.todos = [];
      const todo = findByTitle(project.todos, mutation.title, "todo");
      todo.isCompleted = Boolean(mutation.completed);
      return project;
    }

    case "delete_todo": {
      const project = findProjectForMutation(projects, mutation);
      if (!Array.isArray(project.todos)) project.todos = [];
      const idx = project.todos.findIndex(
        (t) => t.title.toLowerCase() === mutation.title.toLowerCase()
      );
      if (idx === -1) {
        throw new Error(`Todo '${mutation.title}' not found on '${project.name}'.`);
      }
      project.todos.splice(idx, 1);
      return project;
    }

    case "add_daily_focus": {
      const item = {
        title: mutation.title,
        projectName: mutation.projectName ?? null,
        relativePath: mutation.relativePath ?? null,
        isCompleted: false,
        createdAt: mutation.timestamp,
        completedAt: null,
      };
      snapshot.dailyFocus.push(item);
      return item;
    }

    case "complete_daily_focus": {
      const item = findByTitle(snapshot.dailyFocus, mutation.title, "daily focus item");
      item.isCompleted = Boolean(mutation.completed);
      item.completedAt = item.isCompleted ? mutation.timestamp : null;
      return item;
    }

    default:
      throw new Error(`Unsupported mutation tool: ${mutation.tool}`);
  }
}

async function persistWrite(env, snapshot, mutation) {
  const [pending, writeLog] = await Promise.all([
    loadPending(env),
    loadWriteLog(env),
  ]);

  pending.push(mutation);

  const logEntry = {
    id: mutation.id,
    timestamp: mutation.timestamp,
    tool: mutation.tool,
    projectName: mutation.projectName ?? null,
    relativePath: mutation.relativePath ?? null,
    summary: summarizeMutation(mutation),
  };
  writeLog.push(logEntry);
  if (writeLog.length > MAX_WRITE_LOG_ENTRIES) {
    writeLog.splice(0, writeLog.length - MAX_WRITE_LOG_ENTRIES);
  }

  console.log(JSON.stringify({ event: "mcp_write", ...logEntry }));

  await Promise.all([
    env.BACKSTAGE_KV.put(SNAPSHOT_KV_KEY, JSON.stringify(snapshot)),
    env.BACKSTAGE_KV.put(PENDING_KV_KEY, JSON.stringify(pending)),
    env.BACKSTAGE_KV.put(WRITE_LOG_KV_KEY, JSON.stringify(writeLog)),
  ]);
}

function summarizeMutation(mutation) {
  switch (mutation.tool) {
    case "update_project":
      return `Updated ${Object.keys(mutation.fields || {}).join(", ")}`;
    case "add_todo":
      return `Added todo: ${mutation.title}`;
    case "complete_todo":
      return `${mutation.completed ? "Completed" : "Reopened"} todo: ${mutation.title}`;
    case "delete_todo":
      return `Deleted todo: ${mutation.title}`;
    case "add_daily_focus":
      return `Added daily focus: ${mutation.title}`;
    case "complete_daily_focus":
      return `${mutation.completed ? "Completed" : "Reopened"} daily focus: ${mutation.title}`;
    default:
      return mutation.tool;
  }
}

function findProject(projects, rawQuery) {
  const query = (rawQuery || "").trim().toLowerCase();
  if (!query) return null;

  return (
    projects.find((p) => (p.relativePath || "").toLowerCase() === query) ||
    projects.find((p) => p.name.toLowerCase() === query) ||
    projects.find((p) => p.name.toLowerCase().includes(query)) ||
    projects.find((p) => (p.relativePath || "").toLowerCase().includes(query)) ||
    null
  );
}

function requireProject(projects, rawQuery) {
  const query = requireNonEmptyString(rawQuery, "project");
  const exact =
    projects.find((p) => (p.relativePath || "").toLowerCase() === query.toLowerCase()) ||
    projects.find((p) => p.name.toLowerCase() === query.toLowerCase());
  if (exact) return exact;

  const partials = projects.filter(
    (p) =>
      p.name.toLowerCase().includes(query.toLowerCase()) ||
      (p.relativePath || "").toLowerCase().includes(query.toLowerCase())
  );
  if (partials.length === 1) return partials[0];
  if (partials.length > 1) {
    const names = partials.slice(0, 5).map((p) => p.name).join(", ");
    throw new Error(`Ambiguous project '${query}'. Matches: ${names}`);
  }
  throw new Error(`Project '${query}' not found.`);
}

function findProjectForMutation(projects, mutation) {
  if (mutation.relativePath) {
    const byRel = projects.find((p) => p.relativePath === mutation.relativePath);
    if (byRel) return byRel;
  }
  if (mutation.projectName) {
    const byName = projects.find(
      (p) => p.name.toLowerCase() === mutation.projectName.toLowerCase()
    );
    if (byName) return byName;
  }
  throw new Error(`Project '${mutation.projectName || mutation.relativePath}' not found.`);
}

function findByTitle(items, rawTitle, label) {
  const needle = rawTitle.trim().toLowerCase();
  const exact = items.find((item) => item.title.trim().toLowerCase() === needle);
  if (exact) return exact;

  const partials = items.filter((item) => item.title.toLowerCase().includes(needle));
  if (partials.length === 1) return partials[0];
  if (partials.length > 1) {
    throw new Error(
      `Multiple ${label}s match '${rawTitle}': ${partials.map((i) => i.title).join(", ")}`
    );
  }
  throw new Error(`No ${label} matched '${rawTitle}'.`);
}

function requireNonEmptyString(value, fieldName) {
  if (typeof value !== "string" || !value.trim()) {
    throw new Error(`'${fieldName}' must be a non-empty string.`);
  }
  return value.trim();
}

function compactProjectSummary(p) {
  const openTodos = (p.todos || []).filter((t) => !t.isCompleted).length;
  const exports = p.exports || [];
  const versions = p.versions || [];
  return {
    name: p.name,
    relativePath: p.relativePath,
    stage: p.stage,
    stageChangedAt: p.stageChangedAt || null,
    completionPercent: typeof p.completionPercent === "number" ? p.completionPercent : null,
    sparkRating: p.sparkRating || 0,
    rating: p.rating || null,
    priority: p.priority || null,
    isFavourite: Boolean(p.isFavourite),
    bpm: p.bpm ?? null,
    key: p.musicalKey || p.key || null,
    nextMove: p.nextMove || null,
    openTodosCount: openTodos,
    hasNotes: Boolean(p.notes && p.notes.trim().length > 0),
    exportsCount: exports.length,
    latestExport: exports[0] || null,
    latestVersion: versions[0] || null,
    creationDate: p.creationDate || null,
    latestModification: p.latestModification || null,
    activity: p.activity || null,
  };
}

function parseBoundIso(raw, isUpperBound) {
  if (!raw || typeof raw !== "string") return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;
  if (/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) {
    return isUpperBound ? `${trimmed}T23:59:59Z` : `${trimmed}T00:00:00Z`;
  }
  return trimmed;
}

async function loadSnapshot(env) {
  const raw = await env.BACKSTAGE_KV.get(SNAPSHOT_KV_KEY);
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

async function loadPending(env) {
  const raw = await env.BACKSTAGE_KV.get(PENDING_KV_KEY);
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

async function loadWriteLog(env) {
  const raw = await env.BACKSTAGE_KV.get(WRITE_LOG_KV_KEY);
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

function isAuthorized(request, expectedToken) {
  if (!expectedToken || typeof expectedToken !== "string") return false;
  const auth = request.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return false;
  const provided = auth.slice(7).trim();
  return constantTimeEqual(provided, expectedToken);
}

function constantTimeEqual(a, b) {
  const encoder = new TextEncoder();
  const aBytes = encoder.encode(a);
  const bBytes = encoder.encode(b);
  if (aBytes.length !== bBytes.length) return false;
  let diff = 0;
  for (let i = 0; i < aBytes.length; i++) {
    diff |= aBytes[i] ^ bBytes[i];
  }
  return diff === 0;
}

function clampInt(value, fallback, min, max) {
  if (typeof value !== "number" || !Number.isFinite(value)) return fallback;
  return Math.max(min, Math.min(max, Math.trunc(value)));
}

function compareIsoDesc(a, b) {
  if (!a && !b) return 0;
  if (!a) return 1;
  if (!b) return -1;
  return b.localeCompare(a);
}

function jsonRpcResult(id, result) {
  return { jsonrpc: "2.0", id, result };
}

function jsonRpcError(id, code, message) {
  return { jsonrpc: "2.0", id, error: { code, message } };
}

function jsonResponse(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "Content-Type": "application/json", ...corsHeaders() },
  });
}

function mcpJsonResponse(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      "Content-Type": "application/json",
      ...corsHeaders(),
    },
  });
}

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS",
    "Access-Control-Allow-Headers":
      "Content-Type, Authorization, MCP-Protocol-Version, Mcp-Session-Id",
  };
}
