# OpenCode standalone tests

These are small, local-only tasks for comparing tool-using models. Each test runs
`opencode --standalone` in a fresh directory with the default `build` agent and
the `omlx` provider from `opencode.example.json`. No files outside the run
directory are intentionally modified. Set `OPENCODE_AGENT=local` to try the
trimmed agent instead.

Start one oMLX server first (the Qwen4 target also gives both models a 2 GB hot
cache, which keeps the comparison consistent):

```sh
make qwen4
```

Then run the suite for each model:

```sh
tests/opencode/run.sh mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit
tests/opencode/run.sh mlx-community/Qwen4-35B-A3B-oQ3e-mtp
```

Run one test by name (`01-pomodoro`, `02-notes`, `03-todo`, `04-cloudfront-wp`)
with an optional shared run ID:

```sh
tests/opencode/run.sh mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit 01-pomodoro my-run
```

Results go to `tests/opencode/runs/<run-id>/<model>/<test>/`:

- `opencode.jsonl` — OpenCode event stream (tool calls, token usage, text)
- `opencode.stderr` — CLI errors, if any
- `verify.log` — deterministic checks for the requested files
- `summary.jsonl` — one line per test with duration, tokens, and oMLX RSS

`04-cloudfront-wp` is a sanitized DevOps task. Its fixture provides fictional
inputs, a provider block, shared input locals, and the Terragrunt include file.
The model writes the site values, optional WAF, and deploy notes. The verifier
checks the configuration, runs `terraform validate`, and fails if production
identifiers from the reference repository appear in the output.

The Qwen3-Coder entry in `opencode.example.json` explicitly sets
`temperature: 0.7`, `top_p: 0.8`, `top_k: 20`, `repetition_penalty: 1.05`, and
`repetition_context_size: 128`. This is used by the sampling follow-up runs so
that the request does not depend on OpenCode's default temperature.

The runner does not use `--auto`; the non-interactive `opencode run` mode can
write inside its fresh working directory without bypassing permission prompts.
Each test has a 10-minute timeout (`OPENCODE_TIMEOUT` overrides it). A timeout
is recorded as a failed run, and the partial files are still verified. The
DevOps test was run with `OPENCODE_TIMEOUT=900`.

To try another model, add its OpenCode model entry with the same ID, start it
with `make serve MODEL=<hf-repo>`, and pass that repo ID to `run.sh`.