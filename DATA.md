# Verified data sources

Everything here was confirmed by inspection on macOS 26.6.2, 2026-08-27, against a live
corpus (2.4 GB, 1,742 transcripts). Where this contradicts a blog post or another tool's
README, trust this file and re-verify before changing it.

## Claude Code transcripts

Root: `~/.claude/projects/<encoded-cwd>/`

The path layout is **deeper and more irregular than commonly documented**. Three shapes exist:

```
<project>/<session-uuid>.jsonl                                        # main session
<project>/<session-uuid>/subagents/agent-<id>.jsonl                   # subagent
<project>/<session-uuid>/subagents/workflows/<wf-id>/agent-<id>.jsonl # workflow agent
```

**The corpus is dominated by subagents: 1,705 subagent files against 37 main-session files.**
Any reader that globs a fixed depth, or assumes one file per session, will miss ~98% of the
tokens. Walk recursively.

`<encoded-cwd>` is the working directory with `/` replaced by `-`
(`-Users-enriqueoti-Farwatch`), which is what makes per-project attribution nearly free.

### Assistant record

Top-level keys:
`agentId, attributionAgent, cwd, effort, entrypoint, gitBranch, isSidechain, message,
parentUuid, requestId, sessionId, slug, timestamp, type, userType, uuid, version`

`agentId` / `attributionAgent` / `isSidechain` let us attribute spend to subagents
specifically. No competing tool surfaces this.

`message` keys:
`content, diagnostics, id, model, role, stop_details, stop_reason, stop_sequence, type, usage`

`message.model` is the exact identifier, e.g. `claude-sonnet-5`, `claude-opus-4-8`,
`claude-fable-5`, `claude-haiku-4-5-20251001`. Some carry a date suffix and some do not, so
family bucketing must tolerate both.

### `message.usage` — confirmed

| Key | Type | Notes |
|---|---|---|
| `input_tokens` | Int | **Unreliable.** Observed `2` on a real turn. Streaming snapshot, rarely patched. |
| `output_tokens` | Int | Reliable in practice. |
| `cache_creation_input_tokens` | Int | Reliable. Flat total. |
| `cache_read_input_tokens` | Int | Reliable. Usually the dominant number (45,811 vs 2 fresh input on a sampled turn). |
| `cache_creation` | Object | `{ephemeral_1h_input_tokens, ephemeral_5m_input_tokens}` |
| `output_tokens_details` | Object | `{thinking_tokens}` |
| `server_tool_use` | Object | `{web_fetch_requests, web_search_requests}` |
| `iterations` | Array | |
| `service_tier`, `speed`, `inference_geo` | String | |

Two of these are not in any competitor's data model and both matter:

- **`cache_creation` splits 1-hour from 5-minute ephemeral writes.** They are priced
  differently (roughly 2× vs 1.25× base input). Summing only the flat
  `cache_creation_input_tokens` produces a materially wrong cost. Price the split.
- **`output_tokens_details.thinking_tokens`** separates reasoning from answer output, so the
  expanded panel can show "of 495 output, 300 was thinking" — a real insight, free.

Because `input_tokens` is unreliable, the headline "tokens in" figure must be
`cache_read + cache_creation + input`, presented as total input traffic, not the raw
`input_tokens` field. Dedup by `requestId` before summing.

## `~/.claude/stats-cache.json`

Claude-Code-maintained rollup. Keys: `dailyActivity, dailyModelTokens, firstSessionDate,
hourCounts, lastComputedDate, longestSession, modelUsage, totalMessages, totalSessions, version`
(currently `version: 4`).

- `modelUsage[<model>]` → `{inputTokens, outputTokens, cacheReadInputTokens,
  cacheCreationInputTokens, webSearchRequests, costUSD, contextWindow, maxOutputTokens}`.
  **camelCase here, snake_case in the transcripts.** `costUSD` is `0` for subscription users,
  so we compute cost ourselves.
- `dailyModelTokens` is a **list**, not a dict: `[{date, tokensByModel:{model:tokens}}]`.
- `dailyActivity` is a **list**: `[{date, messageCount, sessionCount, toolCallCount}]`.
- `hourCounts` is a dict of hour-of-day → count. Directly useful for the forecaster: it
  encodes when this user actually works.

**It goes stale.** Observed `lastComputedDate: 2026-07-11` while the live corpus had activity
through 2026-08-27. Treat it as a cheap warm-start for historical charts only; never as the
live number.

## Codex

`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`. 59 files on this machine, newest 2026-05-06.

Line shape: `{timestamp, type, payload}` where `type` ∈ `session_meta`, `event_msg`,
`response_item`.

`payload.info` carries `total_token_usage` and `last_token_usage`, each
`{input_tokens, cached_input_tokens, output_tokens, reasoning_output_tokens, total_tokens}`.

