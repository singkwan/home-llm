---
name: llm-service
description: Manage the local LLM runtime for this project — start, stop, restart, switch between, check status, or debug llama-server (llama.cpp on :8080) and Ollama (on :11434). Use whenever the user asks to "start the model", "stop the server", "is the model running", "switch to ollama / to llama.cpp", "restart", or troubleshoot model load / VRAM issues. Always status-check first; never run both runtimes loaded at once (single 24 GB GPU).
---

# llm-service

Operational skill for the two LLM runtimes in `/home/singkwan/home_llm`.

## Runtimes

| Runtime | Port | Launcher | PID file | Log file | VRAM when serving |
|---|---|---|---|---|---|
| **llama-server** (llama.cpp, primary) | 8080 | `./run-server.sh` | `server.pid` | `server.log` | ~17 GB |
| **Ollama** (registered as `qwopus-18b`) | 11434 | `ollama serve` | `ollama.pid` | `ollama.log` | ~14–17 GB *only when a model is loaded* |

Same Q4_K_M GGUF underneath. RTX 4090 has 24 GB VRAM total — **only one runtime may hold the model at once**, otherwise OOM.

`ollama serve` (the daemon) on its own holds **zero** VRAM; VRAM is taken when an actual `ollama run` / API request loads the model. So the conflict is *llama-server live* ↔ *ollama actively serving the model*, not the daemon itself.

## ALWAYS status-check first

Before any start/stop/switch, run this. Never assume state.

```bash
cd /home/singkwan/home_llm

LL_PID=$(cat server.pid 2>/dev/null || true)
LL_RUN=$([[ -n "$LL_PID" ]] && kill -0 "$LL_PID" 2>/dev/null && echo yes || echo no)
LL_HTTP=$(curl -sf -m 1 http://localhost:8080/v1/models > /dev/null && echo responding || echo no)

OL_PID=$(cat ollama.pid 2>/dev/null || true)
OL_RUN=$([[ -n "$OL_PID" ]] && kill -0 "$OL_PID" 2>/dev/null && echo yes || echo no)
OL_HTTP=$(curl -sf -m 1 http://localhost:11434/api/tags > /dev/null && echo responding || echo no)
OL_LOADED=$(curl -sf -m 1 http://localhost:11434/api/ps 2>/dev/null \
  | python3 -c "import sys,json; d=json.load(sys.stdin); print(','.join(m['name'] for m in d.get('models',[])) or 'none')" 2>/dev/null || echo unknown)

VRAM=$(nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader)

printf "llama-server: pid=%s running=%s http=%s\n" "${LL_PID:-—}" "$LL_RUN" "$LL_HTTP"
printf "ollama serve: pid=%s running=%s http=%s loaded=%s\n" "${OL_PID:-—}" "$OL_RUN" "$OL_HTTP" "$OL_LOADED"
printf "GPU memory:   %s\n" "$VRAM"
```

Interpret the output:
- llama-server `running=yes http=responding` → fully up, serving on :8080
- llama-server `running=yes http=no` → still loading (warmup takes ~5–10 s after start) — wait + retry
- ollama `loaded=none` → daemon up, no model in VRAM (safe to also run llama-server)
- ollama `loaded=qwopus-18b:latest` → model is in VRAM (would conflict)

## Operations

### Start llama-server
1. Run the status check.
2. If `LL_RUN=yes`: tell the user it's already running, point them at http://localhost:8080.
3. If `OL_LOADED` includes `qwopus-18b`: **stop Ollama first** (see "Unload Ollama model" below) — confirm with the user before doing it.
4. Otherwise: start it.
   ```bash
   cd /home/singkwan/home_llm
   nohup ./run-server.sh > server.log 2>&1 &
   echo $! > server.pid
   disown %1 2>/dev/null || true
   ```
5. Wait ~6 s, re-run status. Confirm `server is listening on http://0.0.0.0:8080` in `server.log`.

### Stop llama-server
```bash
cd /home/singkwan/home_llm
kill "$(cat server.pid 2>/dev/null)" 2>/dev/null && rm -f server.pid
# fallback if PID file missing
pkill -f "llama.cpp/build/bin/llama-server" 2>/dev/null
```
Re-run status, confirm `running=no` and VRAM dropped back near idle (~2.5 GB).

### Start Ollama daemon (no GPU impact)
1. Run the status check.
2. If `OL_RUN=yes`: already running, do nothing.
3. Else:
   ```bash
   cd /home/singkwan/home_llm
   nohup ollama serve > ollama.log 2>&1 &
   echo $! > ollama.pid
   disown %1 2>/dev/null || true
   ```
4. Wait ~3 s, confirm `OL_HTTP=responding`.

### Run a model with Ollama (loads into VRAM — conflicts with live llama-server)
1. Status check. If llama-server is running, **stop it first** (confirm with user).
2. Make sure ollama daemon is up (start if needed, see above).
3. Then either interactive: `ollama run qwopus-18b` — or one-shot: `ollama run qwopus-18b "<prompt>"`.

### Unload Ollama model (free VRAM, keep daemon)
```bash
curl -s -X POST http://localhost:11434/api/generate \
  -H "Content-Type: application/json" \
  -d '{"model":"qwopus-18b","keep_alive":0}' > /dev/null
```
Re-check `/api/ps` — should return empty models list.

### Stop Ollama daemon entirely
```bash
cd /home/singkwan/home_llm
kill "$(cat ollama.pid 2>/dev/null)" 2>/dev/null && rm -f ollama.pid
pkill -f "ollama serve" 2>/dev/null
```

### Switch runtime
- "switch to ollama": stop llama-server → ensure ollama daemon up → `ollama run qwopus-18b` (or instruct user to hit :11434).
- "switch to llama.cpp / llama-server": unload any ollama model (or stop daemon) → start llama-server → confirm.

### Restart
- "restart" with no qualifier and llama-server is current → stop it → start it. Same for Ollama.

## Debugging

When something looks wrong, gather (in this order, stop at first cause found):

1. Status check (above).
2. `nvidia-smi` — is VRAM where you expect? Any other process holding GPU?
3. `tail -50 server.log` or `tail -50 ollama.log` — load errors, OOM, segfaults, port conflicts.
4. `ss -ltnp 2>/dev/null | grep -E ":8080|:11434"` — is something else on the port?
5. `ldd llama.cpp/build/bin/llama-server | grep -E "cuda|cublas"` — should show only `.so.12` paths (CUDA 12.6). If `.so.10` shows up, the build is poisoned by stale CUDA-10 packages and needs a rebuild.

Common failure modes:
- **OOM on load**: another process (or the *other* runtime) holds VRAM. Check `nvidia-smi`'s process list.
- **Port already in use**: another instance still alive (PID file got removed or leaked). `pkill -f` the stragglers.
- **`server is listening` never appears in `server.log`**: model load failed — read the lines just above for the actual error (likely architecture mismatch, missing chat template, or VRAM shortage).

## Hard rules

- **Never** start a second runtime that would load a model into VRAM while one is already loaded — confirm with the user before stopping anything.
- **Never** run `sudo` from this skill — none of these operations need root. (If a step seems to need it, something else is wrong.)
- **Never** kill a process without first confirming via the status check that it's the right PID, and never `kill -9` unless a normal `kill` (TERM) was already tried and ignored for >5 s.
