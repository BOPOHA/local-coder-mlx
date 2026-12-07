# Results: 2026-12-06

Hardware: M1 Max, 32 GB, macOS 27. oMLX 0.8.5 wheel, Python 3.13, OpenCode
2.2.7. Server: `make qwen4`, 26 GB memory guard, 2 GB hot cache, 50 GB SSD
cache, one concurrent request. `sudo sysctl iogpu.wired_limit_mb=27000` was set
before the tests.

Each test is one run, not a benchmark. Token counts are cumulative across all
OpenCode steps.

| Test | Model | Time | Steps / tools | Output tokens | Verify |
| --- | --- | ---: | ---: | ---: | --- |
| 01-pomodoro | Qwen3-Coder-30B-A3B 4-bit | 50 s | 2 / 1 | 1,227 | Pass |
| 01-pomodoro | Qwen4-35B-A3B oQ3e MTP | 57 s | 2 / 1 | 1,444 | Pass |
| 02-notes | Qwen3-Coder-30B-A3B 4-bit | 59 s | 4 / 3 | 1,601 | Pass |
| 02-notes | Qwen4-35B-A3B oQ3e MTP | 38 s | 2 / 3 | 2,233 | Pass |
| 03-todo | Qwen3-Coder-30B-A3B 4-bit | DNF, about 12 min | 14 / 14 | 2,825+ | Fail: syntax error |
| 03-todo | Qwen4-35B-A3B oQ3e MTP | 51 s | 3 / 4 | 2,840 | Pass |

Qwen3-Coder was stopped in test 3 after more than ten minutes. It kept trying
to repair an unterminated string literal in `todo.py`. The partial output is in
`runs/20261206-qwen3coder/Qwen3-Coder-30B-A3B-Instruct-4bit/03-todo/`.

The run directories are ignored by git. The full write-up, prompts, memory and
KV-cache numbers are in the blog post `2026-12-06-omlx-qwen4-metal-opencode.md`.

## DevOps test: 2026-12-07

`04-cloudfront-wp` uses a sanitized Terragrunt/CloudFront/WAF fixture. The
fixture contains only `example.com`, documentation-range account IDs, and no
production IPs or secrets. The model writes the site values, optional WAF, and
deploy notes; the verifier checks the configuration and runs
`terraform validate`.

| Model | Time | Result |
| --- | ---: | --- |
| Qwen3-Coder-30B-A3B 4-bit | DNF, about 14 min | Fail: `long_ttl_paths` missing; WAF still had validation errors |
| Qwen4-35B-A3B oQ3e MTP | 71 s | Pass: `terraform validate`, 4 steps / 7 tool calls |

Qwen3-Coder was stopped after repeated attempts to repair the WAF. Qwen4
passed. Because both models did not pass, the blog post was not updated with
this test.

## Sampling follow-up: 2026-12-07

The Qwen3-Coder OpenCode entry now sets `temperature: 0.7`, `top_p: 0.8`,
`top_k: 20`, `repetition_penalty: 1.05`, and `repetition_context_size: 128`.
An oMLX trace log confirmed that a real OpenCode request contained all five
values. The earlier runs did not set the first three, so their actual provider
defaults are unknown.

| Test | Run | Time | Steps / tools | Result |
| --- | --- | ---: | ---: | --- |
| 03-todo | baseline (sampling unset) | about 12 min | 14 / 14 | Fail: syntax error |
| 03-todo | temp 0.7, run 1 | about 13 min | 59 / 76 | Fail: unit tests |
| 03-todo | temp 0.7, run 2 | 601 s | 40 / 40 | Fail: unit tests |
| 04-cloudfront-wp | baseline (sampling unset) | about 14 min | 46 / 49 | Fail: missing TTL values and invalid WAF |
| 04-cloudfront-wp | temp 0.7, run 1 | 900 s | 41 / 40 | Fail: WAF validation |
| 04-cloudfront-wp | temp 0.7, run 2 | 901 s | 12 / 11 | Fail: README missing, WAF invalid |

All four follow-up runs failed. The explicit sampling values did not fix
either task. Tool-call counts varied, but completion did not improve, which
points to model tool-use/debugging behavior rather than greedy decoding alone.