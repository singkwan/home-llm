#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# CUDA runtime libs (driver libs come from /usr/lib/wsl/lib via WSL)
export LD_LIBRARY_PATH=/usr/local/cuda-12.6/lib64:${LD_LIBRARY_PATH:-}

EXTRA_ARGS=()
# If a Jinja template was extracted to templates/qwen35.jinja (i.e. the GGUF
# didn't ship one in metadata), include it. Otherwise --jinja uses the embedded one.
if [[ -f templates/qwen35.jinja ]]; then
  EXTRA_ARGS+=(--chat-template-file templates/qwen35.jinja)
fi

exec ./llama.cpp/build/bin/llama-server \
  -m models/Qwopus-GLM-18B-Healed-Q4_K_M.gguf \
  --host 0.0.0.0 --port 8080 \
  --ctx-size 65536 \
  --n-gpu-layers 99 \
  --flash-attn on \
  --jinja \
  "${EXTRA_ARGS[@]}"
