"""Tune the lip model to one person's face with a small LoRA add-on, then measure the effect.

Reads SilentType's saved mouth clips (~/Library/Application Support/SilentType/LipClips), keeps
every 4th dictation aside as a test set (reading practice is only ever trained on), scores the general model on it, trains LoRA layers on the
encoder with the rest, scores again, and writes the merged weights for export_coreml.py.

    python train_personal.py --auto-avsr auto_avsr --checkpoint auto_avsr_vsr_lrs3.pth --out personal.pth
"""
import argparse, glob, json, math, os, random, re, sys
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn

CLIPS = Path.home() / "Library/Application Support/SilentType/LipClips"
MEAN, STD = 0.421, 0.165


class LoRA(nn.Module):
    def __init__(self, base: nn.Linear, rank=8, alpha=16, dropout=0.1):
        super().__init__()
        self.base = base
        self.a = nn.Parameter(torch.randn(rank, base.in_features) * (1 / math.sqrt(base.in_features)))
        self.b = nn.Parameter(torch.zeros(base.out_features, rank))
        self.scale = alpha / rank
        self.drop = nn.Dropout(dropout)

    def forward(self, x):
        return self.base(x) + (self.drop(x) @ self.a.T @ self.b.T) * self.scale

    def merged(self) -> nn.Linear:
        with torch.no_grad():
            self.base.weight += (self.b @ self.a) * self.scale
        return self.base


def add_lora(module: nn.Module, rank: int, names=("linear_q", "linear_v")):
    for name, child in module.named_children():
        if isinstance(child, nn.Linear) and name in names:
            setattr(module, name, LoRA(child, rank))
        else:
            add_lora(child, rank, names)


def merge_lora(module: nn.Module):
    for name, child in module.named_children():
        if isinstance(child, LoRA):
            setattr(module, name, child.merged())
        else:
            merge_lora(child)


def normalise_label(text: str) -> str:
    text = text.upper().replace("’", "'")
    text = re.sub(r"[^A-Z0-9' ]+", " ", text)
    return " ".join(text.split())


def word_accuracy(ref: str, hyp: str) -> float:
    r, h = ref.split(), hyp.split()
    if not r:
        return 0.0
    d = list(range(len(h) + 1))
    for i in range(1, len(r) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(h) + 1):
            cur = min(d[j] + 1, d[j - 1] + 1, prev + (r[i - 1] != h[j - 1]))
            prev, d[j] = d[j], cur
    return max(0.0, 1 - d[len(h)] / len(r))


def load_clips():
    items = []
    for f in sorted(glob.glob(str(CLIPS / "*.json")), key=os.path.getmtime):
        meta = json.load(open(f))
        gray = f[:-5] + ".gray"
        if not os.path.exists(gray) or meta.get("silent"):
            continue
        # The lip model reads English only; clips in other languages are kept for later.
        if not (meta.get("language") or "en").lower().startswith("en"):
            continue
        a = np.frombuffer(open(gray, "rb").read(), np.uint8).reshape(-1, 96, 96)
        a = a[:, 4:92, 4:92][:, :, ::-1].astype(np.float32) / 255  # centre crop, unmirror
        x = torch.from_numpy(((a - MEAN) / STD).copy()).unsqueeze(1)  # T,1,88,88
        label = normalise_label(meta["label"])
        if label:
            items.append({"x": x, "label": label, "practice": bool(meta.get("practice"))})
    return items


