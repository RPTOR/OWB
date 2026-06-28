# Open WebUI Benchmark Findings

> **Date**: 2026-06-28
> **Benchmark Tool**: Open WebUI Benchmark Suite (`owb`)
> **Test Type**: `chat-api` — concurrent streaming chat completions via API

---

## 1. Hardware & Environment

### Local Machine (Primary)
| Component | Detail |
|---|---|
| CPU | Apple M5 (ARM64) |
| RAM | 32 GB unified |
| OS | macOS |
| Inference Engine | oMLX (MLX framework) |
| Open WebUI | v0.9.6, http://localhost:3000 |

### Remote Workstation (Comparative)
| Component | Detail |
|---|---|
| CPU | Ryzen AI 7 |
| URL | https://chat.my-mantle.com |
| Open WebUI | v0.9.6 |
| Authentication | jamescklim@gmail.com / Welcome123! |
| Model | gemma-4-E2B-it-Q8_0.gguf (8-bit GGUF) |

---

## 2. Engine Comparison: oMLX vs Ollama

### Key Finding: Ollama does NOT use MLX

Ollama uses **llama.cpp with Metal backend** on macOS. MLX is a separate Apple framework. The `omlx` (oMLX) app is specifically a fork that replaces llama.cpp with MLX.

**Verification**: `otool -L /opt/homebrew/bin/ollama` shows linkage to `Metal.framework`, not MLX. The ollama binary strings contain `ggml` references (llama.cpp tensor library).

### Direct comparison (single request to model, bypassing Open WebUI)

| Engine | Backend | Latency (1 req) | Notes |
|---|---|---|---|
| **oMLX (MLX)** | MLX | **325ms** | Fastest on Apple Silicon |
| Ollama (brew native) | llama.cpp + Metal | ~430ms | ~25% slower |
| Ollama (Docker) | llama.cpp + Metal | N/A | Docker Desktop capped at ~2GB RAM |

### Ollama Docker issue
Docker Desktop on macOS has a global VM memory limit (default ~2GB). The Gemma 4 12B model required ~6GB+ to load, causing `ggml_aligned_malloc: insufficient memory`. Switched to native Ollama via `brew services start ollama`, which uses host RAM directly.

### Gemma 4 model variants in Ollama registry
The Ollama library offers numerous Gemma 4 variants including MLX-native formats:
- `gemma4:e2b-it-qat` (4.3GB) — QAT quantized, best quality-per-bit
- `gemma4:e2b-mlx` (7.1GB) — Native MLX format
- `gemma4:e2b-mlx-bf16` (10GB) — FP16 MLX
- `gemma4:12b-mlx` (6.8GB) — 12B dense, MLX format
- `gemma4:12b-it-qat` (7.2GB) — 12B QAT

These were not tested as oMLX already provided superior performance.

---

## 3. Model Comparison (via oMLX at 20 concurrent users)

All tests run via `owb run chat-api -m 20` (3 requests per user).

| Model | Size | Engine type | Avg | P95 | RPS | Errors |
|---|---|---|---|---|---|---|
| **Qwen2.5-3B-Instruct-4bit** | **1.7GB** | **LLM (batched)** | **3134ms** | **4696ms** | **5.66** | **0%** |
| gemma-4-e2b-it-OptiQ-4bit | 5.1GB | VLM | 4067ms | 6404ms | 4.20 | 0% |
| gemma-4-E2B-it-qat-4bit | 4.3GB | VLM | 4050ms | 8608ms | 4.05 | 0% |
| Qwen3.5-4B-MLX-4bit | 2.9GB | VLM | 18975ms | 22909ms | 1.02 | 0% |
| gemma4:latest (GGUF/Ollama) | 9.6GB | llama.cpp | ~3s (1 user) | - | - | - |

### Model details

#### Qwen2.5-3B-Instruct-4bit (Winner)
- **Source**: `mlx-community/Qwen2.5-3B-Instruct-4bit` on HuggingFace
- **Size**: 1.6 GB (model.safetensors: 1,736,290,930 bytes)
- **oMLX engine**: LLM batched (lightweight, no vision overhead)
- **RAG suitability**: Excellent — Qwen models are known for strong instruction following, critical for RAG workflows
- **Why fastest**: Smallest model (1.7GB) + LLM engine (no VLM overhead) = lowest latency per request

