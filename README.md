<div align="center">

# Muga

**See the line before you cross it.**

A notch-native usage monitor for AI coding assistants.
A black slab moulded into your screen edge that tells you the truth about what your agents are doing.

macOS 26+ · Free · Open source · No account, no telemetry, no network calls

<img src="docs/demo.gif" width="760" alt="Muga demo">

</div>

---

## What it is

A slab moulded into the right edge of your display — the same S-curve profile the MacBook notch
uses where it meets the menu bar. It carries:

- a **ring** whose colour encodes headroom, green through red
- a **context-window meter**, so you know before a compaction hits
- a **burn sparkline** of the current 5-hour window
- **session cost** and a **reset countdown**

Hover a ring for limit bars. Click to pin a panel with the analytics.

## Why another one of these

There are a lot of these. `ccusage` is excellent. CodexBar covers 69 providers. If you want a
number in a terminal, use those.

Muga exists for two reasons.

### It gets the numbers right

Reverse-engineering the Claude Code binary turned up something better than any estimate: the
**statusline payload already carries the CLI's own parsed rate-limit figures**, taken from the
`anthropic-ratelimit-unified-*` response headers on every turn. A statusline command is a
documented first-party extension point, so reading it needs no credential, no undocumented
endpoint, and no terms-of-service exposure — and it is the same number `/usage` prints.

Muga installs a statusline shim that **chains** to whatever you already had, then reads those
figures directly. Percentages are marked *reported*, not estimated.

Where that isn't available, it falls back to a local estimate — and is honest about it. Building
this turned up several ways the obvious implementation gets the numbers wrong, all documented
with measurements in [DATA.md](DATA.md):

- **Deduplicate keeping the LAST record per `requestId`.** Claude Code rewrites a record when a
  turn finishes; only `output_tokens` changes. Keeping the first copy undercounts output by
  **294%**, and output is the expensive half of the bill.
- **Never show `input_tokens` as "tokens in".** It is a streaming snapshot. Over one measured week
  it summed to 316,612 against 1,060,458,218 of actual input traffic — off by ~3,350×.
- **Price the 5-minute and 1-hour ephemeral caches separately.** The 1-hour rate is 1.6× higher.
- **Count subagents.** They were **62%** of all tokens on the corpus this was built against.
- **A percentage needs a real denominator.** Providers do not publish plan ceilings, so an
  estimate is a comparison against your own history, not a share of a limit. Muga treats a `429`
  as a direct ceiling observation, rejects ones that arrive during ordinary-sized windows as
  transient throttles, never counts a `529` (that is service overload, not your quota), and
  clamps — so it can never claim you exceeded a limit you never hit.

### It shows things nothing else does

All verified against a real 2.4 GB corpus:

| | |
|---|---|
| **Named subagent spend** | `general-purpose` cost $274 across 2,903 turns. Subagents are the majority of spend and every other tool leaves them anonymous. |
| **Cost per skill** | Which of your skills is expensive. Appears in no other tool. |
| **Thinking-token share** | 35% of output was reasoning, costing $69. |
| **Tool error rates** | `WebFetch` fails 18% across 1,118 calls. Needs *both* record types — the call is on the assistant record, the failure comes back on a user record — so a reader that parses only assistant turns reports 0% forever. |
| **Context-window pressure** | Live, from the CLI itself. |
| **Rate-limit and overload counts** | How often you were actually throttled. |
| **Cost per git branch** | What a feature cost before it merged. |

Cost figures are API-equivalent estimates, not your bill, and are labelled that way.

## Privacy

The slab sets `sharingType = .none`, so it is **excluded from screenshots, screen recordings and
screen shares**. Your usage and spend are not visible when you present.

Muga reads only local files your own tools already write. It makes no network requests.

## Install

```sh
brew install --cask ark-232/tap/muga
```

Or from source:

```sh
git clone https://github.com/ark-232/muga
cd muga
./scripts/make-app.sh release
open build/Muga.app
```

Then open Settings and install the statusline hook for exact figures. It chains to your existing
statusline and can be removed cleanly.

## Placement

Right edge, left edge, or hanging beside the notch. Optional minimise to a sliver that reveals on
hover. Works on Macs without a notch.

## Diagnostics

```sh
swift run muga-cli diagnose
```

Reports what the engine actually sees — file counts, parse throughput, token totals, per-model
cost, and the full insight breakdown. Counts and shapes only, never prompt content or
credentials. Include its output in bug reports.

## Development

```sh
swift build           # engine + app
swift test            # 38 tests, Swift Testing
swift run muga-cli    # diagnostics
./build/Muga.app/Contents/MacOS/Muga --render <dir>       # component sheets
./build/Muga.app/Contents/MacOS/Muga --export-icon <dir>  # iconset for iconutil
```

`MugaKit` is the engine: pure logic, no AppKit, fully testable. `muga` is the app.
`muga-statusline` is the shim. `muga-cli` is the headless companion.

Design decisions and their measurements are in [DESIGN.md](DESIGN.md) and [DATA.md](DATA.md).

## Name

Basque, "limit" or "boundary" — including the mathematical sense. Pronounced *MOO-gah*.

## Licence

MIT.
