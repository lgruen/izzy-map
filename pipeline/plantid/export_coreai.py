"""Convert the BioCLIP 2.5 image encoder to Core AI (iOS 27) — the encoder the
`plantid` pack ships since 2026-12 (Core ML before: export_coreml.py +
`build_ship.py encoders`, still what the evaluation embeddings came from).

Why Core AI on the GPU: Core ML compiled the whole network for the Neural
Engine on the phone, and cached that under the model folder's PATH, so it
compiled again whenever the path changed. Core AI caches by content and the
GPU needs only small programs compiled (README "Load time").

Writes cache/plantid/ship/encoder/PlantEncoder-w8.aimodel: 8-bit weights
(linear symmetric, per output channel — the same recipe as the Core ML w8),
fp16 compute, input "pixel_values" 1x3x224x224 fp16, output "embedding"
1x1024 fp16 — and its files' sizes and hashes into ship/pipeline.json
(`encoder.files`; run it again after a `build_ship.py data`).

  uv run --python 3.12 --with coreai-torch==0.4.4 --with 'coreai-opt[coreai]==0.6.0' \
      --with 'torch==2.13.*' --with torchvision --with open_clip_torch==4.3.0 \
      python3 -I pipeline/plantid/export_coreai.py
  (then check it against the Core ML embeddings: coreai_check.py)
"""
import datetime, hashlib, json, os, pathlib, shutil, sys, time
from importlib.metadata import version

import coreai_torch
import open_clip
from huggingface_hub import snapshot_download
from open_clip.transformer import Attention
import torch
import torch.nn as nn
import torch.nn.functional as F
from coreai_opt.quantization import Quantizer, QuantizerConfig

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "cache", "plantid", "ship", "encoder", "PlantEncoder-w8.aimodel")
PIPELINE = os.path.join(HERE, "..", "cache", "plantid", "ship", "pipeline.json")
HF = "imageomics/bioclip-2.5-vith14"
REVISION = "6e3d04e3d6522012c88181085c5ae666e14c45cd"   # as pipeline.json provenance.snapshots.bioclip


class SplitAttention(nn.Module):
    """open_clip's self-attention with its packed q/k/v matrix as a plain
    Linear: the quantiser's preset only sees weights of ordinary layers, and
    `in_proj_weight` stayed fp16 (792 MB instead of 634)."""

    def __init__(self, a):
        super().__init__()
        assert a.in_proj_weight is not None and a.use_sdpa and not a.scaled_cosine and a.head_scale is None
        assert all(isinstance(m, nn.Identity) for m in (a.ln_q, a.ln_k, a.ln_inner))
        d = a.in_proj_weight.shape[1]
        self.heads = a.num_heads
        self.qkv = nn.Linear(d, 3 * d)
        self.qkv.weight, self.qkv.bias = a.in_proj_weight, a.in_proj_bias
        self.out = a.out_proj

    def forward(self, x, k_x=None, v_x=None, attn_mask=None):
        assert (k_x is None or k_x is x) and (v_x is None or v_x is x) and attn_mask is None
        b, n, d = x.shape
        q, k, v = (t.reshape(b, n, self.heads, d // self.heads).transpose(1, 2)
                   for t in self.qkv(x).chunk(3, dim=-1))
        y = F.scaled_dot_product_attention(q, k, v)
        return self.out(y.transpose(1, 2).reshape(b, n, d))


def record(tools):
    """The asset's files into ship/pipeline.json `encoder.files`: the app
    checks their sizes (PackIntegrity.plantID), build_packs.py their hashes."""
    files = {}
    for d, _, fs in os.walk(OUT):
        for f in sorted(fs):
            p = os.path.join(d, f)
            with open(p, "rb") as h:
                files[os.path.relpath(p, OUT)] = {"bytes": os.path.getsize(p),
                                                  "sha256": hashlib.file_digest(h, "sha256").hexdigest()}
    sys.path.insert(0, HERE)
    import provenance
    pipe = json.load(open(PIPELINE))
    pipe["encoder"].pop("checked", None)   # coreai_check.py adds it
    pipe["encoder"].update(built=datetime.date.today().isoformat(), git=provenance.git_state(), argv=sys.argv,
                           weights=f"hf-hub:{HF} @ {REVISION}", input="pixel_values float16 1\u00d73\u00d7224\u00d7224", asset=os.path.basename(OUT),
                           files=files, script="pipeline/plantid/export_coreai.py", tools=tools)
    with open(PIPELINE + ".tmp", "w") as h:
        json.dump(pipe, h, ensure_ascii=False, indent=1)
    os.replace(PIPELINE + ".tmp", PIPELINE)


def main():
    t0 = time.time()
    weights = snapshot_download(HF, revision=REVISION, allow_patterns=["open_clip_*", "*token*", "*vocab*", "merges.txt"])
    model, _, _ = open_clip.create_model_and_transforms("local-dir:" + weights)
    visual = model.visual.eval()
    for p in visual.parameters():
        p.requires_grad_(False)
    x = torch.randn(1, 3, 224, 224, generator=torch.Generator().manual_seed(0))
    with torch.no_grad():
        want = visual(x)
        n = 0
        for block in visual.modules():
            for name, child in list(block.named_children()):
                if isinstance(child, Attention):
                    setattr(block, name, SplitAttention(child))
                    n += 1
        cos = F.cosine_similarity(visual(x), want).item()
    assert n == 32 and cos > 0.99999, f"attention rewrite changed the model ({n} blocks, cosine {cos})"
    print(f"{n} attention blocks split, cosine {cos:.7f}, {time.time() - t0:.0f} s", flush=True)

    visual, x = visual.half(), x.half()
    q = Quantizer(visual, QuantizerConfig.presets.w8())
    q.prepare((x,))
    visual = q.finalize()
    with torch.no_grad():
        ep = torch.export.export(visual, args=(x,)).run_decompositions(coreai_torch.get_decomp_table())
    program = coreai_torch.TorchConverter().add_exported_program(
        ep, input_names=["pixel_values"], output_names=["embedding"]).to_coreai()
    if os.path.exists(OUT):
        shutil.rmtree(OUT)
    program.save_asset(pathlib.Path(OUT))
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(OUT) for f in fs)
    print(f"{size / 1e6:.0f} MB in {time.time() - t0:.0f} s -> {os.path.normpath(OUT)}")
    assert size < 700e6, "some weights stayed fp16"
    record({p: version(p) for p in ("coreai-torch", "coreai-opt", "coreai-core", "torch", "open_clip_torch")})


if __name__ == "__main__":
    sys.exit(main())