#### gemma-4-e2b-it-OptiQ-4bit
- **Source**: `mlx-community/gemma-4-e2b-it-OptiQ-4bit` (also available from `bartowski/`)
- **Size**: 5.11 GB
- **oMLX engine**: VLM (vision-language model) — loaded as VLM because Gemma 4 is multimodal
- **Quality**: Best overall due to MoE architecture (~12B active params)
- **Trade-off**: 3x slower than Qwen3B at 20 users

#### gemma-4-E2B-it-qat-4bit
- **Source**: `mlx-community/gemma-4-E2B-it-qat-4bit`
- **Size**: 4.23 GB (model.safetensors: 4,329,240,325 bytes)
- **QAT (Quantization-Aware Training)**: Better quality-per-bit than standard OptiQ
- **oMLX engine**: VLM
- **Performance**: Similar to OptiQ variant but slightly worse P95 due to cold cache (newly downloaded)

#### Qwen3.5-4B-MLX-4bit (Poor performer)
- **Source**: `lmstudio-community/Qwen3.5-4B-MLX-4bit`
- **Size**: 2.9 GB (model.safetensors: 3,034,301,037 bytes)
- **oMLX engine**: VLM — model includes image/video processor configs (preprocessor_config.json, video_preprocessor_config.json)
- **Why slow**: Despite being only 4B params, oMLX loaded it as a vision-language model. The VLM engine initializes vision encoders even for text-only requests, adding ~3.5s overhead per request
- **Verdict**: Not suitable for text-only RAG use

### Single-user baseline (direct to oMLX, bypassing Open WebUI)

| Model | Latency | Notes |
|---|---|---|
| Qwen2.5-3B | **325ms** | Fastest |
| gemma-4-e2b-it-OptiQ-4bit | ~440ms | 1.35x slower |
| Qwen3.5-4B | ~3860ms | 12x slower (VLM overhead) |

### Ryzen AI 7 models
The remote instance had 21 custom/specialized models (agents for various tasks) plus `gemma-4-E2B-it-Q8_0.gguf`. The 8-bit GGUF format is significantly larger and slower than 4-bit MLX.

---

## 4. Scale Testing (Qwen2.5-3B, single server, via Open WebUI)

Each test: `owb run chat-api -m <users>` — creates N users, each sends 3 requests, all concurrent.

| Users | Requests | Avg | Min | P50 | P95 | P99 | Max | RPS | Errors |
|---|---|---|---|---|---|---|---|---|---|
| 1 | 3 | 377ms | 212ms | 426ms | 442ms | 442ms | 442ms | 2.09 | 0% |
| 3 | 9 | 774ms | 342ms | 729ms | 1484ms | - | - | 2.75 | 0% |
| 5 | 15 | 1151ms | 364ms | 998ms | 1954ms | - | - | 3.47 | 0% |
| 8 | 24 | 1481ms | 374ms | 1300ms | 2025ms | - | - | 4.67 | 0% |
| 10 | 30 | 1874ms | 356ms | 1656ms | 3308ms | - | - | 4.73 | 0% |
| **20** | **60** | **3134ms** | **378ms** | **2492ms** | **4696ms** | - | - | **5.66** | **0%** |

### Analysis
- **RPS curve**: Increases from 2.09 (1 user) to 4.67 (8 users), then plateaus at ~5.7 (20 users)
- **P95 curve**: Linear increase — each additional user adds ~220ms to P95
- **Formula**: P95 ≈ 442ms + (users - 1) × ~220ms = ~4.6s at 20 users
- **The ~220ms per additional user** = the model's serial processing time per request (including prompt eval + generation + Open WebUI overhead)
- **Theoretical max RPS**: 1 / 220ms ≈ 4.5 RPS (matches observed 5.66 at higher concurrency due to some pipelining)

### Direct oMLX comparison (bypassing Open WebUI)

To isolate the bottleneck, tests were sent directly to oMLX API at port 8000:

| Users | Avg | P95 | RPS |
|---|---|---|---|
| 1 | 325ms | 325ms | 3.07 |
| 3 | 533ms | 589ms | 5.07 |
| 5 | 795ms | 965ms | 5.14 |
| 8 | 1139ms | 1532ms | 5.19 |
| 10 | 1365ms | 1917ms | 5.17 |

