#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname -s) == Linux ]] || { echo 'Run this script on a Linux GPU server' >&2; exit 1; }
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv
conda_bin=${CONDA_DIR:-$HOME/miniconda3}/bin/conda
if [[ ! -x .venv/bin/python ]]; then
  if [[ -x $conda_bin ]]; then
    "$conda_bin" create -y -p "$PWD/.venv" --override-channels -c conda-forge python=3.12 pip
  else
    python3.12 -m venv .venv
  fi
fi
py=.venv/bin/python
if [[ -s requirements.lock ]]; then
  "$py" -m pip install -r requirements.lock
else
  "$py" -m pip install "vllm${VLLM_VERSION:+==$VLLM_VERSION}" huggingface_hub
fi
"$py" -m pip check
"$py" - <<'PY'
import torch, vllm
from pathlib import Path
print('vLLM', vllm.__version__, 'torch', torch.__version__, 'CUDA', torch.version.cuda)
if not torch.cuda.is_available(): raise SystemExit('CUDA is unavailable')
print(torch.cuda.get_device_name(), torch.cuda.get_device_capability())
if not any('dflash' in f.read_text().lower() for f in (Path(vllm.__file__).parent/'config').rglob('*.py')):
    raise SystemExit('DFlash was not found in the vLLM configuration. Check the installed version.')
PY
"$py" -m pip freeze > requirements.lock.tmp
mv requirements.lock.tmp requirements.lock
