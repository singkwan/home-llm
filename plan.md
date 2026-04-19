# Run Qwopus-GLM-18B-Merged-GGUF locally on WSL Ubuntu

## Context

Goal: spin up [`KyleHessling1/Qwopus-GLM-18B-Merged-GGUF`](https://huggingface.co/KyleHessling1/Qwopus-GLM-18B-Merged-GGUF) on the user's local machine, all from inside WSL Ubuntu (no Windows-side filesystem use).

Hardware (verified): RTX 4090 (24 GB VRAM, driver 591.74 / CUDA 13.1 from Windows), Ryzen 9 5900X (24 threads), 31 GB RAM. The model is a single 9.84 GB Q4_K_M GGUF — fits entirely in VRAM with ~14 GB headroom for KV cache and context.

Runtime decision (from user): **llama.cpp as primary** (browser UI via `llama-server`) **+ Ollama also registered** so other Ollama-aware clients work later. The author of the model explicitly recommends llama.cpp with `--flash-attn on --n-gpu-layers 99` and a custom Qwen3.5 chat template.

All work lives in `/home/singkwan/home_llm/` (Linux fs, fast).

---

## Pre-flight check

Only items that required action. (Inert context — GPU model, driver/toolkit compatibility, gcc, free disk, project dir — is in the Context section above.)

| Item | Problem | Action taken | Status | Validation |
|---|---|---|---|---|
| `nvcc` on PATH resolved to CUDA 10.1 (apt `nvidia-cuda-toolkit` shadowed the 12.6 toolkit) | wrong `nvcc` wins | removed old pkg; appended `/usr/local/cuda-12.6/bin` to PATH in `~/.bashrc` | ✅ done | `dpkg -l nvidia-cuda-toolkit` → not installed; `/usr/local/cuda-12.6/bin/nvcc --version` → `release 12.6, V12.6.20` |
| `~/.local/bin` came after `/usr/bin` on PATH | masked user-installed binaries (e.g. cmake) | prepended `~/.local/bin` to PATH in `~/.bashrc` | ✅ done | `which cmake` → `~/.local/bin/cmake` (was `/usr/bin/cmake`) |
| cmake 3.16.3 (Ubuntu 20.04 default) too old | llama.cpp needs ≥ 3.18 | `uv tool install --force cmake` (used uv, not pip, for consistency) | ✅ done | `cmake --version` → `cmake version 4.3.1` |
| `libcurl4-openssl-dev` missing | needed for `-DLLAMA_CURL=ON` | `sudo apt install` | ✅ done | `dpkg -l libcurl4-openssl-dev` → `ii ... 7.68.0-1ubuntu2.25` |
| `ccache` missing | speeds rebuilds | `sudo apt install` | ✅ done | `ccache --version` → `3.7.7` |
| HuggingFace CLI: old `huggingface-cli` lacked `download` | can't download model | `uv tool install "huggingface_hub[cli]"` (provides new `hf` command) | ✅ done | `which hf` → `~/.local/bin/hf`; hub 1.11.0 |
| **Stale CUDA-10 packages** (`libcublas10`, `libcublaslt10`, `libcudart10.1`) survived the `nvidia-cuda-toolkit` remove; first build linker picked up `libcublas.so.10` and failed with `undefined reference to cublasGetStatusString` (added in cuBLAS 11.4) | linker grabs wrong cuBLAS | `sudo apt remove libcublas10 libcublaslt10 libcudart10.1 && sudo apt autoremove` | ✅ done | `ldconfig -p \| grep cublas` → only `.so.12` entries; `/lib/x86_64-linux-gnu/libcublas*` gone |
| `ollama` not installed | needed for step 6 | install in step 6 | ⏳ pending | — |

---

## Layout

```
/home/singkwan/home_llm/
├── llama.cpp/           # source build with CUDA
├── models/
│   └── Qwopus-GLM-18B-Healed-Q4_K_M.gguf    # 9.84 GB
├── templates/
│   └── qwen35.jinja     # only if GGUF metadata template doesn't work
├── Modelfile            # Ollama wrapper around the same GGUF
└── run-server.sh        # convenience launcher for llama-server
```

---

## Step execution status

| # | Step | Status | Validation output |
|---|---|---|---|
| 1 | Download GGUF in background | ✅ done | `ls -lh models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf` → `9.2G` (9,836,641,632 bytes, matches the 9.84 GB target) |
| 2 | Fix CUDA env + install missing build deps | ✅ done | see pre-flight table above; `~/.bashrc` has CUDA + `~/.local/bin` PATH blocks appended |
| 3 | Clone + build llama.cpp with CUDA (arch 89) | ✅ done | clone: `9e5647a`. First build failed at 66% (`cublasGetStatusString` link error from stale CUDA-10 apt packages — see pre-flight). After purging those, rebuild succeeded in 185s on 24 threads. `ldd llama-server \| grep cublas` → `libcublas.so.12 → /usr/local/cuda/.../libcublas.so.12` ✅ |
| 4 | Inspect chat template in GGUF | ✅ done | `llama-gguf … r n` shows `kv[31]: tokenizer.chat_template` is embedded; architecture key is `qwen35`. No external `.jinja` file needed — `--jinja` reads from metadata |
| 5 | Write `run-server.sh` + launch llama-server on `:8080` | ✅ done | server log: `model loaded`, `server is listening on http://0.0.0.0:8080`. Chat template loaded with `<\|im_start\|>` markers + `<think>` reasoning blocks. VRAM: 17.1 GB used (was 2.5 GB idle). Smoke test via `/v1/chat/completions`: **70.5 tok/s generation**, 100 tok/s prompt processing (author claimed ~66) |
| 6 | Install Ollama + register model via Modelfile | ✅ done | `ollama --version` → 0.21.0 (WSL has no systemd, so launched manually: `nohup ollama serve &`, PID in `ollama.pid`). `ollama create qwopus-18b -f Modelfile` took 24s, copied 9.2 GB blob to `~/.ollama/models/blobs`. `ollama list` → `qwopus-18b:latest  9.8 GB`. **No `ollama run` smoke test** — left for the user to run later (would conflict with the live llama-server) |
| 7 | End-to-end verification | ✅ done (llama-server path) / ⏳ deferred (ollama run) | nvcc 12.6 ✅, VRAM jumped 2.5→17.1 GB ✅, API answered ✅, ollama registered ✅. `ollama run qwopus-18b` deferred until user is ready (requires stopping llama-server first to free VRAM) |

## Steps

### 1. Kick off the 9.84 GB GGUF download in the background (first, so it runs while we do the rest)

> **What actually happened:** the pre-installed `huggingface-cli` was too old (missing `download` subcommand). Switched Python-tool installs from pip → `uv` (which was already present at `~/.local/bin/uv`). Installed with `uv tool install "huggingface_hub[cli]"` — the new package (1.11.0) ships `hf` as the supported CLI and flags old `huggingface-cli` as deprecated. Final download command shown below.

```bash
# one-time tool install (user-wide, isolated venv under ~/.local/share/uv/tools/)
uv tool install "huggingface_hub[cli]"

mkdir -p /home/singkwan/home_llm/models
cd /home/singkwan/home_llm

nohup hf download \
  KyleHessling1/Qwopus-GLM-18B-Merged-GGUF \
  Qwopus-GLM-18B-Healed-Q4_K_M.gguf \
  --local-dir models \
  > download.log 2>&1 &

echo $! > download.pid
```

Check progress any time with `tail -f download.log`. Public repo, no auth. File lands at `/home/singkwan/home_llm/models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf`.

Steps 2–4 below are independent of the download, so they run in parallel with it. Step 5 (`llama-gguf … | grep template`) is the first place we actually need the file — by then the download should be done; if not, just wait on it (`wait $(cat download.pid)`).

### 2. Fix the CUDA environment + install missing build deps

CUDA 12.6 toolkit is already at `/usr/local/cuda-12.6/`. Two problems to fix:

**a) Remove the conflicting old apt package** (it ships `nvcc` 10.1 into `/usr/bin` and wins on PATH):

