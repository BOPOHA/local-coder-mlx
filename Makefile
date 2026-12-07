# Run local Qwen models with oMLX (Apple Silicon) as an OpenAI-compatible server.
#   make                         -> default: Qwen3-Coder-30B-A3B at http://127.0.0.1:8080/v1
#   make qwen4                   -> download/configure Qwen4-35B-A3B oQ3e, then serve
#   make serve MODEL=<hf-repo>   -> download/configure any model, then serve
#   make test [MODEL=...]        -> smoke-test a running server
#   make cache-test [MODEL=...]  -> check prompt-cache reuse between turns
#   make clean                   -> remove venv, caches and test output (keeps .env* files)
#
# oMLX is a multi-model server. The model targets prepare a model and start the
# same server; clients select the model in each request. Run one server at a time.
PYTHON ?= python3
VENV   ?= .venv
OMLX   ?= $(VENV)/bin/omlx
HF     ?= $(VENV)/bin/hf

MODEL  ?= mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit
QWEN4_REPO ?= mlx-community/Qwen4-35B-A3B-oQ3e-mtp

HOST ?= 127.0.0.1
PORT ?= 8080
LOG_LEVEL ?= info

# oMLX discovers the Hugging Face cache by default, so existing HF downloads are
# reused. MODEL_DIR is for models downloaded through oMLX's own UI/API.
MODEL_DIR ?= $(HOME)/.omlx/models
PAGED_SSD_CACHE_DIR ?= $(HOME)/.omlx/cache
PAGED_SSD_CACHE_MAX_SIZE ?= 50GB
# 26 GB leaves ~6 GB for macOS on a 32 GB machine. Qwen4 uses a 2 GB hot cache.
MEMORY_GUARD_GB ?= 26
HOT_CACHE_MAX_SIZE ?= 4GB
MAX_CONCURRENT_REQUESTS ?= 1

# Model settings applied by scripts/omlx_model_settings.py before server start.
# Values are JSON when possible (true/false/numbers), otherwise strings.
SETTINGS_ARGS ?=

# Test defaults. oMLX sampling/context defaults live in per-model settings.
TEST_TOKENS ?= 512
# 128K is intentionally aggressive for 32 GB: it may hit Metal/model OOM.
QWEN4_CONTEXT ?= 131072
QWEN4_OUTPUT ?= 8192
QWEN4_SETTINGS_ARGS = \
	--set trust_remote_code=true \
	--set qwen4_ple_ssd_offload=true \
	--set mtp_enabled=true \
	--set max_context_window=$(QWEN4_CONTEXT) \
	--set max_tokens=$(QWEN4_OUTPUT) \
	--set temperature=1.0 --set top_p=0.95 --set top_k=20 \
	--set presence_penalty=0.0 --set repetition_penalty=1.0 \
	--set 'chat_template_kwargs={"reasoning_effort":"low","preserve_thinking":true}'

# Hugging Face cache model IDs are route-safe: org/repo -> org--repo.
OMLX_MODEL_ID = $(subst /,--,$(MODEL))

.PHONY: venv serve prepare check-omlx test qwen4-test cache-test qwen4-cache-test clean-venv \
        qwen3coder30b qwen4 qwen4-prepare
.DEFAULT_GOAL := qwen3coder30b

venv: $(VENV)/.installed

$(VENV)/.installed: requirements.txt
	@$(PYTHON) -c 'import sys; v=sys.version_info; \
		assert (3, 11) <= v[:2] < (3, 14), \
		"oMLX needs Python 3.11-3.13 (found %s); set PYTHON=python3.13" % \
		".".join(map(str, v[:3]))'
	$(PYTHON) -m venv $(VENV)
	$(VENV)/bin/pip install --upgrade pip
	$(VENV)/bin/pip install -r requirements.txt
	touch $@

check-omlx: venv
	@$(VENV)/bin/python -c 'import re; from importlib.metadata import version; \
		v = version("omlx"); m = re.match(r"(\d+)\.(\d+)\.(\d+)", v); \
		assert m and tuple(map(int, m.groups())) >= (0, 8, 5), \
		"oMLX >= 0.8.5 required, found " + v; print("oMLX", v)'

# Download the selected model (if needed) and persist its oMLX settings.
prepare: venv
	@mkdir -p "$(MODEL_DIR)" "$(PAGED_SSD_CACHE_DIR)"
	@$(HF) download "$(MODEL)"
	@$(VENV)/bin/python scripts/omlx_model_settings.py \
		--model-id "$(OMLX_MODEL_ID)" \
		--set "model_alias=$(MODEL)" $(SETTINGS_ARGS)

serve: check-omlx prepare
	$(OMLX) serve \
		--model-dir "$(MODEL_DIR)" \
		--host $(HOST) --port $(PORT) --log-level $(LOG_LEVEL) \
		--memory-guard-gb $(MEMORY_GUARD_GB) \
		--max-concurrent-requests $(MAX_CONCURRENT_REQUESTS) \
		--paged-ssd-cache-dir "$(PAGED_SSD_CACHE_DIR)" \
		--paged-ssd-cache-max-size $(PAGED_SSD_CACHE_MAX_SIZE) \
		$(if $(HOT_CACHE_MAX_SIZE),--hot-cache-max-size $(HOT_CACHE_MAX_SIZE))

# Model targets keep their model-specific settings and make the model available
# under its Hugging Face repo ID as an oMLX alias.
qwen3coder30b: MODEL = mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit
qwen3coder30b: serve

# Qwen4-35B-A3B oQ3e on a 32 GB Mac: the 20B n-gram table stays on SSD.
# Trust Remote Code is required by this model and is scoped to this model only.
qwen4: MODEL = $(QWEN4_REPO)
qwen4: HOT_CACHE_MAX_SIZE = 2GB
qwen4: SETTINGS_ARGS = $(QWEN4_SETTINGS_ARGS)
qwen4: qwen4-prepare serve

qwen4-prepare: MODEL = $(QWEN4_REPO)
qwen4-prepare: SETTINGS_ARGS = $(QWEN4_SETTINGS_ARGS)
qwen4-prepare: prepare

test:
	@curl -fsS --max-time 300 http://$(HOST):$(PORT)/v1/chat/completions \
		-H 'Content-Type: application/json' \
		-d '{"model":"$(MODEL)","max_tokens":$(TEST_TOKENS),"messages":[{"role":"user","content":"Say hi"}]}' \
		|| { echo "Server not reachable on $(HOST):$(PORT) - start a server first (e.g. 'make')"; exit 1; }
	@echo

qwen4-test: MODEL = $(QWEN4_REPO)
qwen4-test: test

# Multi-turn check that oMLX reuses its prefix/KV cache (turns 2 and 3 should cache).
cache-test:
	@$(VENV)/bin/python scripts/cache_test.py $(HOST) $(PORT) $(MODEL)

qwen4-cache-test: MODEL = $(QWEN4_REPO)
qwen4-cache-test: cache-test

clean-venv:
	rm -rf $(VENV)

# Remove the venv, caches and generated test output. Never touches .env* files.
clean:
	rm -rf $(VENV) resources scripts/__pycache__ tests/opencode/__pycache__ tests/opencode/runs