Same staleness pathology as Claude: observed `input_tokens: 0` alongside `total_tokens: 73754`.
Trust `total_tokens`.

`payload.rate_limits` exists as a key but was **null** in the sampled session. It is populated
only in newer CLI versions and once limits have been reported, so the reader must handle null
and fall back rather than assuming presence.

`~/.codex/auth.json` exists (mode 600). **Do not read it.** Use `codex app-server` JSON-RPC.

### Testing caveat

Codex data on this machine is ~4 months stale, so the Codex ring cannot be validated against
live local data during development. Build it against recorded fixtures and verify with a fresh
Codex session before shipping that provider.

## Deduplication: last write wins (verified, and most tools get this wrong)

Claude Code writes an assistant record **more than once per request**. A record is emitted
mid-stream and rewritten when the turn completes. Measured over a 7-day window on this machine:

- 22,111 assistant records carrying only **8,965 unique `requestId`s**
- 7,160 of those 8,965 requests appeared more than once
- 5,935 requests had a first copy that differed from the last copy

Only `output_tokens` changes between copies. `input_tokens`, `cache_creation_input_tokens` and
`cache_read_input_tokens` are settled at the first write. A real example:

```
requestId req_011CeS4j4w9yu4JwBbttvHPn
  first:  input 2, output   2, cacheWrite 39847, cacheRead 0
  last:   input 2, output 115, cacheWrite 39847, cacheRead 0
```

Totals for the same window under each strategy:

| metric | first-wins | last-wins | delta |
|---|---|---|---|
| input | 318,682 | 318,682 | 0% |
| output | 2,179,009 | **8,579,960** | **+294%** |
| cache write | 43,996,734 | 43,996,734 | 0% |
| cache read | 1,119,857,708 | 1,119,857,708 | 0% |

**Keeping the first occurrence undercounts output tokens by roughly 4x**, and output is the
expensive side of the ledger (5x input on every Anthropic model). Any tool that skips a
`requestId` on sight is under-reporting cost substantially.

Cross-checked against `ccusage@latest` over the same window: it reported 4,929,236 output
tokens, sitting between the first-wins (2.18M) and last-wins (8.58M) figures — its composite
`messageId:requestId` key lets some duplicates through while collapsing others. Muga's figure
after the fix was 7,717,943 for a marginally narrower rolling window.

Consequence for the reader: a request cannot be known to be final until the file ends, so the
rollup buffers `[requestId: record]` and aggregates afterwards rather than streaming-skipping.
Memory cost is trivial (~9k small structs per week of history).

## Measured performance

Release build, M4 Pro, 7-day window: **305 files, 264 MB, parsed in 2.6 s (98 MB/s)**, 7,930
unique requests. Directory discovery over the full tree takes 0.03 s. A full-corpus scan
(2.4 GB) therefore costs roughly 25 s, which is why startup uses a cached rollup and only
rescans incrementally.

## What the real numbers show (7 days, this machine)

Worth stating because it justifies several product decisions:

- Raw `input_tokens` summed to **316,612** while true input traffic was **1,060,458,218** — the
  field understates reality by a factor of ~3,350. Showing it as "tokens in" would be absurd.
- **Cache hit rate 96.2%.** Cache reads dominate everything else by two orders of magnitude.
- **Subagents accounted for 62% of all tokens.** No competing tool surfaces this.
- 1-hour ephemeral cache writes were 12.4M of 39.9M total writes, and they cost 1.6x the
  5-minute rate, so the split is real money rather than a rounding detail.
- Thinking tokens were 2.67M of 7.72M output — about a third of output spend.

## Codex: the same staleness pathology, in a different field

Verified against the 59 rollout files on this machine. A real `token_count` event:

```json
{"timestamp":"2026-05-06T17:48:09.219Z","type":"event_msg",
 "payload":{"type":"token_count","rate_limits":null,
   "info":{"model_context_window":...,
     "last_token_usage":{...},
     "total_token_usage":{"input_tokens":0,"cached_input_tokens":0,
                          "output_tokens":0,"reasoning_output_tokens":0,
                          "total_tokens":73754}}}}
```

Two things to handle:

1. **`rate_limits` is `null`** on older CLI builds and before the service has reported limits.
   Its presence is the only route to a `.reported` (rather than estimated) percentage, so the
   reader treats absence as normal and falls back rather than erroring.
2. **Every component field is `0` while `total_tokens` is populated.** A reader that builds its
   counts from the components reports zero usage for a session that clearly had some. When the
   components sum to zero and the total does not, Muga attributes the whole total to input and
   makes no attempt to invent a split.

`total_token_usage` is cumulative per session, so only the newest event is read. Summing every
event would multiply-count the entire conversation.

`~/.codex/auth.json` exists (mode 600) and is deliberately never read.
