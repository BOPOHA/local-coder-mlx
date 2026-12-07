#!/usr/bin/env python3
"""Summarize an OpenCode --format json event stream."""
import json
import sys

path = sys.argv[1]
steps = 0
tools = 0
input_tokens = 0
output_tokens = 0
reasoning_tokens = 0
cache_read = 0
cache_write = 0
last_text = ""

with open(path, encoding="utf-8") as f:
    for line in f:
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        if event.get("type") == "tool_use":
            tools += 1
        if event.get("type") == "text":
            last_text = (event.get("part") or {}).get("text", last_text)
        if event.get("type") != "step_finish":
            continue
        steps += 1
        tokens = (event.get("part") or {}).get("tokens") or {}
        input_tokens += tokens.get("input", 0)
        output_tokens += tokens.get("output", 0)
        reasoning_tokens += tokens.get("reasoning", 0)
        cache = tokens.get("cache") or {}
        cache_read += cache.get("read", 0)
        cache_write += cache.get("write", 0)

print(json.dumps({
    "steps": steps,
    "tool_calls": tools,
    "input_tokens": input_tokens,
    "output_tokens": output_tokens,
    "reasoning_tokens": reasoning_tokens,
    "cache_read_tokens": cache_read,
    "cache_write_tokens": cache_write,
    "last_text": last_text.strip()[:500],
}))