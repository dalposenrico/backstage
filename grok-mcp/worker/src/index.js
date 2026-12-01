const SNAPSHOT_KV_KEY = "snapshot:v1";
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
      const snapshot = await loadSnapshot(env);
      return jsonResponse({
        ok: true,
        hasSnapshot: snapshot !== null,
        syncedAt: snapshot?.syncedAt ?? null,
        projectCount: snapshot?.projects?.length ?? 0,
      });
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

  const normalized = {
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

  await env.BACKSTAGE_KV.put(SNAPSHOT_KV_KEY, JSON.stringify(normalized));

  return jsonResponse({
    ok: true,
    syncedAt: normalized.syncedAt,
    projectCount: normalized.projects.length,
    dailyFocusCount: normalized.dailyFocus.length,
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
          version: "1.0.0",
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
      "Search synced music projects by name, folder, tags, plugins, notes, next move, BPM range, musical key, stage, favourite status, or edit date range.",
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
      "Get full synced details for a specific project (metadata, stage, nextMove, notes, todos, audio exports, Ableton versions, client info).",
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
      const query = (args.project || "").trim().toLowerCase();
      if (!query) throw new Error("Missing 'project' parameter.");

      const exact =
        projects.find((p) => p.name.toLowerCase() === query) ||
        projects.find((p) => (p.relativePath || "").toLowerCase() === query);
      const partial =
        exact ||
        projects.find((p) => p.name.toLowerCase().includes(query)) ||
        projects.find((p) => (p.relativePath || "").toLowerCase().includes(query));

      if (!partial) {
        return {
          syncedAt: snapshot.syncedAt,
          found: false,
          message: `No synced project matched '${args.project}'.`,
        };
      }

      return {
        syncedAt: snapshot.syncedAt,
        found: true,
        project: partial,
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

    default:
      throw new ToolNotFoundError(`Tool not found: ${name}`);
  }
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
