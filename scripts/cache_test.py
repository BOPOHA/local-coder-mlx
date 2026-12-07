"""Check that the server reuses its prompt cache between conversation turns.

Sends a ~3k-token conversation, then two follow-up turns (each extends the
previous conversation with the assistant's reply, like an agent does).
Turn 2 and 3 should show a high `cached` count and be much faster than turn 1.
Standard library only. Usage: cache_test.py HOST PORT MODEL
"""
import json
import sys
import time
import urllib.request

host, port, model = sys.argv[1:4]
url = f"http://{host}:{port}/v1/chat/completions"
base = "Cache test. " + "The quick brown fox jumps over the lazy dog near the river bank. " * 220


def call(messages):
    body = {"model": model, "max_tokens": 24, "messages": messages}
    req = urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json"})
    start = time.time()
    try:
        data = json.load(urllib.request.urlopen(req, timeout=900))
    except OSError as e:
        sys.exit(f"Server not reachable at {url} ({e}) - run 'make' or 'make qwen4' first")
    usage = data["usage"]
    cached = (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    elapsed = time.time() - start
    print(f"prompt={usage['prompt_tokens']:>5}  cached={cached:>5}  time={elapsed:5.1f}s")
    return data["choices"][0]["message"].get("content") or "", cached, elapsed


msgs = [{"role": "user", "content": base + " Reply with one short sentence about foxes."}]
reply, _, t1 = call(msgs)
msgs += [{"role": "assistant", "content": reply}, {"role": "user", "content": "Now one about dogs."}]
reply, c2, t2 = call(msgs)
msgs += [{"role": "assistant", "content": reply}, {"role": "user", "content": "And one about rivers."}]
_, c3, t3 = call(msgs)

ok = c2 > 0 and c3 > 0
print("PASS: prompt cache is reused between turns" if ok else "FAIL: no cache reuse between turns")
sys.exit(0 if ok else 1)
