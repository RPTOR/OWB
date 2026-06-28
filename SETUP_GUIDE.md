# Open WebUI Multiuser RAG Setup Guide

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────┐
│                     Open WebUI (port 3001)                   │
│  ┌──────────────────────────────────────────────────────┐   │
│  │  Chat API → llama.cpp (port 8000)                    │   │
│  │  Embedding → oMLX (port 8001)                        │   │
│  │  Database → SQLite (WAL mode) + ChromaDB             │   │
│  └──────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────┘
```

**Key design decision**: Two separate servers to avoid contention between chat inference and document embedding generation.

---

## 1. Prerequisites

### Hardware
- Apple Silicon (M4/M5) with 16GB+ RAM — or — AMD Ryzen with 16GB+ RAM + Vulkan support
- 10GB+ free disk space for models

### Software
- Python 3.11+
- llama.cpp (latest build, b9828+)
- oMLX (macOS only, for embeddings)
- Open WebUI v0.9.x

---

## 2. Install llama.cpp

### macOS
```bash
# Download pre-built binary
curl -L -o /tmp/llama.tar.gz \
  "https://github.com/ggml-org/llama.cpp/releases/download/b9828/llama-b9828-bin-macos-arm64.tar.gz"
tar -xzf /tmp/llama.tar.gz -C /tmp/
# Binary at: /tmp/llama-b9828-bin-macos-arm64/llama-server
```

### Linux (Ryzen/AMD with Vulkan)
```bash
# Download Vulkan-enabled build
curl -L -o /tmp/llama.tar.gz \
  "https://github.com/ggml-org/llama.cpp/releases/download/b9828/llama-b9828-bin-ubuntu-vulkan-x64.tar.gz"
tar -xzf /tmp/llama.tar.gz -C /tmp/
# Binary at: /tmp/llama-b9828-bin-ubuntu-vulkan-x64/llama-server
```

---

## 3. Download Models

```bash
mkdir -p ~/models

# Qwen2.5-3B-Instruct (chat LLM) — 1.8GB Q4_K_M
curl -L -o ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  "https://huggingface.co/bartowski/Qwen2.5-3B-Instruct-GGUF/resolve/main/Qwen2.5-3B-Instruct-Q4_K_M.gguf"

# Optional: Qwen3-4B-Instruct-2507 (alternative chat LLM) — 2.5GB
curl -L -o ~/models/Qwen3-4B-Instruct-2507.Q4_K_M.gguf \
  "https://huggingface.co/MaziyarPanahi/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507.Q4_K_M.gguf"
```

### Embedding Model (oMLX/MLX format — macOS only)
The embedding model `Qwen3-Embedding-0.6B-4bit-DWQ` is auto-discovered by oMLX from HuggingFace. No manual download needed — oMLX handles it.

For **Linux/Ryzen**, you need a GGUF embedding model. Recommended: **Nomic AI's embedding models** served by llama.cpp:
- Or use any OpenAI-compatible embedding API

---

## 4. Start Servers

### Server 1: Chat LLM (llama.cpp on port 8000)

```bash
/path/to/llama-server \
  -m ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  --temp 0.7 --top-p 0.9 --top-k 40 \
  --flash-attn on \
  -ngl 99 `# offload all layers to GPU` \
  -c 16384 `# context window` \
  -np 2 `# parallel processing slots — KEY for concurrency` \
  -t 8 `# CPU threads` \
  --mlock `# lock model in RAM` \
  --port 8000 --host 0.0.0.0 --metrics
```

**Important flags for concurrency:**
| Flag | Value | Why |
|---|---|---|
| `-np` | **2** | Two parallel slots — 10-15 users comfortable, caps at ~8 RPS |
| `-ngl` | **99** | Offload all layers to GPU |
| `--flash-attn` | **on** | Reduces memory, improves throughput |
| `-c` | **16384** | Sufficient context for RAG |

### Server 2: Embeddings (oMLX on port 8001) — macOS only

```bash
/Applications/oMLX.app/Contents/MacOS/omlx-cli serve \
  --port 8001 --api-key Limj3579 \
  --max-concurrent-requests 10 \
  --memory-guard balanced \
  --log-level warning
```

For **Linux/Ryzen**: Use llama.cpp's embedding mode instead, or a separate embedding service.

---

## 5. Configure Open WebUI

### Chat API Connection
In Open WebUI Admin Settings → Connections:
- Add OpenAI-compatible endpoint: `http://localhost:8000/v1`
- API Key: (leave blank for llama.cpp)
- Model: `~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf` (LLM)

### Embedding Configuration
In Open WebUI Admin Settings → RAG Settings:
- **Embedding Engine**: `openai`
- **Embedding Model**: `Qwen3-Embedding-0.6B-4bit-DWQ` (macOS) or a GGUF embedding model (Linux)
- **API Base URL**: `http://localhost:8001/v1` (separate embedding server)
- **API Key**: `Limj3579`
- **Embedding Batch Size**: `32` (default is 1 — increase for faster ingestion)
- **Concurrent Requests**: `8`
- **Top-K**: `5`
- **Chunk Size**: `1000`
- **Chunk Overlap**: `100`

