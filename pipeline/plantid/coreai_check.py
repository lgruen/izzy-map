"""Check the Core AI encoder (export_coreai.py) on this Mac with the app's own
Swift code: first/later load times, and on N test photos its embeddings and
first answers against the shipped Core ML w8 embeddings the classifier was
evaluated with (`build_ship.py embed --variant w8`). ~1.5 min for 200 photos. A pass is
noted in ship/pipeline.json (`encoder.checked`); build_packs.py refuses an
encoder without it.

  uv run --with numpy --with pillow python3 -I pipeline/plantid/coreai_check.py [N] [compiled.aimodelc]
  (an asset compiled for THIS Mac, compile_coreai.py --mac: measured, not noted)
"""
import glob, json, os, subprocess, sys, tempfile

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, "..", "..")
CACHE = os.path.join(HERE, "..", "cache", "plantid")
SHIP = os.path.join(CACHE, "ship")
KIT = os.path.join(REPO, "ios", "IzzyKit")
MEAN, STD = (0.48145466, 0.4578275, 0.40821073), (0.26862954, 0.26130258, 0.27577711)


def tensor(path):
    """As build_ship.preprocess (open_clip's eval transform)."""
    with Image.open(path) as im:
        im = im.convert("RGB")
        w, h = im.size
        nw, nh = (224, int(224 * h / w)) if w <= h else (int(224 * w / h), 224)
        im = im.resize((nw, nh), Image.BICUBIC)
    left, top = int(round((nw - 224) / 2.0)), int(round((nh - 224) / 2.0))
    x = np.asarray(im.crop((left, top, left + 224, top + 224)), np.float32) / 255.0
    return ((x - np.array(MEAN, np.float32)) / np.array(STD, np.float32)).transpose(2, 0, 1)


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    asset = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else None
    part = np.load(sorted(glob.glob(os.path.join(SHIP, "eval", "coreml-w8", "part-*.npz")))[0])
    ids, emb = part["photo_id"], part["emb"].astype(np.float32)
    pick = np.linspace(0, len(ids) - 1, n).astype(int)
    paths = [glob.glob(os.path.join(CACHE, "photos", f"{ids[i]}.*"))[0] for i in pick]
    with tempfile.TemporaryDirectory() as tmp:
        # one package: the app's encoder file + the check, on IzzyKit
        src = os.path.join(tmp, "Sources", "check")
        os.makedirs(src)
        os.symlink(os.path.realpath(os.path.join(HERE, "coreai_check.swift")), os.path.join(src, "Check.swift"))
        os.symlink(os.path.realpath(os.path.join(REPO, "ios/IzzyMap/Sources/PlantID/PlantIDEncoder.swift")),
                   os.path.join(src, "PlantIDEncoder.swift"))
        with open(os.path.join(tmp, "Package.swift"), "w") as f:
            f.write('// swift-tools-version: 6.0\nimport PackageDescription\n'
                    'let package = Package(name: "check", platforms: [.macOS("27.0")], '
                    f'dependencies: [.package(path: "{os.path.realpath(KIT)}")], '
                    'targets: [.executableTarget(name: "check", dependencies: ["IzzyKit"])])\n')
        subprocess.run(["swift", "build", "-c", "release", "-q", "--package-path", tmp], check=True)
        np.stack([tensor(p) for p in paths]).tofile(os.path.join(tmp, "x.f32"))
        emb[pick].tofile(os.path.join(tmp, "want.f32"))
        r = subprocess.run([os.path.join(tmp, ".build", "release", "check"),
                            asset or os.path.join(SHIP, "encoder", "PlantEncoder-w8.aimodel"), SHIP,
                            os.path.join(tmp, "x.f32"), os.path.join(tmp, "want.f32")], stdout=subprocess.PIPE, text=True)
    print(r.stdout, end="")
    if r.returncode == 0 and not asset:
        path = os.path.join(SHIP, "pipeline.json")
        pipe = json.load(open(path))
        # the app's loader compared the program with this hash just now
        pipe["encoder"]["checked"] = {"sha256": pipe["encoder"]["files"]["main.mlirb"]["sha256"],
                                      "photos": n, "result": r.stdout.strip().splitlines()[-1]}
        with open(path + ".tmp", "w") as f:
            json.dump(pipe, f, ensure_ascii=False, indent=1)
        os.replace(path + ".tmp", path)
    return r.returncode


if __name__ == "__main__":
    sys.exit(main())