```bash
sudo apt remove -y nvidia-cuda-toolkit
```

**b) Put CUDA 12.6 on PATH permanently:**

```bash
cat >> ~/.bashrc <<'EOF'

# CUDA 12.6 (WSL)
export PATH=/usr/local/cuda-12.6/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda-12.6/lib64:$LD_LIBRARY_PATH
EOF
source ~/.bashrc
nvcc --version    # MUST show 12.6, not 10.1
```

**c) Install the few missing build deps** (everything else is already present):

```bash
sudo apt update
sudo apt install -y libcurl4-openssl-dev ccache
```

**d) Upgrade cmake** (system one is 3.16, llama.cpp needs ≥ 3.18):

> **What actually happened:** used `uv tool install cmake` instead of pip (for consistency with step 1). Got cmake 4.3.1. Also had to force with `--force` because a stale old cmake wrapper was already at `~/.local/bin/cmake`.
> Separately: PATH had `/usr/bin` **before** `~/.local/bin`, so the system 3.16 kept winning. Appended `export PATH=$HOME/.local/bin:$PATH` to `~/.bashrc` so user-installed tools take priority.

```bash
uv tool install --force cmake
# ensure ~/.local/bin comes before /usr/bin (added to ~/.bashrc)
export PATH=$HOME/.local/bin:$PATH
cmake --version    # now: cmake version 4.3.1
```

