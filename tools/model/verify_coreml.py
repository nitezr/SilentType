"""Check the exported Core ML models against PyTorch on random input, at two clip lengths."""

import argparse
from pathlib import Path

import coremltools as ct
import numpy as np
import torch

import export_coreml as ex


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--auto-avsr", type=Path, required=True)
    ap.add_argument("--checkpoint", type=Path, required=True)
    ap.add_argument("--models", type=Path, default=Path("models"))
    args = ap.parse_args()

    e2e = ex.load(args.auto_avsr, args.checkpoint)
    enc, dec = ex.Encoder(e2e).eval(), ex.Decoder(e2e).eval()
    ml_enc = ct.models.MLModel(str(args.models / "LipEncoder.mlpackage"))
    ml_dec = ct.models.MLModel(str(args.models / "LipDecoder.mlpackage"))
    rng = np.random.default_rng(0)
    for t in (40, 125):
        frames = rng.standard_normal((1, t, 1, 88, 88)).astype(np.float32)
        with torch.no_grad():
            memory, ctc = enc(torch.from_numpy(frames))
        out = ml_enc.predict({"frames": frames})
        ctc_ml = out["ctc"]
        agree = (ctc_ml.argmax(-1) == ctc.numpy().argmax(-1)).mean()
        print(f"T={t}: memory max err {np.abs(out['memory'] - memory.numpy()).max():.3f}, "
              f"ctc argmax agreement {agree:.2%}")
        tokens = np.array([[ex.VOCAB - 1, 10, 20], [ex.VOCAB - 1, 30, 40]], dtype=np.int32)
        with torch.no_grad():
            logp = dec(torch.from_numpy(tokens), memory)
        logp_ml = ml_dec.predict({"tokens": tokens, "memory": memory.numpy()})["logp"]
        top = (logp_ml.argmax(-1) == logp.numpy().argmax(-1)).mean()
        print(f"        decoder max err {np.abs(logp_ml - logp.numpy()).max():.3f}, top-1 agreement {top:.0%}")


if __name__ == "__main__":
    main()