### SQLite (No action needed)
Open WebUI uses SQLite with **WAL mode** by default, which handles concurrent reads well.

---

## 6. Startup Scripts

### macOS (launchd)
Create `~/Library/LaunchAgents/com.user.llamacpp.plist`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.llamacpp</string>
    <key>ProgramArguments</key>
    <array>
        <string>/path/to/llama-server</string>
        <string>-m</string>
        <string>~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf</string>
        <string>--temp</string>
        <string>0.7</string>
        <string>--top-p</string>
        <string>0.9</string>
        <string>--top-k</string>
        <string>40</string>
        <string>--flash-attn</string>
        <string>on</string>
        <string>-ngl</string>
        <string>99</string>
        <string>-c</string>
        <string>16384</string>
        <string>-np</string>
        <string>2</string>
        <string>-t</string>
        <string>8</string>
        <string>--mlock</string>
        <string>--port</string>
        <string>8000</string>
        <string>--host</string>
        <string>0.0.0.0</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
```

### Linux (systemd)
Create `/etc/systemd/system/llama-vulkan.service`:
```ini
[Unit]
Description=llama.cpp LLM Server
After=network-online.target

[Service]
Type=simple
ExecStart=/path/to/llama-server \
  -m /home/user/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  --temp 0.7 --top-p 0.9 --top-k 40 \
  --flash-attn on -ngl 99 -c 16384 \
  -np 2 -t 8 --mlock \
  --port 8000 --host 0.0.0.0 --metrics
Restart=on-failure
User=user

[Install]
WantedBy=multi-user.target
```

---

## 7. Switching Between Models

Both models are stored in `~/models/`:
| Model | File | Size | Quality | Speed |
|---|---|---|---|---|
| **Qwen2.5-3B** (default) | `Qwen2.5-3B-Instruct-Q4_K_M.gguf` | **1.8GB** | Good | **Fastest** |
| **Qwen3-4B** (alternative) | `Qwen3-4B-Instruct-2507.Q4_K_M.gguf` | **2.5GB** | Similar | ~40% slower |

To swap:
1. Stop server: `sudo systemctl stop llama-vulkan`
2. Edit service file: change `-m` path to other model
3. Restart: `sudo systemctl restart llama-vulkan`
4. Update model name in Open WebUI settings

---

## 8. Benchmark Reference Results

### M5 Mac (32GB) — llama.cpp -np 2, Qwen2.5-3B

| Users | Avg | P95 | RPS | Errors |
|---|---|---|---|---|
| 1 | 377ms | 442ms | 2.1 | 0% |
| 5 | 866ms | 1729ms | 4.4 | 0% |
| **10** | **1058ms** | **1438ms** | **7.5** | **0%** |
| **15** | **1423ms** | **1964ms** | **8.2** | **0%** |
| **20** | **1982ms** | **2667ms** | **8.3** | **0%** |

### Ryzen AI 7 — llama.cpp -np 2, Qwen2.5-3B (for comparison)

| Users | Avg | P95 | RPS | Errors |
|---|---|---|---|---|
| 10 | 1425ms | 1994ms | 6.0 | 0% |
| 15 | 2053ms | 2737ms | 6.4 | 0% |

---

## 9. Performance Tuning Summary

| Setting | Default | Tuned | Impact |
|---|---|---|---|
| `-np` (parallel slots) | 1 | **2** | +16% RPS at 10 users |
| `--flash-attn` | off | **on** | Reduces memory usage |
| `-ngl` | 0 (CPU) | **99** (GPU) | ~3x faster |
| Embedding batch size | 1 | **32** | 32x faster ingestion |
| Embedding concurrent req | auto | **8** | Parallel embedding gen |
| Separate embedding server | No | **Yes** | No chat contention |

---

## 10. Troubleshooting

### Embeddings not working after switching to llama.cpp
If you replaced oMLX with llama.cpp on port 8000, the embedding endpoint is gone. Fix:
1. Run oMLX on a separate port (e.g., 8001) for embeddings
2. Update Open WebUI RAG config → `openai_api_base_url` → `http://localhost:8001/v1`

### High P95 at low user counts
Check if `-np` is set. With `-np 1`, requests queue up. With `-np 2`, two slots process in parallel.

### Model not found in Open WebUI
Ensure the model is registered:
```bash
# Via API (admin token required)
curl -X POST http://localhost:3001/api/v1/models/model/update \
  -H "Authorization: Bearer <token>" \
  -H "Content-Type: application/json" \
  -d '{"id":"<model_path>","access_grants":[{"resource_type":"model","resource_id":"<model_path>","principal_type":"user","principal_id":"*","permission":"read"}]}'
```

### "Model not available" for non-admin users
The model needs an access grant with `principal_id: "*"` (all users). See command above.