def split(clips):
    """Every 4th dictation is held out. Practice clips only train, and one that shares its sentence
    with a held-out dictation is left out, so the score stays honest."""
    said = [c for c in clips if not c["practice"]]
    test = said[3::4]
    held = [f" {c['label']} " for c in test]
    def shared(c):
        mine = f" {c['label']} "
        return any(mine in h or h in mine for h in held)
    train = [c for i, c in enumerate(said) if i % 4 != 3]
    return train + [c for c in clips if c["practice"] and not shared(c)], test


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--auto-avsr", type=Path, required=True)
    ap.add_argument("--checkpoint", type=Path, required=True)
    ap.add_argument("--vocab", type=Path, required=True, help="SilentType's vocab.txt")
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--epochs", type=int, default=5)
    ap.add_argument("--rank", type=int, default=4)
    ap.add_argument("--lr", type=float, default=3e-4)
    ap.add_argument("--targets", default="linear_q,linear_v")
    args = ap.parse_args()
    for k in ("auto_avsr", "checkpoint", "vocab", "out"):
        setattr(args, k, getattr(args, k).resolve())

    os.chdir(args.auto_avsr)
    sys.path.insert(0, os.getcwd())
    import sentencepiece as spm
    from espnet.nets.batch_beam_search import BatchBeamSearch
    from espnet.nets.pytorch_backend.e2e_asr_conformer import E2E
    from espnet.nets.scorers.length_bonus import LengthBonus

    tokens = [l.split()[0] for l in open(args.vocab)]
    index = {t: i for i, t in enumerate(tokens)}
    sp = spm.SentencePieceProcessor(model_file="spm/unigram/unigram5000.model")

    model = E2E(len(tokens), "video")
    state = torch.load(args.checkpoint, map_location="cpu")
    state = state.get("state_dict", state)
    model.load_state_dict({k.removeprefix("model."): v for k, v in state.items()})
    model.eval()
    for p in model.parameters():
        p.requires_grad = False

    clips = load_clips()
    train, test = split(clips)
    print(f"{len(clips)} clips: {len(train)} to train ({sum(c['practice'] for c in train)} from practice), {len(test)} to test", flush=True)

    with torch.no_grad():  # the visual front-end stays frozen, so run it once
        for c in clips:
            c["feat"] = model.frontend(c["x"].unsqueeze(0))
            c["ids"] = torch.tensor([index.get(p, index["<unk>"]) for p in sp.EncodeAsPieces(c["label"])])

    def decode(c):
        with torch.no_grad():
            enc, _ = model.encoder(model.proj_encoder(c["feat"]), None)
            sc = model.scorers()
            sc["lm"] = None
            sc["length_bonus"] = LengthBonus(len(tokens))
            bs = BatchBeamSearch(beam_size=10, vocab_size=len(tokens), scorers=sc, sos=model.odim - 1,
                                 eos=model.odim - 1, token_list=tokens, pre_beam_score_key="decoder",
                                 weights={"decoder": 0.9, "ctc": 0.1, "lm": 0.0, "length_bonus": 0})
            yseq = bs(enc.squeeze(0))[0].asdict()["yseq"][1:-1]
        return "".join(tokens[int(i)] for i in yseq).replace("\u2581", " ").strip()

    def score(name):
        accs = []
        for c in test:
            hyp = decode(c)
            accs.append(word_accuracy(c["label"], hyp))
            print(f"  [{name}] {accs[-1]:.2f}  {c['label'][:50]}  ->  {hyp[:60]}", flush=True)
        mean = sum(accs) / len(accs)
        print(f"{name}: {mean:.1%} of words right on {len(test)} held-out clips", flush=True)
        return mean

    before = score("before")

    add_lora(model.encoder, args.rank, tuple(args.targets.split(",")))
    params = [p for n, p in model.named_parameters() if n.endswith(".a") or n.endswith(".b")]
    for p in params:
        p.requires_grad = True
    print(f"training {sum(p.numel() for p in params):,} LoRA weights", flush=True)
    opt = torch.optim.AdamW(params, lr=args.lr, weight_decay=0.01)

    from espnet.nets.pytorch_backend.nets_utils import make_non_pad_mask
    from espnet.nets.pytorch_backend.transformer.add_sos_eos import add_sos_eos
    from espnet.nets.pytorch_backend.transformer.mask import target_mask

    def loss_of(c):
        feat = c["feat"]
        # Light time masking as augmentation: blank a short random span of frames.
        if feat.shape[1] > 20:
            feat = feat.clone()
            s = random.randrange(0, feat.shape[1] - 8)
            feat[:, s:s + random.randint(2, 8)] = 0
        lengths = torch.tensor([feat.shape[1]])
        mask = make_non_pad_mask(lengths).unsqueeze(-2)
        x, _ = model.encoder(model.proj_encoder(feat), mask)
        label = c["ids"].unsqueeze(0)
        loss_ctc, _ = model.ctc(x, lengths, label)
        ys_in, ys_out = add_sos_eos(label, model.sos, model.eos, model.ignore_id)
        pred, _ = model.decoder(ys_in, target_mask(ys_in, model.ignore_id), x, mask)
        loss_att = model.criterion(pred, ys_out)
        return model.ctc_weight * loss_ctc + (1 - model.ctc_weight) * loss_att

    random.seed(0)
    torch.manual_seed(0)
    for epoch in range(args.epochs):
        model.train()
        model.frontend.eval()
        random.shuffle(train)
        total = 0.0
        for c in train:
            loss = loss_of(c)
            opt.zero_grad()
            loss.backward()
            opt.step()
            total += loss.item()
        model.eval()
        with torch.no_grad():
            test_loss = sum(loss_of(c).item() for c in test) / len(test)
        print(f"epoch {epoch + 1}: train loss {total / len(train):.2f}, test loss {test_loss:.2f}", flush=True)

    model.eval()
    after = score("after")
    merge_lora(model.encoder)
    torch.save({f"model.{k}": v for k, v in model.state_dict().items()}, args.out)
    json.dump({"before": before, "after": after, "train": len(train), "test": len(test)},
              open(str(args.out) + ".json", "w"))
    print(f"before {before:.1%} -> after {after:.1%}; merged weights saved to {args.out}", flush=True)


if __name__ == "__main__":
    main()
