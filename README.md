# qwen

Run [Qwen3-Coder-30B-A3B](https://huggingface.co/mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit) (default) or other models locally on Apple Silicon with [MLX](https://github.com/ml-explore/mlx), exposed as an OpenAI-compatible HTTP endpoint. Tuned for an M1 Max with 32 GB RAM.

## Requirements

- Apple Silicon Mac (32 GB RAM)
- Python 3.14 via Homebrew (`/opt/homebrew/opt/python@3.14/bin/python3`)

## Quick start

```sh
make          # creates .venv on first run, then serves the default coder model
make test     # in another terminal: smoke-test the endpoint
make cache-test  # check that follow-up turns reuse the prompt cache
```

| Target | Model | RAM | Notes |
| --- | --- | --- | --- |
| `make` / `make qwen3coder30b` | Qwen3-Coder-30B-A3B 4-bit (MoE) | ~17 GB | **Default.** ~3B active params: ~56 tok/s decode, ~575 tok/s prefill on M1 Max (measured), prompt cache reuse passes `make cache-test`. No thinking mode |
| `make qwen38` | Qwen3.8-27B 4-bit | ~16 GB | Dense, slower (README estimate ~15-20 tok/s), thinking off by default |
| `make qwen38-mtp` | Qwen3.8-27B 4-bit + MTP drafter | ~17 GB | `mlx_vlm` server with speculative decoding. Experimental, not for agents (see [MTP notes](#mtp-notes)) |
| `make serve MODEL=<repo>` | any | varies | Same settings as the default, no thinking flag |
| `make qwen25coder14b` | Qwen2.5-Coder-14B-Instruct 4-bit | ~8 GB | Fast, no thinking. 8-bit: `MODEL=mlx-community/Qwen2.5-Coder-14B-Instruct-8bit` (~16 GB) |
| `make deepseekr1qwen14b` | DeepSeek-R1-Distill-Qwen-14B 4-bit | ~8 GB | Always reasons (long output, `MAX_TOKENS=8192`), temp 0.6. 8-bit: `MODEL=mlx-community/DeepSeek-R1-Distill-Qwen-14B-8bit` |

All targets serve on port 8080, so run one at a time. `make test` and `make cache-test` need the matching `MODEL=` for non-default targets.

The first run downloads ~17 GB of model weights from Hugging Face. The server then listens on `http://127.0.0.1:8080/v1`:

```sh
curl http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model": "mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit", "messages": [{"role": "user", "content": "Hello!"}]}'
```

The request's `model` field must match the served model name (`MODEL`).

`make venv` only rebuilds the virtualenv when `requirements.txt` changes (stamp file `.venv/.installed`). `make clean-venv` deletes it.

## Options

Pass as `make VAR=value` (or `make <target> VAR=value`).

| Variable | Default | Description |
| --- | --- | --- |
| `MODEL` | `mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit` | Any mlx-community model |
| `LOG_LEVEL` | `INFO` | `DEBUG` logs full incoming request bodies (prompt, tools) and generated text. Very verbose, may contain your code |
| `HOST` / `PORT` | `127.0.0.1` / `8080` | Bind address. Use `HOST=0.0.0.0` to expose on the LAN |
| `MAX_TOKENS` | `16384` | Max output tokens (includes thinking tokens). Keep in sync with `limit.output` in your OpenCode config |
| `TEMP` / `TOP_P` / `TOP_K` | `0.7` / `0.8` / `20` | Sampling defaults. Clients such as OpenCode may override them per request |
| `THINKING` | `false` | `qwen38` only: `true` enables thinking mode (slower, longer replies). Server-side default; clients can override |
| `PROMPT_CACHE_BYTES` | `4000000000` | Cap on cached KV for prompt-prefix reuse. Unbounded growth caused an out-of-memory crash. **Ignored when `KV_BITS` is set** (see below) |
| `PROMPT_CACHE_SIZE` | `12` | Max cached prompts. Too small and short side requests evict the big agent prompt, forcing a minutes-long re-read |
| `KV_BITS` | empty | Empty = full-precision KV cache (default), which keeps batching and the `PROMPT_CACHE_BYTES` cap working. `4` or `8` quantizes KV (only after 5,000 tokens) but `mlx_lm.server` then serves one request at a time and ignores `PROMPT_CACHE_BYTES`, so use `PROMPT_CACHE_SIZE` to bound memory. With `KV_BITS=8` the cache grew to 7.4 GB and caused `Insufficient Memory`; empty ended the first `/compact` cleanly |
| `PREFILL_STEP` | `512` | Prompt-processing chunk size. Smaller lowers peak memory |
| `PYTHON` | Homebrew Python 3.14 | Interpreter used to create the venv |

## Choosing a model

| Model | Approx. RAM | Notes |
| --- | --- | --- |
| `Qwen3-Coder-30B-A3B-Instruct-4bit` (default) | ~17 GB | MoE, ~3x faster decode than the 27B dense model. Fits 32 GB |
| `Qwen3.8-27B-4bit` | ~16 GB | Dense, slower; may be better on harder multi-file reasoning (not compared) |
| `Qwen3.8-27B-8bit` | ~29 GB | Too tight for 32 GB |
| `Qwen3.8-Flash-Next-*` | 81-195 GB | ~177B-parameter MoE (512 experts, 10 active). Smallest MLX build is 2-bit at ~81 GB. Does not fit 32 GB |

Speed on M1 Max: Qwen3-Coder-30B-A3B measured at ~56 tok/s decode (512 tokens in 9.1 s) and ~575 tok/s prefill (3,098-token prompt in ~5.4 s). Qwen3.8-27B (estimates from logs, not benchmarks): prefill ~60-110 tok/s, decode ~15-20 tok/s.

## MTP notes

`qwen38-mtp` showed ~25% faster decode in a greedy code test. It has no sampling or prompt-cache flags, so clients set sampling. In an OpenCode test it did not reuse the prompt cache between turns (`cached_tokens=0`, with or without the drafter) and gave no decode gain, so use `make` (or `make qwen38`) for agents. `MAX_SEQS=1` queues requests; `DRAFT_MODEL=` disables the drafter.

## Context size (32K / 64K / 128K)

The model supports 256K natively. The server has no context flag: the limit is `limit.context` in `opencode.json` (OpenCode compacts the chat when it nears it) plus what fits in memory. KV cache is ~96 KB/token at fp16 (estimate from the model config), so it grows linearly; decode and prefill also slow down as the context fills.

Set the same number in `limit.context` for `mlx/mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit` in `~/.config/opencode/opencode.json`, then restart `opencode`. With `jq` (example for 65536):

```sh
jq '.provider.mlx.models["mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit"].limit.context = 65536' \
  ~/.config/opencode/opencode.json > /tmp/oc.json && mv /tmp/oc.json ~/.config/opencode/opencode.json
```

Server commands (untested above 32K; the GPU limit resets on reboot). The default (empty `KV_BITS`) was tested only in an OpenCode session of ~20K tokens:

```sh
# 32K: raise the GPU memory limit (recommended for long sessions)
sudo sysctl iogpu.wired_limit_mb=27000
make

# 64K: also shrink the prompt cache
sudo sysctl iogpu.wired_limit_mb=27000
make PROMPT_CACHE_BYTES=2000000000

# 128K: tiny prompt cache and smaller prefill chunks. May still run out of memory
sudo sysctl iogpu.wired_limit_mb=28000
make PROMPT_CACHE_BYTES=1000000000 PREFILL_STEP=256
# Last resort: quantize KV, but the byte cap stops working, so cap by count instead
# make KV_BITS=4 PROMPT_CACHE_SIZE=2 PREFILL_STEP=256
```

| Context | KV cache (fp16 / 8-bit / 4-bit) | Server settings |
| --- | --- | --- |
| 32K | ~3 / ~1.6 / ~0.8 GB | defaults + `wired_limit_mb=27000` |
| 64K | ~6 / ~3 / ~1.6 GB | `wired_limit_mb=27000`, `PROMPT_CACHE_BYTES=2000000000` |
| 128K | ~12.6 / ~6.3 / ~3.2 GB | `wired_limit_mb=28000`, `PROMPT_CACHE_BYTES=1000000000`; fp16 KV likely does not fit, then use `KV_BITS=4` |

Weights take ~17 GB, so 128K leaves little for macOS. Quantizing the KV cache to 4-bit can reduce quality on long contexts. If you see `Insufficient Memory`, drop to the next smaller context. Check the log for the `Prompt cache` size and watch memory in Activity Monitor.

## Repetition loops

The server's default `repetition_penalty` is `0.0` (off) and `repetition_context_size` is `20` tokens, which is too short to stop a model repeating a whole block. `opencode.example.json` sets `repetition_penalty: 1.05` (Qwen's recommendation) and `repetition_context_size: 128` for the coder model via the model's `options`. Check that OpenCode forwards them by running the server with `LOG_LEVEL=DEBUG` and looking at the request body (this also logs your code, so turn it off afterwards). If loops continue, try a lower `MAX_TOKENS` or compact at a smaller context. Full-precision KV (the default) also helped.

## Troubleshooting

**`[METAL] Command buffer execution failed: Insufficient Memory`** — the weights plus caches exceeded the GPU memory macOS allows (roughly 65-75% of RAM by default). In order:

1. Lower `PROMPT_CACHE_BYTES` (e.g. `2000000000`) and `PROMPT_CACHE_SIZE`. Check the log's `Prompt Cache: N sequences, X GB` line; if X exceeds the byte cap, `KV_BITS` is set and only `PROMPT_CACHE_SIZE` applies.
2. Raise the GPU limit: `sudo sysctl iogpu.wired_limit_mb=27000` (leaves ~5 GB for macOS; resets on reboot).
3. Reduce `limit.context` in `opencode.json` (e.g. 16384) or use a smaller model.

## OpenCode integration

Copy `opencode.example.json` to `~/.config/opencode/opencode.json`. It registers the local server as the `mlx` provider (base URL `http://127.0.0.1:8080/v1`), lists all models from the Makefile, includes a trimmed-down `local` agent for small models, and selects `mlx/mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit`. Run `make`, then `opencode`.

## Files

- `Makefile` — venv setup, server targets, `test`, `cache-test`
- `scripts/cache_test.py` — multi-turn prompt-cache check
- `opencode.example.json` — OpenCode provider/model/agent config (copy to `~/.config/opencode/opencode.json`)
- `requirements.txt` — pinned `mlx-lm==0.32.2`, `mlx-vlm==0.7.12`
