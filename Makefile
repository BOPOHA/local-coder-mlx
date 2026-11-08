# Run local coding models with MLX (Apple Silicon) as an OpenAI-compatible server.
#   make                         -> default: Qwen3-Coder-30B-A3B 4-bit at http://127.0.0.1:8080/v1
#   make qwen38                  -> Qwen3.8-27B 4-bit (dense, slower)
#   make qwen38 THINKING=true    -> enable thinking mode
#   make serve MODEL=<hf-repo>   -> serve any mlx-community model with the shared settings
#   make qwen38-mtp              -> same model + MTP speculative decoding (mlx-vlm, ~25% faster decode)
#   make qwen38-mtp DRAFT_MODEL= -> mlx-vlm server WITHOUT the draft model (to test prompt-cache reuse)
#   make qwen25coder14b          -> Qwen2.5-Coder-14B-Instruct 4-bit (~8 GB, fast)
#   make deepseekr1qwen14b       -> DeepSeek-R1-Distill-Qwen-14B 4-bit (~8 GB, always reasons)
#   make test [MODEL=...]        -> smoke-test a running server
#   make cache-test [MODEL=...]  -> check prompt-cache reuse between turns
PYTHON ?= /opt/homebrew/opt/python@3.14/bin/python3
VENV   ?= .venv
MODEL  ?= mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit
DRAFT_MODEL ?= mlx-community/Qwen3.8-27B-MTP-4bit
# qwen38-mtp: requests decoded at once (1 = queue them; title requests no longer slow the main one)
MAX_SEQS ?= 1
MAX_TOKENS ?= 16384
HOST ?= 127.0.0.1
PORT ?= 8080
# DEBUG also logs full request bodies (prompts, tools) and generated text
LOG_LEVEL ?= INFO

# Sampling defaults (clients may override per request)
TEMP ?= 0.7
TOP_P ?= 0.8
TOP_K ?= 20
THINKING ?= false

# Memory: 4-bit weights ~16 GB; the rest covers KV cache + prompt cache + macOS.
PROMPT_CACHE_BYTES ?= 4000000000
PROMPT_CACHE_SIZE ?= 12
# Empty = full-precision KV cache (default). Setting it (4/8) quantizes KV but makes mlx_lm.server
# serve one request at a time and IGNORE --prompt-cache-bytes (only PROMPT_CACHE_SIZE limits the cache).
KV_BITS ?=
PREFILL_STEP ?= 512

# make test: with thinking on, reasoning uses tokens before the answer appears
TEST_TOKENS ?= 512

.PHONY: serve qwen38 qwen38-mtp qwen25coder14b deepseekr1qwen14b qwen3coder30b venv clean-venv test cache-test

# Extra mlx_lm.server flags per target (e.g. chat-template args); empty by default.
CHAT_ARGS ?=

# Qwen3.x only: toggles thinking via the chat template.
qwen38: CHAT_ARGS = --chat-template-args '{"enable_thinking":$(THINKING)}'

# Default model: Qwen3-Coder-30B-A3B (MoE, ~3B active params): ~56 tok/s decode on M1 Max, ~17 GB.
# Qwen's recommended sampling is temp 0.7 / top-p 0.8 / top-k 20 (the defaults above).
.DEFAULT_GOAL := qwen3coder30b

# Qwen3.8-27B dense (~16 GB, slower, thinking toggle)
qwen38: MODEL = mlx-community/Qwen3.8-27B-4bit
qwen38: TOP_P = 0.95
qwen38-mtp: MODEL = mlx-community/Qwen3.8-27B-4bit

# Coder model: 8-bit (mlx-community/Qwen2.5-Coder-14B-Instruct-8bit, ~16 GB) via MODEL=
qwen25coder14b: MODEL = mlx-community/Qwen2.5-Coder-14B-Instruct-4bit
qwen25coder14b: TOP_P = 0.8

# R1 distill: recommended temp 0.6 / top-p 0.95, and long <think> output needs a bigger token budget.
# 8-bit (~16 GB): MODEL=mlx-community/DeepSeek-R1-Distill-Qwen-14B-8bit
deepseekr1qwen14b: MODEL = mlx-community/DeepSeek-R1-Distill-Qwen-14B-4bit
deepseekr1qwen14b: TEMP = 0.6
deepseekr1qwen14b: TOP_P = 0.95
deepseekr1qwen14b: MAX_TOKENS = 8192

venv: $(VENV)/.installed

$(VENV)/.installed: requirements.txt
	$(PYTHON) -m venv $(VENV)
	$(VENV)/bin/pip install --upgrade pip
	$(VENV)/bin/pip install -r requirements.txt
	touch $@

# Generic server. qwen25coder14b has no thinking mode; deepseekr1qwen14b always reasons (use no system prompt).
serve qwen38 qwen25coder14b deepseekr1qwen14b qwen3coder30b: venv
	$(VENV)/bin/mlx_lm.server --model $(MODEL) --host $(HOST) --port $(PORT) --log-level $(LOG_LEVEL) --max-tokens $(MAX_TOKENS) \
		--temp $(TEMP) --top-p $(TOP_P) --top-k $(TOP_K) $(CHAT_ARGS) \
		--prompt-cache-bytes $(PROMPT_CACHE_BYTES) --prompt-cache-size $(PROMPT_CACHE_SIZE) \
		$(if $(KV_BITS),--kv-bits $(KV_BITS)) --prefill-step-size $(PREFILL_STEP) \
		--decode-concurrency 1 --prompt-concurrency 1

# mlx-vlm server has no sampling/prompt-cache flags (clients set sampling); thinking is off unless --enable-thinking.
qwen38-mtp: venv
	$(VENV)/bin/python -m mlx_vlm.server --model $(MODEL) $(if $(DRAFT_MODEL),--draft-model $(DRAFT_MODEL) --draft-kind mtp) --max-num-seqs $(MAX_SEQS) \
		--host $(HOST) --port $(PORT) --log-level $(LOG_LEVEL) --max-tokens $(MAX_TOKENS) --prefill-step-size $(PREFILL_STEP) \
		$(if $(filter true,$(THINKING)),--enable-thinking)

test:
	@curl -fsS --max-time 120 http://$(HOST):$(PORT)/v1/chat/completions \
		-H 'Content-Type: application/json' \
		-d '{"model":"$(MODEL)","max_tokens":$(TEST_TOKENS),"messages":[{"role":"user","content":"Say hi"}]}' \
		|| { echo "Server not reachable on $(HOST):$(PORT) - start a server first (e.g. 'make')"; exit 1; }
	@echo

# Multi-turn check that the server reuses its prompt cache (turn 2/3 should show cached > 0)
cache-test:
	@$(PYTHON) scripts/cache_test.py $(HOST) $(PORT) $(MODEL)

clean-venv:
	rm -rf $(VENV)
