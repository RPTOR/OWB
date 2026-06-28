# Recommended Setup for Open WebUI on macOS

> **Date**: 2026-06-28
> **Based on**: Final benchmark findings after iterative testing of oMLX, Ollama, and llama.cpp nightly

---

## Architecture

```
Open WebUI (port 3001)
  ├── Chat API     → llama.cpp nightly (port 8000) — Qwen2.5-3B, -np 2
  ├── Embeddings   → oMLX (port 8001)              — Qwen3-Embedding-0.6B
  └── Database     → SQLite (WAL mode, built-in)
```

**Key decision**: Two separate servers avoid contention between chat inference (~8 RPS) and document embedding generation.

---

## Why llama.cpp + -np 2 over oMLX

| Config | Avg @ 20 users | P95 @ 20 users | RPS | RAM |
|---|---|---|---|---|
| oMLX (1 server) | 3134ms | 4696ms | 5.66 | ~3GB |
| oMLX (3 servers + nginx) | 2068ms | 3878ms | 8.07 | ~9GB |
| **llama.cpp -np 2 (1 server)** | **1982ms** | **2667ms** | **8.3** | **~1.8GB** |

llama.cpp nightly with `-np 2` matches 3-server oMLX throughput using a **single server** and ~5x less RAM.

---

## 1. Install llama.cpp Nightly

```bash
curl -L -o /tmp/llama.tar.gz \
  "https://github.com/ggml-org/llama.cpp/releases/download/b9828/llama-b9828-bin-macos-arm64.tar.gz"
tar -xzf /tmp/llama.tar.gz -C /tmp/
# Binary: /tmp/llama-b9828-bin-macos-arm64/llama-server
```

## 2. Download Model

```bash
mkdir -p ~/models

curl -L -o ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  "https://huggingface.co/bartowski/Qwen2.5-3B-Instruct-GGUF/resolve/main/Qwen2.5-3B-Instruct-Q4_K_M.gguf"
```

## 3. Start Servers

### Chat LLM (llama.cpp, port 8000)

```bash
/path/to/llama-server \
  -m ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  --temp 0.7 --top-p 0.9 --top-k 40 \
  --flash-attn on \
  -ngl 99 \
  -c 16384 \
  -np 2 \
  -t 8 \
  --mlock \
  --port 8000 --host 0.0.0.0 --metrics
```

| Flag | Value | Why |
|---|---|---|
| `-np` | **2** | Two parallel slots — key for concurrency, +16% RPS over default |
| `-ngl` | **99** | Offload all layers to GPU (Metal) |
| `--flash-attn` | **on** | Lower memory, higher throughput |
| `-c` | **16384** | Sufficient context for RAG |

### Embeddings (oMLX, port 8001)

```bash
/Applications/oMLX.app/Contents/MacOS/omlx-cli serve \
  --port 8001 --api-key <your-key> \
  --max-concurrent-requests 10 \
  --memory-guard balanced \
  --log-level warning
```

The embedding model `Qwen3-Embedding-0.6B-4bit-DWQ` is auto-discovered by oMLX from HuggingFace.

## 4. Open WebUI Configuration

### Chat Connection
Admin Settings → Connections → Add OpenAI-compatible endpoint:
- **URL**: `http://localhost:8000/v1`
- **API Key**: (leave blank for llama.cpp)
- **Model**: `~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf`

### Embedding & RAG Configuration

**Why a separate embedding server**: When switching from oMLX to llama.cpp for the chat LLM (port 8000), the embedding endpoint is lost — llama.cpp server does not serve OpenAI-compatible embeddings by default. A separate oMLX server (port 8001) is required.

Admin Settings → RAG Settings:

| Setting | Value | Why |
|---|---|---|
| **Embedding Engine** | `openai` | OpenAI-compatible API |
| **Embedding Model** | `Qwen3-Embedding-0.6B-4bit-DWQ` | Auto-discovered by oMLX from HuggingFace |
| **API Base URL** | `http://localhost:8001/v1` | Separate embedding server (no chat contention) |
| **API Key** | `<your-omlx-key>` | oMLX API key |
| **Embedding Batch Size** | `32` | **Changed from default 1** — 32x faster ingestion |
| **Concurrent Requests** | `8` | **Changed from default auto/1** — parallel embedding generation |
| **Top-K** | `5` | Standard RAG setting |
| **Chunk Size** | `1000` | Standard RAG setting |
| **Chunk Overlap** | `100` | Standard RAG setting |

> **For Linux/Ryzen**: oMLX is not available. Use llama.cpp's embedding mode (`--embedding` flag) on a separate port, or a dedicated embedding service like Nomic AI.

## 5. Expected Performance

### M5 Mac (32GB) — llama.cpp -np 2, Qwen2.5-3B

Chat LLM benchmarks via `owb run chat-api -m <users>`:

| Users | Avg | P95 | RPS | Errors |
|---|---|---|---|---|
| 1 | 377ms | 442ms | 2.1 | 0% |
| 5 | 866ms | 1729ms | 4.4 | 0% |
| 10 | 1058ms | 1438ms | 7.5 | 0% |
| 15 | 1423ms | 1964ms | 8.2 | 0% |
| **20** | **1982ms** | **2667ms** | **8.3** | **0%** |

### Ryzen AI 7 — llama.cpp -np 2, Qwen2.5-3B (for comparison)

| Users | Avg | P95 | RPS | Errors |
|---|---|---|---|---|
| 10 | 1425ms | 1994ms | 6.0 | 0% |
| 15 | 2053ms | 2737ms | 6.4 | 0% |

## 6. Tuning Summary

| Setting | Default | Tuned | Impact |
|---|---|---|---|
| `-np` (parallel slots) | 1 | **2** | +16% RPS at 10 users |
| `--flash-attn` | off | **on** | Lower memory usage |
| `-ngl` | 0 (CPU) | **99** (GPU) | ~3x faster |
| Embedding batch size | 1 | **32** | 32x faster ingestion |
| Embedding concurrent req | auto | **8** | Parallel embedding gen |
| Separate embedding server | No | **Yes** | No chat/embedding contention |
