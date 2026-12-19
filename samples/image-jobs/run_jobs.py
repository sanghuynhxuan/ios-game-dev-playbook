#!/usr/bin/env python3
"""Batch image generation from small JSON job files. One job = one model call = one file.
Existing outputs are skipped, so fixing one asset means editing one JSON and re-running.

  python3 run_jobs.py jobs/ --dry-run          # print what would run, no network
  IMAGE_API_URL=... IMAGE_API_KEY=... python3 run_jobs.py jobs/

The provider is yours: any HTTP endpoint that takes {"prompt","size","background","refs"} and
returns {"image_b64": "..."} works. Adapt call_api() to your provider's real schema."""
import base64, json, os, pathlib, sys, urllib.request

def load_style(path):
    p = pathlib.Path(path)
    return p.read_text().strip() if p.exists() else ""

def call_api(job, prompt):
    req = urllib.request.Request(
        os.environ["IMAGE_API_URL"],
        data=json.dumps({"prompt": prompt, "size": job.get("size", "1024x1024"),
                         "background": job.get("background", "opaque"),
                         "refs": [base64.b64encode(open(r, "rb").read()).decode() for r in job.get("refs", [])]}).encode(),
        headers={"Authorization": "Bearer " + os.environ["IMAGE_API_KEY"], "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=600) as r:
        return base64.b64decode(json.load(r)["image_b64"])

def main():
    jobs_dir, dry = pathlib.Path(sys.argv[1]), "--dry-run" in sys.argv
    style = load_style(jobs_dir.parent / "STYLE.txt")   # the 'director note' shared by every prompt
    todo = skipped = 0
    for jf in sorted(jobs_dir.glob("*.json")):
        job = json.loads(jf.read_text())
        out = pathlib.Path(job["out"])
        if out.exists(): skipped += 1; continue
        prompt = (style + "\n\n" + job["prompt"]).strip()
        todo += 1
        print(("WOULD RUN " if dry else "RUN ") + jf.name, "->", out, f"({len(prompt)} chars)")
        if dry: continue
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(call_api(job, prompt))
    print(f"done: {todo} to run, {skipped} skipped")

if __name__ == "__main__": main()