### 3. Build llama.cpp with CUDA

```bash
cd /home/singkwan/home_llm
git clone https://github.com/ggml-org/llama.cpp
cd llama.cpp
cmake -B build -DGGML_CUDA=ON -DLLAMA_CURL=ON \
  -DCMAKE_CUDA_COMPILER=/usr/local/cuda-12.6/bin/nvcc \
  -DCMAKE_CUDA_ARCHITECTURES=89    # 89 = Ada Lovelace (RTX 4090)
cmake --build build --config Release -j
```

Resulting binaries: `build/bin/llama-server`, `build/bin/llama-cli`, `build/bin/llama-gguf` (used to inspect metadata).

### 4. Wait for the download to finish, then check the chat template

```bash
cd /home/singkwan/home_llm
wait $(cat download.pid) 2>/dev/null || true    # no-op if already finished
ls -lh models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf  # expect ~9.84 GB
```

Most modern GGUFs embed a Jinja chat template in metadata. Check:

```bash
./llama.cpp/build/bin/llama-gguf models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf r n | grep -i template
```

- If a `tokenizer.chat_template` entry is present → no extra work; llama-server will use it automatically.
- If not → grab one from a Qwen3.5-family source repo (e.g. `Jackrong/Qwopus3.5-9B-v3.5` on HF, the source for layers 0–31) and save to `templates/qwen35.jinja`. Pass via `--chat-template-file`.

### 5. Launch llama-server (browser UI on :8080)

Create `/home/singkwan/home_llm/run-server.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

./llama.cpp/build/bin/llama-server \
  -m models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf \
  --host 0.0.0.0 --port 8080 \
  --ctx-size 65536 \
  --n-gpu-layers 99 \
  --flash-attn on \
  --jinja
  # add: --chat-template-file templates/qwen35.jinja  (only if step 4 needed it)
```

`chmod +x run-server.sh && ./run-server.sh`, then open `http://localhost:8080` in the Windows browser — WSL2 forwards localhost automatically.

Flags map directly to author's recommendations. `--jinja` tells llama-server to honor the embedded/file Jinja template instead of the legacy hardcoded ones.

### 6. Register the same model with Ollama

Install Ollama in WSL:

```bash
curl -fsSL https://ollama.com/install.sh | sh
```

Create `/home/singkwan/home_llm/Modelfile`:

```
FROM /home/singkwan/home_llm/models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf
PARAMETER num_ctx 65536
PARAMETER num_gpu 99
# TEMPLATE """..."""   # paste Qwen3.5 jinja here only if step 4 showed it's missing
```

Register it (Ollama copies the GGUF into `~/.ollama/models/blobs` — accept the ~10 GB duplication for simplicity):

```bash
cd /home/singkwan/home_llm
ollama create qwopus-18b -f Modelfile
ollama list
```

Note: don't run `llama-server` and `ollama serve` against the GPU at the same time — together they'd exceed VRAM. Use one or the other.

---

## Critical files to be created

- `/home/singkwan/home_llm/llama.cpp/` — cloned repo, CUDA build
- `/home/singkwan/home_llm/models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf` — the model
- `/home/singkwan/home_llm/run-server.sh` — launcher
- `/home/singkwan/home_llm/Modelfile` — Ollama wrapper
- `/home/singkwan/home_llm/templates/qwen35.jinja` — only if GGUF didn't ship one

## Verification

0. **CUDA env clean:** `nvcc --version` reports **12.6**, not 10.1. `which nvcc` resolves under `/usr/local/cuda-12.6/`.
1. **Build OK:** `./llama.cpp/build/bin/llama-server --version` prints a version with `CUDA` listed in capabilities.
2. **GPU offload OK:** start `run-server.sh`, watch `nvidia-smi` in another shell — VRAM use should jump from idle ~2.5 GB to ~13–16 GB.
3. **Chat works end-to-end:** open `http://localhost:8080`, send "Write a haiku about WSL." Expect coherent output at ~50–66 tok/s (server logs print throughput).
4. **API works:** `curl http://localhost:8080/v1/chat/completions -H "Content-Type: application/json" -d '{"model":"qwopus","messages":[{"role":"user","content":"hi"}]}'` returns a non-empty assistant message.
5. **Ollama path works:** stop llama-server, then `ollama run qwopus-18b "hi"` produces output and `nvidia-smi` again shows GPU use.
6. **Sanity on chat template:** if responses contain visible `<|im_start|>` / `<|im_end|>` tokens or look malformed, the template wasn't applied — revisit step 4 and pass `--chat-template-file`.