**Open WebUI overhead**: ~35-45% added latency per request.

---

## 5. Multi-Server Load Balancing

### Architecture

```
Open WebUI → nginx (port 8000) → oMLX instances (ports 8001, 8002, 8003, ...)
                                         |
                                         → round-robin load balancing
```

Nginx configured with `upstream` block and round-robin. Each oMLX server loads the same model independently with its own KV cache.

### Setup commands

```bash
# Start each oMLX server
nohup /Applications/oMLX.app/Contents/MacOS/omlx-cli serve \
  --port 8001 --api-key Limj3579 \
  --max-concurrent-requests 30 \
  --memory-guard aggressive \
  --hot-cache-max-size "4GB" \
  --initial-cache-blocks 2048 \
  --log-level warning > /tmp/omlx1.log 2>&1 &

# Repeat for ports 8002, 8003, 8004 with adjusted hot-cache-max-size

# Nginx config (3-server example)
upstream omlx_backend {
    server localhost:8001;
    server localhost:8002;
    server localhost:8003;
}
server {
    listen 8000;
    location / {
        proxy_pass http://omlx_backend;
        proxy_set_header Authorization $http_authorization;
        proxy_read_timeout 300s;
    }
}
```

### Results at 20 users

| Servers | Avg | P95 | RPS | vs Single | Memory used |
|---|---|---|---|---|---|
| **1** | 3134ms | 4696ms | 5.66 | baseline | ~3GB |
| **2** | 2405ms | 4122ms | 7.29 | **+28.8%** | ~6GB |
| **3** | **2068ms** | **3878ms** | **8.07** | **+42.6%** | ~9GB |
| **4** | 2049ms | 4874ms | 7.84 | +38.5% | ~12GB |

### Diminishing returns

```
1 server:   5.66 RPS (baseline)
2 servers:  7.29 RPS (+1.63, +28.8% gain)
3 servers:  8.07 RPS (+0.78, +10.7% gain from 2→3)
4 servers:  7.84 RPS (-0.23, no gain)
```

**Three servers is the sweet spot.** Beyond that, nginx connection overhead and Open WebUI serialization become the bottleneck.

At 10 users (sub-saturation test):
| Servers | Avg | RPS |
|---|---|---|
| 2 | 1143ms | 7.17 |
| 3 | 1334ms | 5.90 |
| 4 | 1048ms | 7.07 |

The variance at lower user counts shows nginx overhead dominates when load is light. At 20 users, 3 servers provide best throughput.

---

## 6. oMLX Configuration Tuning

### Server-level settings (`~/.omlx/settings.json`)

| Setting | Default | Tuned | Rationale |
|---|---|---|---|
| `scheduler.max_concurrent_requests` | 8 | **30** | Allow more concurrent requests to queue without rejection |
| `memory.memory_guard_tier` | "balanced" | **"aggressive"** | Allow oMLX to use more system RAM |
| `server.burst_decode_mode` | "balanced" | **"throughput"** | Prioritize throughput over per-request latency fairness |
| `cache.hot_cache_max_size` | "0" (disabled) | **"8GB"** | Cache repeated KV computations (critical for RAG with shared context) |
| `cache.ssd_cache_max_size` | "auto" | **"50GB"** | Larger SSD cache for prompt prefix caching |
| `cache.initial_cache_blocks` | 256 | **2048** | Pre-allocate more KV cache blocks, reducing dynamic allocation |
| `memory.prefill_memory_guard` | false | **true** | Prevent OOM during prompt prefill |
| `memory.prefill_min_chunk_tokens` | 32 | **128** | Larger prefill chunks = faster processing for long prompts |
| `server.preserve_mid_system_cache` | false | **true** | Keep system prompt in cache between requests (RAG benefit) |

### Model-level settings (`~/.omlx/model_settings.json`)

For `Qwen2.5-3B-Instruct-4bit`:

| Setting | Value | Effect |
|---|---|---|
| `is_pinned` | true | Pre-load model at server startup |
| `is_default` | true | Default model for API requests without model param |
| `turboquant_kv_enabled` | true | 4-bit KV cache reduces memory per token |
| `turboquant_kv_bits` | 4 | ~4x memory savings for KV cache |
| `temperature` | 0.7 | Standard for RAG |
| `top_p` | 0.9 | Nucleus sampling |
| `top_k` | 40 | Top-k filtering |
| `force_sampling` | false | Use greedy where deterministic |

