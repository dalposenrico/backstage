# goodvibrations HQ → Grok Bot MCP (Cloudflare Worker + Mac Sync)

This folder lets **Grok Bot** query your `goodvibrations HQ` studio library, notes, metadata, todos, and daily focus tasks **24/7 — even when your Mac is asleep or powered off**.

- **Cloud side (`worker/`):** Zero-dependency Cloudflare Worker + Cloudflare KV (Free tier) speaking Streamable HTTP MCP over `/mcp`, plus `/sync` for uploads.
- **Mac side (`sync/`):** Zero-dependency Python 3 script that builds a sanitized snapshot from `~/Library/Application Support/Backstage/*.json` (relative paths only, no absolute `/Users/...` paths, no audio files) and pushes it whenever your Mac is awake.

---

## 1. Deploy the Cloudflare Worker (Free Tier)

From `grok-mcp/worker/`:

```bash
cd grok-mcp/worker
npx wrangler login
npx wrangler kv namespace create BACKSTAGE_KV
```

Copy the `id` printed by `wrangler kv namespace create` into `grok-mcp/worker/wrangler.toml`, replacing `REPLACE_WITH_YOUR_KV_NAMESPACE_ID`.

Generate two strong random tokens (keep `SYNC_TOKEN` separate from `MCP_TOKEN`):

```bash
openssl rand -hex 32   # use for SYNC_TOKEN
openssl rand -hex 32   # use for MCP_TOKEN
```

Store them as encrypted Worker secrets and deploy:

```bash
npx wrangler secret put SYNC_TOKEN
npx wrangler secret put MCP_TOKEN
npx wrangler deploy
```

Wrangler will print your permanent HTTPS URL, e.g.:
`https://goodvibrations-mcp.<your-subdomain>.workers.dev`

Verify it's live:

```bash
curl https://goodvibrations-mcp.<your-subdomain>.workers.dev/health
```

---

## 2. Configure & Test Mac Snapshot Sync

First do a dry-run on your Mac (no network upload):

```bash
python3 grok-mcp/sync/sync_snapshot.py --dry-run
```

Save your Worker URL and `SYNC_TOKEN` locally (stored outside git at `~/.config/goodvibrations-grok-sync/config.json` with `0600` permissions) and run your first sync:

```bash
python3 grok-mcp/sync/sync_snapshot.py --init-config "https://goodvibrations-mcp.<your-subdomain>.workers.dev" "<YOUR_SYNC_TOKEN>"
python3 grok-mcp/sync/sync_snapshot.py
```

### Optional: Auto-sync in the background while your Mac is awake

```bash
cp grok-mcp/sync/com.enricodalpos.goodvibrations-grok-sync.plist.template ~/Library/LaunchAgents/com.enricodalpos.goodvibrations-grok-sync.plist
launchctl load -w ~/Library/LaunchAgents/com.enricodalpos.goodvibrations-grok-sync.plist
```

This checks every 60 seconds and only uploads when your data actually changes.

---

## 3. Connect to Grok Bot

1. Open **`grok.com/connectors`** → **New Connector** → **Custom** (or run `grok mcp add --transport http --name goodvibrations --url https://goodvibrations-mcp.<your-subdomain>.workers.dev/mcp`).
2. Enter:
   - **URL:** `https://goodvibrations-mcp.<your-subdomain>.workers.dev/mcp`
   - **Auth / Bearer Token:** `<YOUR_MCP_TOKEN>`
3. Grok Bot will discover these tools:
   - **Read:** `get_studio_summary`, `get_current_session`, `search_projects`, `get_project_details`, `list_open_todos`, `list_daily_focus`
   - **Write:** `update_project`, `add_todo`, `complete_todo`, `delete_todo`, `add_daily_focus`, `complete_daily_focus`

Write calls are logged with timestamps, applied immediately to the Worker snapshot, and queued in `pending:v1` so the Mac sync script applies them (either live via `GrokInboxApplier` while `goodvibrations HQ` is open, or directly on disk when closed) and acknowledges their IDs on the next `/sync` without losing concurrent edits.
