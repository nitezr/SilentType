"""Convert the public Auto-AVSR visual speech recognition checkpoint to two Core ML models.

SilentType runs lip reading on device with two networks:

  LipEncoder.mlpackage   mouth video  [1, T, 1, 88, 88]  ->  memory [1, T, 768], ctc [1, T, V]
  LipDecoder.mlpackage   tokens [B, L] + memory           ->  next-token log-probs [B, V]

The decoder re-reads the whole prefix each step (no cache). Sentences are short, so this costs
little and keeps the Swift side simple.

Usage (from the repository root, Python 3.12 with torch 2.7 and coremltools 9; see requirements.txt):

  python tools/model/export_coreml.py \
      --auto-avsr path/to/auto_avsr          # a checkout of github.com/mpc001/auto_avsr
      --checkpoint path/to/vsr_trlrs2lrs3vox2avsp_base.pth \
      --out models/

The checkpoint's weights come from training on LRS2, LRS3 and VoxCeleb2, which are licensed for
non-commercial research only. See MODEL_LICENSE.md.
"""

import argparse
import shutil
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import torch

VOCAB = 5049     # <blank> + 5047 SentencePiece units + <eos>
MEMORY_DIM = 768
MIN_FRAMES, MAX_FRAMES = 8, 600      # 0.3 s to 24 s at 25 fps
MAX_TOKENS = 96
MAX_BEAM = 16


class Encoder(torch.nn.Module):
    def __init__(self, e2e):
        super().__init__()
        self.frontend, self.proj, self.encoder, self.ctc = e2e.frontend, e2e.proj_encoder, e2e.encoder, e2e.ctc

    def forward(self, frames):
        x = self.frontend(frames)          # [1, T, 512]
        x = self.proj(x)
        memory, _ = self.encoder(x, None)  # [1, T, 768]
        ctc = torch.log_softmax(self.ctc.ctc_lo(memory), dim=-1)
        return memory, ctc


class Decoder(torch.nn.Module):
    def __init__(self, e2e):
        super().__init__()
        self.decoder = e2e.decoder

    def forward(self, tokens, memory):
        b, n = tokens.shape
        mask = torch.tril(torch.ones(n, n, dtype=torch.bool)).unsqueeze(0)
        mem = memory.expand(b, -1, -1)
        x = self.decoder.embed(tokens.long())
        x, _, _, _ = self.decoder.decoders(x, mask, mem, None)
        x = self.decoder.after_norm(x[:, -1])
        return torch.log_softmax(self.decoder.output_layer(x), dim=-1)


def make_exportable():
    """Small rewrites of Auto-AVSR modules so torch.export can trace them with a variable clip length.

    Each one computes the same thing as the original: attention without storing weights on the
    module, relative-position shift as a gather (the original reshape trick needs a length guard),
    and layer stacking without the training-time layer-drop draw.
    """
    from espnet.nets.pytorch_backend.transformer.attention import (
        MultiHeadedAttention, RelPositionMultiHeadedAttention)
    from espnet.nets.pytorch_backend.transformer.repeat import MultiSequential

    def forward_attention(self, value, scores, mask, rtn_attn=False):
        if mask is not None:
            mask = mask.unsqueeze(1).eq(0)
            scores = scores.masked_fill(mask, torch.finfo(scores.dtype).min)
            attn = torch.softmax(scores, dim=-1).masked_fill(mask, 0.0)
        else:
            attn = torch.softmax(scores, dim=-1)
        x = torch.matmul(attn, value).transpose(1, 2)
        return self.linear_out(x.reshape(value.size(0), -1, self.h * self.d_k))

    def rel_shift(self, x):
        # x: [B, H, T, 2T-1] -> out[..., i, j] = x[..., i, T-1-i+j]
        t = x.size(2)
        pos = torch.arange(t, device=x.device)
        idx = (pos.unsqueeze(0) - pos.unsqueeze(1) + (t - 1)).expand(x.size(0), x.size(1), t, t)
        return torch.gather(x, -1, idx)

    def sequential(self, *args):
        for layer in self:
            args = layer(*args)
        return args

    MultiHeadedAttention.forward_attention = forward_attention
    RelPositionMultiHeadedAttention.rel_shift = rel_shift
    MultiSequential.forward = sequential


def load(auto_avsr: Path, checkpoint: Path):
    sys.path.insert(0, str(auto_avsr))
    from espnet.nets.pytorch_backend.e2e_asr_conformer import E2E  # noqa: E402

    make_exportable()

    model = E2E(VOCAB, "video")
    state = torch.load(checkpoint, map_location="cpu")
    state = state.get("state_dict", state)
    state = {k.removeprefix("model."): v for k, v in state.items()}
    model.load_state_dict(state)
    return model.eval()


def convert(module, example: dict, dynamic: dict, outputs, path: Path, description: str,
            author="SilentType (weights: Auto-AVSR, non-commercial research licence)", licence="See MODEL_LICENSE.md"):
    program = torch.export.export(module, (), kwargs=example, dynamic_shapes=dynamic)
    model = ct.convert(
        program.run_decompositions({}),
        outputs=[ct.TensorType(name=n) for n in outputs],
        minimum_deployment_target=ct.target.macOS15,
        compute_precision=ct.precision.FLOAT16,
    )
    model = ct.optimize.coreml.linear_quantize_weights(
        model, ct.optimize.coreml.OptimizationConfig(
            global_config=ct.optimize.coreml.OpLinearQuantizerConfig(mode="linear_symmetric")))
    model.short_description = description
    model.author = author
    model.license = licence
    if path.exists():
        shutil.rmtree(path)
    model.save(str(path))
    print(f"saved {path}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--auto-avsr", type=Path, required=True)
    ap.add_argument("--checkpoint", type=Path, required=True)
    ap.add_argument("--out", type=Path, default=Path("models"))
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    e2e = load(args.auto_avsr, args.checkpoint)
    t = 75
    frames = torch.randn(1, t, 1, 88, 88)  # [B, T, C, H, W]
    with torch.no_grad():
        memory, _ = Encoder(e2e)(frames)

    clip = torch.export.Dim("frames", min=MIN_FRAMES, max=MAX_FRAMES)
    convert(Encoder(e2e), {"frames": frames}, {"frames": {1: clip}},
            ["memory", "ctc"], args.out / "LipEncoder.mlpackage",
            "Mouth video (88x88 grey, normalised) to encoder memory and CTC log-probabilities")

    beam = torch.export.Dim("beam", min=1, max=MAX_BEAM)
    length = torch.export.Dim("length", min=1, max=MAX_TOKENS)
    tokens = torch.full((4, 3), VOCAB - 1, dtype=torch.int32)
    convert(Decoder(e2e), {"tokens": tokens, "memory": memory},
            {"tokens": {0: beam, 1: length}, "memory": {1: clip}},
            ["logp"], args.out / "LipDecoder.mlpackage",
            "Token prefix plus encoder memory to next-token log-probabilities")

    units = (args.auto_avsr / "spm" / "unigram" / "unigram5000_units.txt").read_text().splitlines()
    tokens_out = ["<blank>"] + [u.split()[0] for u in units] + ["<eos>"]
    assert len(tokens_out) == VOCAB, len(tokens_out)
    (args.out / "vocab.txt").write_text("\n".join(tokens_out) + "\n")
    print(f"saved {args.out / 'vocab.txt'}")


if __name__ == "__main__":
    main()