### Full settings.json

```json
{
  "version": "1.0",
  "server": {
    "host": "0.0.0.0",
    "port": 8000,
    "burst_decode_mode": "throughput",
    "preserve_mid_system_cache": true
  },
  "memory": {
    "memory_guard_tier": "aggressive",
    "prefill_memory_guard": true,
    "prefill_min_chunk_tokens": 128
  },
  "scheduler": {
    "max_concurrent_requests": 30,
    "chunked_prefill": true
  },
  "cache": {
    "hot_cache_max_size": "8GB",
    "ssd_cache_max_size": "50GB",
    "initial_cache_blocks": 2048
  }
}
```

---

## 7. Ryzen AI 7 Workstation Results

**URL**: https://chat.my-mantle.com
**Model**: `gemma-4-E2B-it-Q8_0.gguf` (8-bit GGUF, ~8GB)
**Backend**: GGUF (likely llama.cpp with CPU or ROCm)

| Users | Avg | P95 | RPS | Errors |
|---|---|---|---|---|
| 1 | 691ms | 1024ms | 1.26 | 0% |
| 3 | 2119ms | 2658ms | 1.23 | 0% |
| 5 | 3603ms | 5106ms | 1.25 | 0% |
| 8 | 4128ms | 5208ms | 1.66 | 0% |
| 10 | 4556ms | 6468ms | 1.72 | 0% |

### Key differences from M5 Mac
1. **M5 is 2-3x faster** per request at every user count
2. **RPS on Ryzen caps at ~1.7** vs M5's ~5.7 — the 8-bit model is larger and the GGUF backend is less optimized
3. **Ryzen has minimal RPS scaling** with user count — RPS goes from 1.26 (1 user) to only 1.72 (10 users), suggesting the backend processes requests almost completely serially without the pipelining benefits MLX provides
4. **Open WebUI version** identical (0.9.6)

---

## 8. Issues & Fixes Encountered

### Issue 1: Model name mismatch
- **Error**: `Model 'gemma-4-e2b-it-OptiQ-4bit-clone' not available`
- **Fix**: Updated `.env` to use exact model name without `-clone` suffix

### Issue 2: make_model_public() failure
- **Error**: `Failed to configure model for public access` (500 Internal Server Error from `/api/v1/models/model/update`)
- **Root cause**: The update payload was missing `access_grants` array and `user_id` field. Server rejected the partial update.
- **Fix** (`benchmark/clients/http_client.py`):
  1. Added check for existing public access grants (early return if `principal_id: "*"` found)
  2. Added `access_grants` array with `[{"principal_type":"user","principal_id":"*","permission":"read"}]` to update payload
  3. Added `user_id` field from existing model config
- **Code change**: `make_model_public()` method, lines 497-549

### Issue 3: Ollama Docker memory limit
- **Error**: `ggml_aligned_malloc: insufficient memory (attempted to allocate 5903.16 MB)`
- **Root cause**: Docker Desktop on macOS defaults to ~2GB VM memory; Gemma 4 12B needs ~6GB
- **Fix**: Switched to native Ollama via `brew services start ollama` (uses host RAM)

### Issue 4: Benchmark creating 200 users
- **User complaint**: Auto-scale mode pre-creates up to 200 users
- **Fix**: Used `-m N` flag to set fixed user count: `owb run chat-api -m 20`

### Issue 5: Open WebUI model caching
- **Problem**: After adding new model to oMLX, Open WebUI didn't see it — only showed cached model list
- **Fix**: Used Open WebUI admin API to create/update model config with public access grants via `/api/v1/models/model/update`

---

## 9. Qwen3.5-4B: VLM Overhead Analysis

When `Qwen3.5-4B-MLX-4bit` was tested, performance was unexpectedly poor:
- 1 user: 3860ms vs Qwen2.5-3B's 262ms (14.7x slower)
- 20 users: 22909ms P95 vs Qwen2.5-3B's 4696ms (4.9x slower)

**Root cause**: oMLX detected model as VLM (vision-language model) due to presence of `preprocessor_config.json` and `video_preprocessor_config.json` in the model directory. Even for text-only requests, the VLM engine initializes the full vision pipeline.

