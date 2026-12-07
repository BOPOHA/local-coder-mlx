#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODEL="${1:?usage: run.sh <hf-model-id> [test-name|all] [run-id]}"
FILTER="${2:-all}"
RUN_ID="${3:-$(date +%Y%m%d-%H%M%S)}"
AGENT="${OPENCODE_AGENT:-build}"
TEST_TIMEOUT="${OPENCODE_TIMEOUT:-600}"
RUN_ROOT="$ROOT/tests/opencode/runs/$RUN_ID"
MODEL_SLUG="${MODEL##*/}"
SUMMARY="$RUN_ROOT/summary.jsonl"

mkdir -p "$RUN_ROOT"
echo "Model: $MODEL"
echo "Results: $RUN_ROOT"

for prompt_file in "$ROOT"/tests/opencode/prompts/*.txt; do
    name="$(basename "$prompt_file" .txt)"
    if [ "$FILTER" != "all" ] && [ "$FILTER" != "$name" ]; then
        continue
    fi

    work="$RUN_ROOT/$MODEL_SLUG/$name"
    mkdir -p "$work"
    fixture_dir="$ROOT/tests/opencode/fixtures/$name"
    if [ -d "$fixture_dir" ]; then
        cp -R "$fixture_dir/." "$work/"
    fi
    prompt="$(<"$prompt_file")"

    echo "=== $name ($MODEL) ==="
    start=$(date +%s)
    (
        cd "$work" || exit 1
        OPENCODE_CONFIG="$ROOT/opencode.example.json" NO_COLOR=1 \
            timeout "$TEST_TIMEOUT" opencode --standalone run \
            --model "omlx/$MODEL" \
            --agent "$AGENT" \
            --format json \
            --archived \
            --title "$name-$MODEL_SLUG" \
            "$prompt" > opencode.jsonl 2> opencode.stderr
    )
    rc=$?
    end=$(date +%s)
    duration=$((end - start))

    verify_rc=0
    "$ROOT/tests/opencode/verify.sh" "$name" "$work" > "$work/verify.log" 2>&1 || verify_rc=$?

    pid="$(lsof -tiTCP:8080 -sTCP:LISTEN 2>/dev/null | head -1)"
    rss_kb=0
    if [ -n "$pid" ]; then
        rss_kb="$(ps -o rss= -p "$pid" 2>/dev/null | tr -d ' ' || echo 0)"
        [ -n "$rss_kb" ] || rss_kb=0
    fi

    python3 - "$MODEL" "$name" "$duration" "$rc" "$verify_rc" "$rss_kb" "$work" "$ROOT" <<'PY' | tee -a "$SUMMARY"
import json
import subprocess
import sys

model, name, duration, rc, verify_rc, rss_kb, work, root = sys.argv[1:]
summary_path = work + "/opencode.jsonl"
try:
    stats = json.loads(subprocess.check_output(["python3", root + "/tests/opencode/summarize.py", summary_path], text=True))
except Exception:
    stats = {}
print(json.dumps({
    "model": model,
    "test": name,
    "duration_seconds": int(duration),
    "opencode_exit": int(rc),
    "verify_exit": int(verify_rc),
    "omlx_rss_kb": int(rss_kb),
    **stats,
}))
PY
    echo "verify: $(tail -1 "$work/verify.log")"
done

echo "Summary: $SUMMARY"