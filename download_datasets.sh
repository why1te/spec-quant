#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
.venv/bin/python - "${1:-all}" <<'PY'
import hashlib, json, sys
from pathlib import Path
from zipfile import ZipFile
from huggingface_hub import dataset_info, hf_hub_download

mode = sys.argv[1]
if mode not in ("all","long","primary"):
    raise SystemExit("Usage download_datasets.sh [all|long|primary]")
root = Path("data")
root.mkdir(exist_ok=True)

def save(path, text):
    tmp = path.with_suffix(path.suffix+".tmp")
    tmp.write_text(text, encoding="utf8")
    tmp.replace(path)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def parse(data):
    rows = [json.loads(line) for line in data.splitlines() if line.strip()]
    if not rows or not all(isinstance(r,dict) for r in rows):
        raise ValueError("No valid records")
    return rows

if mode in ("all","primary"):
    repo = "RedHatAI/speculator_benchmarks"
    lock = root/"primary_revision.txt"
    if not lock.exists():
        save(lock,dataset_info(repo).sha)
    rev = lock.read_text().strip()
    meta = {}
    for name in "HumanEval math_reasoning qa question rag summarization tool_call translation writing".split():
        path = Path(hf_hub_download(repo,name+".jsonl",repo_type="dataset",
                        revision=rev,local_dir=root/"primary"/rev))
        data = path.read_bytes()
        rows = parse(data)
        meta[name] = dict(count=len(rows),sha256=digest(data),fields=sorted(rows[0]))
        print(name,len(rows))
    save(root/"primary_manifest.json",json.dumps(dict(repo=repo,revision=rev,files=meta),indent=2))

if mode in ("all","long"):
    repo = "zai-org/LongBench"
    lock = root/"long_revision.txt"
    if not lock.exists():
        save(lock,dataset_info(repo).sha)
    rev = lock.read_text().strip()
    archive = hf_hub_download(repo,"data.zip",repo_type="dataset",revision=rev)
    with ZipFile(archive) as z:
        data = z.read("data/gov_report.jsonl")
    rows = parse(data)
    records = []
    for i,row in enumerate(rows):
        context = row["context"]
        if not isinstance(context,str) or not context.strip():
            raise ValueError(f"gov_report {i}: empty context")
        prompt = "Write a concise summary of the following government report.\n\n"+context+"\n\nSummary:"
        records.append(dict(dataset="gov_report",index=i,id=row.get("_id",i),
                            messages=[dict(role="user",content=prompt)]))
    output = "".join(json.dumps(r,ensure_ascii=False)+"\n" for r in records)
    save(root/"long.jsonl",output)
    save(root/"long_manifest.json",json.dumps(dict(repo=repo,revision=rev,
        subset="gov_report",count=len(records),source_sha256=digest(data),
        output_sha256=digest(output.encode())),indent=2))
    print("gov_report",len(records),"candidate requests. Apply the chat template and filter by token count before timing.")
PY
