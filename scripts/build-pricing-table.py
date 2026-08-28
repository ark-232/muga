#!/usr/bin/env python3
"""Distil LiteLLM's 2 MB, 3,365-entry price list into the compact table Muga bundles.

Upstream carries every model on every cloud (bedrock, vertex, regional mirrors). We ship
only provider-native Anthropic and OpenAI entries, and only the fields our cost maths uses.
Result is ~40 KB instead of 2 MB, with no runtime dependency on GitHub being reachable.

    ./scripts/build-pricing-table.py [--url URL] -o Sources/MugaKit/Pricing/model-prices.json
"""
import argparse, json, sys, urllib.request, datetime

UPSTREAM = "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json"
KEEP_PROVIDERS = {"anthropic", "openai"}

# Upstream field -> our field. Anything absent is simply omitted; the Swift side treats a
# missing rate as zero rather than guessing, so a new pricing dimension can't silently
# invent charges.
FIELDS = {
    "input_cost_per_token":                     "in",
    "output_cost_per_token":                    "out",
    "cache_creation_input_token_cost":          "cacheWrite",
    "cache_creation_input_token_cost_above_1hr": "cacheWrite1h",
    "cache_read_input_token_cost":              "cacheRead",
    "max_input_tokens":                         "maxInput",
    "max_output_tokens":                        "maxOutput",
}

def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default=UPSTREAM)
    ap.add_argument("--input", help="use a local copy instead of fetching")
    ap.add_argument("-o", "--output", required=True)
    args = ap.parse_args()

    if args.input:
        raw = json.load(open(args.input))
    else:
        with urllib.request.urlopen(args.url, timeout=60) as r:
            raw = json.load(r)

    # Sanity gate: a truncated or redirected download must not silently produce an empty
    # table that would render every cost as $0.00.
    if len(raw) < 500:
        print(f"refusing: upstream had only {len(raw)} entries, expected thousands", file=sys.stderr)
        return 1

    out = {}
    for name, v in raw.items():
        if not isinstance(v, dict):
            continue
        if v.get("litellm_provider") not in KEEP_PROVIDERS:
            continue
        if "/" in name:          # skip provider-prefixed duplicates
            continue
        entry = {}
        for src, dst in FIELDS.items():
            val = v.get(src)
            if isinstance(val, (int, float)):
                entry[dst] = val
        if "in" in entry or "out" in entry:
            out[name] = entry

    doc = {
        "generated":  datetime.datetime.now(datetime.UTC).isoformat(timespec="seconds"),
        "source":     args.url,
        "modelCount": len(out),
        "models":     dict(sorted(out.items())),
    }
    with open(args.output, "w") as f:
        json.dump(doc, f, indent=1, sort_keys=False)
        f.write("\n")
    print(f"wrote {len(out)} models to {args.output}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
