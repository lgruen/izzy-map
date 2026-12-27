"""Compile the Core AI encoder (export_coreai.py) ahead of time for single
chips' Neural Engines: one `encoder-<chip>` pack each (asset_packs.json).

Only the Neural Engine is worth it. With coreai-build 3610.5.4 (Xcode 27.3) a
`--preferred-compute gpu` build holds no compiled code, and on the M4 it ran on
the Neural Engine anyway (outputs bit-identical, 2026-12-27).

Writes cache/plantid/ship/precompiled/encoder-<chip>/: the .aimodelc and
manifest.json (hashes the app and build_packs.py check, source, provenance).
Needs Xcode's Metal Toolchain (xcodebuild -downloadComponent MetalToolchain).
~25 s per chip.

  uv run python3 -I pipeline/plantid/compile_coreai.py          # h17p (16e), h18p (17), h19p (18 Pro); or name some
  uv run python3 -I pipeline/plantid/compile_coreai.py --mac h16g   # this Mac, for coreai_check.py
"""
import datetime, hashlib, json, os, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SHIP = os.path.normpath(os.path.join(HERE, "..", "cache", "plantid", "ship"))
SRC = os.path.join(SHIP, "encoder", "PlantEncoder-w8.aimodel")
CHIPS = ("h17p", "h18p", "h19p")


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def build(chip, platform):
    out = os.path.join(SHIP, "precompiled", f"encoder-{chip}")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    cmd = ["xcrun", "coreai-build", "compile", SRC, "--platform", platform, "--min-deployment-version", "27.0",
           "--architecture", chip, "--preferred-compute", "neural-engine", "--output", out]
    subprocess.run(cmd, check=True, capture_output=True)
    asset = f"PlantEncoder-w8.{chip}.aimodelc"
    files = {}
    for d, _, fs in os.walk(os.path.join(out, asset)):
        for f in fs:
            p = os.path.join(d, f)
            files[os.path.relpath(p, os.path.join(out, asset))] = {"bytes": os.path.getsize(p), "sha256": sha256(p)}
    # coreai-build can exit 0 although the Neural Engine compiler refused the network
    assert sum("ANE_region" in f and f.endswith(".mlir.bc") for f in files) == 1, f"{chip}: no Neural Engine code"
    sys.path.insert(0, HERE)
    import provenance
    source = json.load(open(os.path.join(SHIP, "pipeline.json")))["encoder"]
    assert sha256(os.path.join(SRC, "main.mlirb")) == source["files"]["main.mlirb"]["sha256"], "not the recorded encoder"
    with open(os.path.join(out, "manifest.json"), "w") as h:
        json.dump({"encoder": {
            "asset": asset, "chip": chip, "source_sha256": source["files"]["main.mlirb"]["sha256"],
            "weights": source["weights"], "built": datetime.date.today().isoformat(), "git": provenance.git_state(),
            "command": [os.path.relpath(c, SHIP) if c.startswith(SHIP) else c for c in cmd],
            "tool": subprocess.run(["xcrun", "coreai-build", "--version"], capture_output=True, text=True).stdout.strip(),
            "files": files}}, h, indent=1)
    print(f"{chip}: {sum(v['bytes'] for v in files.values()) / 1e6:.0f} MB -> {out}", flush=True)


if __name__ == "__main__":
    mac = sys.argv[1:2] == ["--mac"]
    with ThreadPoolExecutor(2) as pool:
        list(pool.map(lambda c: build(c, "macOS" if mac else "iOS"), sys.argv[2:] if mac else sys.argv[1:] or CHIPS))
