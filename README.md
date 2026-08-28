# Muga

**See the line before you cross it.**

A notch-native usage monitor for AI coding assistants. One ring per provider, hanging beside
the MacBook notch. Hover to peek, click for session and weekly limits, per-model breakdown,
live token counts, and cost.

Free, open source, macOS 26+.

---

## Why another one of these

There are a lot of these. `ccusage` is excellent and does 43k downloads a week; CodexBar covers
69 providers. If you want a number in a terminal, use those.

Muga exists for two reasons.

**It is built to be looked at.** The motion is the point: springs rather than keyframes, a
transform origin anchored to the pill's own rect, counters throttled so they read as alive
rather than jittery, and nothing animating at all when nothing is happening.

**It is careful about being correct.** Building it turned up several ways the obvious
implementation gets the numbers wrong. Those are documented in [DATA.md](DATA.md) with the
measurements behind them. The short version:

- **Deduplicate keeping the last record per `requestId`, not the first.** Claude Code rewrites a
  record when a turn finishes. Only `output_tokens` changes. Keeping the first copy undercounts
  output by **294%**, and output is the expensive half of the bill.
- **Never show `input_tokens` as "tokens in".** It is a streaming snapshot. Over one measured
  week it summed to 316,612 against 1,060,458,218 of actual input traffic — off by a factor
  of ~3,350.
- **Price the 5-minute and 1-hour ephemeral caches separately.** The 1-hour rate is 1.6x higher.
  Collapsing them misprices every long session.
- **Weight cache reads down when gauging a session.** They are a tenth the price and 96% of the
  volume; counting them at face value makes the gauge meaningless.
- **Count subagents.** They were **62%** of all tokens on the corpus this was built against, and
  are invisible in every other tool I compared with.

## Honesty about the numbers

Anthropic does not publish per-plan token ceilings, so no tool reading local files can know your
true percentage. Muga infers one from your own history (the 90th percentile of completed
sessions, in cache-weighted tokens) and **says so**: estimated values draw a dashed ring track
and carry a `~` prefix. Server-reported values, which Codex supplies directly, draw a solid
track and no tilde.

You will not find a confident-looking number here that is secretly a guess.

## What it reads

Local files your assistants already write, and nothing else:

| Provider | Source |
|---|---|
| Claude Code | `~/.claude/projects/**/*.jsonl`, `~/.claude/stats-cache.json` |
| Codex | `~/.codex/sessions/**/rollout-*.jsonl` |

It does **not** read `~/.codex/auth.json`, does not touch the Keychain, and makes no network
requests. Anthropic's February 2026 terms prohibit third-party use of subscription OAuth
credentials outside Claude Code and claude.ai; the exact-percentage endpoint requires exactly
those credentials, so it is not part of the default build.

## Install

```sh
git clone https://github.com/ark-232/muga
cd muga
./scripts/make-app.sh release
open build/Muga.app
```

Requires macOS 26 and Xcode 26. Works on Macs without a notch: the pill docks under the menu
bar instead.

## Diagnostics

```sh
swift run muga-cli diagnose
```

Reports what the engine actually sees — file counts, parse throughput, token totals, per-model
cost. Prints counts and shapes only, never prompt content or credentials. Include its output in
bug reports.

## Development

```sh
swift build          # engine + app
swift test           # 25 tests, Swift Testing
swift run muga-cli   # diagnostics
./scripts/build-pricing-table.py --output Sources/MugaKit/Pricing/model-prices.json
```

`MugaKit` is the engine: pure logic, no AppKit, fully testable. `muga` is the app. `muga-cli` is
the headless companion.

## Name

Basque, "limit" or "boundary" — including the mathematical sense. Pronounced *MOO-gah*.

## Licence

MIT.