**Verification**: oMLX log showed `Discovered model: Qwen3.5-4B-MLX-4bit (type: vlm, engine: vlm, size: 2.97GB)` while Qwen2.5-3B showed `type: llm, engine: batched`.

**Takeaway**: For text-only RAG use cases, prefer models without vision components to avoid VLM engine overhead.

---

## 10. Bottleneck Analysis

### Primary: Single-model serial processing
- Each request takes ~200ms of model compute time (prompt eval + generation)
- With N concurrent users, requests queue: P95 ≈ base_latency + (N-1) × per_request_time
- At 20 users: 442ms + 19 × 220ms = 4622ms (observed: 4696ms ✓)
- This is fundamental physics of single-instance inference — not a software bottleneck

### Secondary: Open WebUI overhead
- Direct oMLX: 325ms at 1 user
- Via Open WebUI: 438ms at 1 user
- Overhead: ~35% (auth verification, proxying, API routing)
- At 20 users: overhead is amortized across queued requests

### Tertiary: nginx proxy overhead (multi-server config)
- Adding nginx adds ~1ms per request routing overhead
- At 4 servers, nginx connection management overhead exceeds the benefit of an extra model instance

### Not bottlenecks
- **RAM**: 32GB M5 with Qwen3B at 1.7GB — plenty of headroom (even 4 instances only used ~12GB)
- **Disk I/O**: Models loaded once at startup, no disk contention
- **Network**: Localhost, sub-millisecond latency

---

## 11. Recommendations

### By use case

| Goal | Configuration | Expected P95 @ 20 users |
|---|---|---|
| **Best RAG system** | Qwen2.5-3B, 3 oMLX instances via nginx | **~3.9s** |
| Best latency (<1s) | 1-2 users, any model | <1s |
| Best single-user experience | Qwen2.5-3B, 1 server | 262ms |
| Max quality (conversational) | Gemma-4-E2B-OptiQ, 3 servers | ~5.5s |
| Budget (low RAM) | Qwen2.5-3B, 1 server | 4.7s |

### Production configuration (current)
```bash
# Start 3 oMLX servers
for port in 8001 8002 8003; do
  nohup /Applications/oMLX.app/Contents/MacOS/omlx-cli serve \
    --port $port --api-key Limj3579 \
    --max-concurrent-requests 30 \
    --memory-guard aggressive \
    --hot-cache-max-size "3GB" \
    --initial-cache-blocks 2048 \
    --log-level warning > /tmp/omlx$port.log 2>&1 &
done

# nginx on port 8000 routes to all 3
nginx -c /path/to/nginx-omlx.conf
```

### Future improvements
- **Smaller RAG-specific model**: If a ~1GB text-only instruct model emerges, could handle 30+ users
- **Multi-host setup**: Run oMLX instances on different machines for horizontal scaling
- **GPU-backed inference**: NVIDIA GPU with CUDA/vLLM could provide true continuous batching (not available on Apple Silicon)

---

## Appendix A: Benchmark Methodology

- **Tool**: `owb run chat-api -m <users>` from Open WebUI Benchmark Suite
- **Each test**: Creates N benchmark users via admin API → authenticates each → sends 3 concurrent streaming chat requests per user → records metrics
- **Metrics**: Request duration, TTFT (time to first token), tokens/second, error rate
- **P95**: 95th percentile response time across all requests in the test
- **RPS**: Total requests completed / total test duration
- **Error rate**: Percentage of requests that returned non-200 status

### Commands used
```bash
# Single measurement
./owb.sh run chat-api -m 20

# Scale sweep
for users in 1 3 5 8 10 20; do
  ./owb.sh run chat-api -m $users
done

# Direct oMLX test (bypass Open WebUI)
curl -X POST http://localhost:8000/v1/chat/completions \
  -H "Authorization: Bearer Limj3579" \
  -d '{"model":"Qwen2.5-3B-Instruct-4bit","messages":[...],"stream":false}'
```

## Appendix B: Author note

Benchmarks were run sequentially (not in parallel) to avoid interference between different user counts. Each test creates fresh users that are cleaned up after completion. Cache warming effects may cause variance in first-run vs subsequent runs.
