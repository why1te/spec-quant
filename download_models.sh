#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
.venv/bin/python - <<'PY'
import json
from pathlib import Path
from huggingface_hub import model_info, snapshot_download

root = Path("models")
root.mkdir(exist_ok=True)
lock = root / "revisions.json"
repos = {"bf16":"Qwen/Qwen3-8B", "nvfp4":"RedHatAI/Qwen3-8B-NVFP4",
         "dflash":"RedHatAI/Qwen3-8B-speculator.dflash"}
if not lock.exists():
    revisions = {repo:model_info(repo).sha for repo in repos.values()}
    lock.write_text(json.dumps(revisions, indent=2))
revisions = json.loads(lock.read_text())
for name, repo in repos.items():
    path = root / name / revisions[repo]
    snapshot_download(repo, revision=revisions[repo], local_dir=path)
    config = json.loads((path/"config.json").read_text())
    if not list(path.rglob("*.safetensors")):
        raise SystemExit(f"{repo} Missing model weights")
    print(name, path, config.get("model_type"))
PY
