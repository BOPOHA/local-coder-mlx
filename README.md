# qwen

Run [Qwen3-Coder-30B-A3B](https://huggingface.co/mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit) (default) and [Qwen4-35B-A3B-oQ3e-mtp](https://huggingface.co/mlx-community/Qwen4-35B-A3B-oQ3e-mtp) on Apple Silicon with [oMLX](https://github.com/jundot/omlx) 0.8.5+, exposed as an OpenAI-compatible HTTP endpoint. Tuned for an M1 Max with 32 GB RAM.

This project uses oMLX instead of running `mlx_lm.server` / `mlx_vlm.server` directly. oMLX is still MLX-based, but adds multi-model serving, continuous batching, a paged RAM/SSD KV cache, and a dashboard.

## Requirements

- Apple Silicon Mac with macOS 15+ (tested target: M1 Max, 32 GB)
- Python 3.11-3.13 (`python3` must point to one of these; Python 3.14 is not supported by oMLX)
- About 35 GB free disk for the default model, or 31 GB for Qwen4 oQ3e, plus KV-cache space

The Makefile installs oMLX from its official GitHub release wheel into `.venv`, including the `grammar` extra required by Qwen4's tokenizer. oMLX is not published on PyPI. The wheel includes the native kernels, so no Xcode build is needed.

## Quick start

```sh
make             # install oMLX, download/configure the default model, serve on :8080
make test        # in another terminal: smoke-test the endpoint
make cache-test  # check that follow-up turns reuse the prompt cache
```

The first run downloads the model into the standard Hugging Face cache (`~/.cache/huggingface/hub`), which oMLX discovers automatically. The server listens on `http://127.0.0.1:8080/v1`; the dashboard is at `http://127.0.0.1:8080/admin`.

```sh
curl http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model": "mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit", "messages": [{"role": "user", "content": "Hello!"}]}'
```

`make <model-target>` downloads/configures that model and starts the same oMLX server. Models are selected by the request's `model` field, so run only one server at a time.

| Target | Model | Memory / disk | Notes |
| --- | --- | --- | --- |
| `make` / `make qwen3coder30b` | Qwen3-Coder-30B-A3B 4-bit (MoE) | ~17 GB RAM | **Default.** Fast coding model; no thinking mode |
| `make qwen4` | Qwen4-35B-A3B oQ3e + MTP | ~18.1 GB resident + KV/runtime; 30.9 GB download | Experimental on 32 GB. SSD N-gram Offload is required |
| `make serve MODEL=<hf-repo>` | any MLX model | varies | Generic escape hatch; prepares an alias and starts the server |

`make test` and `make cache-test` default to the coder model. For another model, pass the same `MODEL=` used to start it, or use `make qwen4-test` / `make qwen4-cache-test`.

## Qwen4 on a 32 GB Mac

The recommended first Qwen4 build for this laptop is:

```sh
make qwen4
```

This downloads `mlx-community/Qwen4-35B-A3B-oQ3e-mtp` (30.9 GB) and writes these per-model settings before starting oMLX:

- `qwen4_ple_ssd_offload=true` — keeps the 20B n-gram table on SSD. Without it, the checkpoint needs about 30.9 GB just for weights, which does not fit comfortably on this machine.
- `mtp_enabled=true` — uses the bundled multi-token prediction head.
- `trust_remote_code=true` — required by Qwen4's tokenizer. This is scoped to this model only; review the model repository before enabling it for any other model.
- 128K context / 8K output, one concurrent request, low reasoning effort, and a 2 GB hot cache. This is intentionally aggressive on 32 GB and may trigger Metal/model OOM.

Qwen4-35B-A3B has 35B parameters with about 3B active, plus a 20B n-gram embedding. oQ3e leaves about 18.1 GB of weights resident; KV cache and runtime buffers are additional. Expect memory pressure and SSD reads to make it slower than the default coder model. The default is 128K context for stress testing; if it fails, reduce it (for example `make qwen4 QWEN4_CONTEXT=32768`) and keep the 2 GB hot cache.

## Options

Pass as `make VAR=value` (or `make <target> VAR=value`).

| Variable | Default | Description |
| --- | --- | --- |
| `MODEL` | Qwen3-Coder-30B-A3B HF repo | Model to download/configure; also used by `test` and `cache-test` |
| `HOST` / `PORT` | `127.0.0.1` / `8080` | Bind address. Use `HOST=0.0.0.0` only with oMLX authentication configured |
| `MODEL_DIR` | `~/.omlx/models` | Directory for models downloaded by oMLX; HF cache discovery stays enabled |
| `MEMORY_GUARD_GB` | `26` | oMLX memory ceiling; leaves about 6 GB for macOS on a 32 GB Mac |
| `HOT_CACHE_MAX_SIZE` | `4GB` (`2GB` for Qwen4) | In-memory KV cache tier |
| `PAGED_SSD_CACHE_DIR` | `~/.omlx/cache` | Cold KV-cache tier |
| `PAGED_SSD_CACHE_MAX_SIZE` | `50GB` | Disk budget for the cold KV cache |
| `MAX_CONCURRENT_REQUESTS` | `1` | Keep at 1 on 32 GB; higher values increase memory use |
| `QWEN4_CONTEXT` / `QWEN4_OUTPUT` | `131072` / `8192` | Qwen4 context and output limits; 128K is an OOM stress test on 32 GB |
| `TEST_TOKENS` | `512` | Output budget for `make test` |
| `PYTHON` | `python3` | Interpreter used to create `.venv`; must be Python 3.11-3.13 |

Per-model sampling, context, MTP, and offload settings are stored in `~/.omlx/model_settings.json`. The Makefile merges its settings without deleting settings for other models. Global server settings are in `~/.omlx/settings.json`; CLI flags take precedence.

## Context and memory

oMLX manages the KV cache in RAM and SSD tiers. Unlike the old `mlx_lm.server` setup, `PROMPT_CACHE_BYTES`, `PROMPT_CACHE_SIZE`, `KV_BITS`, and `PREFILL_STEP` are not used.

- Default coder model: 32K context in the OpenCode config is a reasonable starting point.
- Qwen4 is set to 128K to probe the memory limit. The memory guard stays enabled, so the likely outcomes are a refused request or Metal/model `Insufficient Memory`, not a controlled macOS-wide crash.
- If a request fails with `Insufficient Memory`, reduce `HOT_CACHE_MAX_SIZE`, lower the OpenCode context limit, close other large apps, and keep `MAX_CONCURRENT_REQUESTS=1`.
- Check `~/.omlx/logs/server.log` and the dashboard for memory and cache usage.

## OpenCode integration

Copy `opencode.example.json` to `~/.config/opencode/opencode.json`. It registers the local server as the `omlx` provider (base URL `http://127.0.0.1:8080/v1`), lists the two models from the Makefile, and selects `omlx/mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit`.

The Makefile configures each prepared model's oMLX alias to its Hugging Face repo ID, so the model names in the OpenCode config match the API. The Qwen3-Coder entry explicitly sets `temperature: 0.7`, `top_p: 0.8`, `top_k: 20`, `repetition_penalty: 1.05`, and `repetition_context_size: 128`, so OpenCode does not fall back to a provider default. Start `make` (or another model target), then run `opencode`.

For Qwen4, select `omlx/mlx-community/Qwen4-35B-A3B-oQ3e-mtp` in OpenCode while the `make qwen4` server is running.

## Wheel vs macOS app

This project uses the oMLX wheel by default. That is enough for CLI serving and includes the native kernels. The official macOS app/DMG is an optional alternative if you want the menu-bar app and automatic updates:

1. Install the oMLX 0.8.5+ DMG.
2. Set `OMLX=/path/to/omlx` if needed, or run the app-managed server and point the OpenCode config at port 8000.
3. Keep the project Makefile as the source of the model/cache settings, or configure them in the app dashboard.

If the wheel cannot load a model, retry with the DMG before changing the model or quant.

## Troubleshooting

**`oMLX needs Python 3.11-3.13`** — set `PYTHON=python3.13` (or another supported interpreter) and run `make clean-venv && make`.

**`[METAL] Command buffer execution failed: Insufficient Memory`** — reduce the hot cache and context, then retry. For Qwen4, verify SSD N-gram Offload is enabled in `~/.omlx/model_settings.json` or the dashboard.

**Model not found in `/v1/models`** — make sure the server was started through the matching target (for example `make qwen4`). oMLX discovers the HF cache at startup; restart after downloading a model.

**Qwen4 tokenizer fails** — oMLX 0.8.5+ and `trust_remote_code=true` are required. Re-run `make qwen4` to merge the model settings, then restart the server.

**Cache test fails with `cached=0`** — confirm the request's model name matches the served alias, and that both turns use the same server process. oMLX's SSD/RAM prefix cache should report cached tokens on turns 2 and 3.

## Files

- `Makefile` — oMLX install, model preparation, server targets, smoke/cache tests
- `scripts/omlx_model_settings.py` — atomic per-model settings merge for oMLX
- `scripts/cache_test.py` — multi-turn prompt-cache check
- `opencode.example.json` — OpenCode provider/model/agent config (copy to `~/.config/opencode/opencode.json`)
- `requirements.txt` — oMLX 0.8.5 GitHub release wheels with the `grammar` extra (Python 3.11-3.13)