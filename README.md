# home-llm

Local setup for running [`KyleHessling1/Qwopus-GLM-18B-Merged-GGUF`](https://huggingface.co/KyleHessling1/Qwopus-GLM-18B-Merged-GGUF) (9.84 GB Q4_K_M) on an RTX 4090 under WSL Ubuntu. Two runtimes are wired up against the same GGUF:

- **llama.cpp `llama-server`** on `:8080` — primary, browser UI
- **Ollama** as model `qwopus-18b` on `:11434` — for Ollama-aware clients

Only one runtime may hold the model in VRAM at a time (~17 GB / 24 GB).

## Contents

| File | Purpose |
|---|---|
| `run-server.sh` | Launch `llama-server` with Flash-Attn, 65 k context, full GPU offload |
| `Modelfile` | Ollama model definition (`ollama create qwopus-18b -f Modelfile`) |
| `plan.md` | Full build + setup walkthrough (CUDA toolkit, llama.cpp build, validation) |
| `skills/llm-service/` | Operational runbook (start/stop/switch runtimes, debugging) |

## Not in this repo

Everything needed to reproduce is here, but the heavy artifacts are gitignored:

- `models/` — the 9.84 GB GGUF (download from HuggingFace)
- `llama.cpp/` — clone and build per `plan.md`
- `*.log`, `*.pid` — runtime state

## Quickstart (after following `plan.md`)

```bash
./run-server.sh           # llama.cpp on :8080
# or
ollama create qwopus-18b -f Modelfile && ollama run qwopus-18b
```
