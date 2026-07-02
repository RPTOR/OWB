# Open WebUI Benchmark Suite — AGENTS.md

## Project Overview

Benchmarking framework for testing Open WebUI performance under load. Tests concurrent chat and channels capacity via API and browser-based (Playwright) benchmarks.

## Architecture

```
benchmark/
├── benchmark/
│   ├── cli.py                  # CLI entry point (owb command)
│   ├── core/
│   │   ├── base.py             # BaseBenchmark ABC (setup/run/teardown lifecycle)
│   │   ├── config.py           # Config loading (YAML + env overrides)
│   │   ├── metrics.py          # MetricsCollector, BenchmarkResult, ResultsWriter
│   │   └── runner.py           # BenchmarkRunner orchestrator
│   ├── clients/
│   │   ├── http_client.py      # OpenWebUIClient (REST API client)
│   │   ├── browser_client.py   # Playwright browser automation
│   │   └── websocket_client.py # WebSocket client
│   ├── scenarios/
│   │   ├── chat.py             # ChatAPIBenchmark
│   │   ├── chat_ui.py          # ChatUIBenchmark (Playwright-based)
│   │   └── channels.py         # ChannelAPIBenchmark + ChannelWebSocketBenchmark
│   ├── auth/                   # Authentication module
│   └── utils/docker.py         # Docker management
├── config/
│   ├── benchmark_config.yaml   # Main config (thresholds, test users, channels)
│   └── compute_profiles.yaml   # Docker resource profiles
├── docker/
│   ├── docker-compose.benchmark.yaml  # Open WebUI container with resource limits
│   └── run.sh                  # Start Open WebUI with profile
├── results/                    # Benchmark output organized by {name}/{timestamp}/
├── pyproject.toml              # Dependencies, scripts (owb CLI)
├── owb.sh                      # Helper script to run CLI
├── .env                        # Active config (target: localhost:3001, model: Qwen2.5-3B)
└── .env.example                # Example config
```

## Key Source Files

- `benchmark/cli.py`: CLI with `owb run|list|profiles|auth` commands
- `benchmark/core/base.py:37` — `BaseBenchmark` ABC with `setup()`, `run()`, `teardown()`, `execute()` lifecycle
- `benchmark/core/runner.py:26` — `BenchmarkRunner`: orchestrates execution, displays results, writes JSON/CSV/summary
- `benchmark/core/metrics.py` — `MetricsCollector` (+ timing context manager), `BenchmarkResult`, `ResultsWriter`
- `benchmark/clients/http_client.py` — `OpenWebUIClient`: admin auth, user creation, model config, chat API calls
- `benchmark/clients/browser_client.py` — Playwright-based browser automation for UI benchmarks
- `benchmark/scenarios/chat.py` — `ChatAPIBenchmark`: concurrent streaming chat via API
- `benchmark/scenarios/chat_ui.py` — `ChatUIBenchmark`: concurrent chat via Playwright browsers
- `benchmark/scenarios/channels.py` — Channel API + WebSocket benchmarks
- `docker/docker-compose.benchmark.yaml` — Open WebUI service with deploy resource limits
- `docker/run.sh` — Profile-based docker-compose runner

## CLI Usage

```bash
owb run                         # Default: chat-ui auto-scale mode
owb run chat-api -m 20          # Fixed 20 users, API benchmark
owb run --headed --slow-mo 500  # Visible browser (debugging)
owb list                        # List benchmarks
owb profiles                    # List compute profiles
owb auth check                  # Check auth/service status
```

Default benchmark is `chat-ui`. Auto-scale mode (default when no `-m`) progressively adds users until P95 exceeds threshold.

## Known Environment Config

- **Open WebUI URL**: http://localhost:3001
- **Backend LLM**: llama.cpp with Qwen2.5-3B-Instruct-Q4_K_M.gguf (via OpenAI-compatible endpoint)
- **Embeddings**: oMLX on port 8001 (macOS) — separate server to avoid contention
- **Recommended llama flags**: `-np 2 --flash-attn on -ngl 99 -c 16384`
- **Active model for benchmarks**: `Qwen2.5-3B-Instruct-Q4_K_M.gguf`
- **Admin**: jamescklim@gmail.com
- **Test users**: test@mantle.com / Welcome123

## Compute Profiles (Docker resource constraints)

| Profile | CPUs | Memory |
|---------|------|--------|
| default | 2 | 8G |
| minimal | 1 | 4G |
| cloud_small | 2 | 4G |
| cloud_medium | 4 | 8G |
| cloud_large | 8 | 16G |

## Performance Thresholds (config)

- Max avg response: 2000ms
- Max P95 response: 3000ms
- Max error rate: 1%
- Min RPS: 10

## Results

Output at `results/{benchmark_name}/{timestamp}/`:
- `result.json` — detailed metrics
- `results.csv` — tabular
- `summary.txt` — human-readable

## Key Patterns

1. **New benchmark**: extend `BaseBenchmark` (in `base.py`), implement `setup/run/teardown`, register in `cli.py`
2. **Auth flow**: `ensure_admin_authenticated()` in `benchmark/auth/` — signs in, gets token
3. **HTTP client**: `OpenWebUIClient` handles admin auth, creates test users, makes models public
4. **Metrics**: `MetricsCollector` with `.time_operation()` context manager + `record_timing()`
5. **Browser tests**: Playwright via `BrowserClient` in `browser_client.py`

## Docker Commands

```bash
cd docker && ./run.sh default   # Start Open WebUI with default profile
cd docker && ./run.sh minimal   # 1 CPU, 4GB
```

## Findings Summary

- **Best engine**: llama.cpp nightly with `-np 2` (matches 3-server oMLX throughput at ~1/5 RAM)
- **Best model**: Qwen2.5-3B-Instruct-4bit (1.7GB, text-only LLM — no VLM overhead)
- **Saturation**: ~20 users, ~8 RPS on M5 Mac (32GB)
- **Scalability**: P95 ≈ 442ms + (N-1) × 220ms per additional user
- **Open WebUI overhead**: ~35-45% added latency vs direct backend
- **Multi-server**: 3 oMLX servers via nginx provides best throughput (+42.6% over single)
- **Avoid**: Models with vision components (VLM engine adds ~3.5s overhead per request)

## Pending Changes (stash)

Stash `@{0}` has WIP modifications to `benchmark/clients/http_client.py` — reworking `configure_model_public_access()` to use access grants instead of `access_control: null`.

## Untracked Files

- `startdev.sh` — launches opencode web server for OpenLearning project
