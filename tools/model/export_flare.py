"""Convert FLARE Large, the optional second lip reader, to two Core ML models.

  FlareEncoder.mlpackage   lips and face [1, T, 1, 88, 88], hasFace [1]  ->  memory [1, T, 768]
  FlareDecoder.mlpackage   tokens [B, L] + memory                        ->  next-token log-probs [B, V]
  flare-vocab.txt          one "piece<tab>score" per line, in token order

FLARE reads the mouth and the whole face. With hasFace = 0 it reads the mouth alone, which is how
clips saved before the second reader existed are scored.

The token order is changed so that it matches SilentType's lip reader: token 0 is never written and
the last token starts and ends a sentence.

Usage (from the repository root, same Python setup as export_coreml.py, plus sentencepiece):

  python tools/model/export_flare.py \
      --port path/to/silent-dictation        # a checkout of github.com/KeWang0622/silent-dictation
      --weights path/to/flare_large/model.pt # made by that project's convert.py
      --out models/

The weights are released under the MIT licence. See MODEL_LICENSE.md.
"""

import argparse
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

from export_coreml import MAX_BEAM, MAX_FRAMES, MAX_TOKENS, MIN_FRAMES, convert

SPECIAL = 4          # <s>, <pad>, </s>, <unk> come first in FLARE's own order
PAD, UNK, END = 1, 3, 2


def token_order(count: int) -> list[int]:
    """Our token order, as FLARE's ids: <pad> (never written), <s>, <unk>, the pieces, </s>."""
    return [PAD, 0, UNK, *range(SPECIAL, count), END]


def stable_norm(self, x):
    """The original layer norm squares its input, which overflows 16-bit floats above 256."""
    peak = x.abs().amax(-1, keepdim=True).clamp(min=1e-3)
    x = x / peak
    return self.weight * (x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + self.eps))


def rotate(x, cos, sin):
    half = x.shape[-1] // 2
    return x * cos + torch.cat([-x[..., half:], x[..., :half]], -1) * sin


def attention(self, x, cos, sin, keep=None):
    """The original attention with every size spelled out, which the converter needs."""
    b, t, dim = x.shape
    heads, groups, size = 12, 2, self.head_dim
    q = self.q_proj(x).reshape(b, t, heads, size).transpose(1, 2)
    k = self.k_proj(x).reshape(b, t, groups, size).transpose(1, 2)
    v = self.v_proj(x).reshape(b, t, groups, size).transpose(1, 2)
    q, k = rotate(q, cos, sin), rotate(k, cos, sin)
    # Every group of keys and values serves six query heads.
    k = k[:, :, None].expand(b, groups, heads // groups, t, size).reshape(b, heads, t, size)
    v = v[:, :, None].expand(b, groups, heads // groups, t, size).reshape(b, heads, t, size)
    return self.o_proj(F.scaled_dot_product_attention(q, k, v).transpose(1, 2).reshape(b, t, dim))


def gate(self, x):
    half = x.shape[1] // 2
    return x[:, :half] * x[:, half:].sigmoid()


class Encoder(torch.nn.Module):
    def __init__(self, encoder, rotary):
        super().__init__()
        self.encoder = encoder
        cos, sin = rotary(MAX_FRAMES, "cpu", torch.float32)
        self.register_buffer("cos", cos)
        self.register_buffer("sin", sin)

    def forward(self, lips, face, hasFace):
        e, t = self.encoder, lips.shape[1]
        lip = e.lip(lips.transpose(1, 2))
        whole = e.face(face.transpose(1, 2)) * hasFace
        x = torch.cat([torch.zeros_like(lip), whole, lip], 1).transpose(1, 2)
        x = e.post_extract_proj(e.layer_norm(x))
        for layer in e.layers:
            x = layer(x, self.cos[:t], self.sin[:t])
        return x


class Decoder(torch.nn.Module):
    def __init__(self, decoder):
        super().__init__()
        self.decoder = decoder

    def forward(self, tokens, memory):
        d, (b, n) = self.decoder, tokens.shape
        x = d.embed_tokens(tokens.long()) + d.positions[2:2 + n]
        mask = torch.tril(torch.ones(n, n, dtype=torch.bool))
        memory = memory.expand(b, -1, -1)
        for layer in d.layers:
            h = layer.self_attn_layer_norm(x)
            a = layer.self_attn
            x = x + a(a.q_proj(h), a.heads(a.k_proj(h)), a.heads(a.v_proj(h)), mask=mask)
            h = layer.encoder_attn_layer_norm(x)
            a = layer.encoder_attn
            x = x + a(a.q_proj(h), a.heads(a.k_proj(memory)), a.heads(a.v_proj(memory)))
            x = x + layer.fc2(F.relu(layer.fc1(layer.final_layer_norm(x))))
        return torch.log_softmax(d.layer_norm(x[:, -1]) @ d.embed_tokens.weight.t(), dim=-1)


def load(port: Path, weights: Path):
    """FLARE with its tokens in our order, ready to export."""
    sys.path.insert(0, str(port))
    from silentdict.flare import model as flare

    flare.RMSNorm.forward, flare.Attention.forward, flare.GLU.forward = stable_norm, attention, gate
    net = flare.FlareModel()
    state = torch.load(weights, map_location="cpu", weights_only=True)["weights"]
    net.load_state_dict({k: v.float() for k, v in state.items()})
    embed = net.decoder.embed_tokens
    order = token_order(embed.num_embeddings)
    embed.weight.data = embed.weight.data[order]
    net.decoder.positions = net.decoder.positions[:2 + MAX_TOKENS].clone()
    return net.eval(), Encoder(net.encoder, flare.rotary).eval(), Decoder(net.decoder).eval()


def vocabulary(port: Path) -> list[str]:
    """Every token with its SentencePiece score, which decides how a sentence splits into pieces."""
    import sentencepiece

    folder = port / "silentdict" / "flare"
    pieces = [line.split()[0] for line in (folder / "dict.wrd.txt").read_text(encoding="utf8").splitlines() if line.strip()]
    spm = sentencepiece.SentencePieceProcessor(model_file=str(folder / "spm_unigram1000.model"))
    scores = {spm.id_to_piece(i): spm.get_score(i) for i in range(spm.get_piece_size())}
    # FLARE's ids follow its dictionary file, after the four special tokens.
    ours = ["<blank>", "<s>", "<unk>", *pieces, "<eos>"]
    return [f"{p}\t{scores[p]:.6f}" if p in scores and not p.startswith("<") else p for p in ours]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=Path, required=True)
    ap.add_argument("--weights", type=Path, required=True)
    ap.add_argument("--out", type=Path, default=Path("models"))
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    net, encoder, decoder = load(args.port, args.weights)
    lines = vocabulary(args.port)
    vocab = net.decoder.embed_tokens.num_embeddings
    assert len(lines) == vocab, (len(lines), vocab)
    (args.out / "flare-vocab.txt").write_text("\n".join(lines) + "\n", encoding="utf8")

    author, licence = "SilentType (weights: FLARE Large by Jing-Xuan Zhang)", "MIT. See MODEL_LICENSE.md"
    t = 75
    lips, face, has_face = torch.randn(1, t, 1, 88, 88), torch.randn(1, t, 1, 88, 88), torch.ones(1)
    clip = torch.export.Dim("frames", min=MIN_FRAMES, max=MAX_FRAMES)
    convert(encoder, {"lips": lips, "face": face, "hasFace": has_face},
            {"lips": {1: clip}, "face": {1: clip}, "hasFace": None}, ["memory"], args.out / "FlareEncoder.mlpackage",
            "Mouth and face video (88x88 grey, normalised) to encoder memory", author, licence)

    beam = torch.export.Dim("beam", min=1, max=MAX_BEAM)
    length = torch.export.Dim("length", min=1, max=MAX_TOKENS)
    tokens = torch.full((4, 3), vocab - 1, dtype=torch.int32)
    convert(decoder, {"tokens": tokens, "memory": torch.randn(1, t, 768)},
            {"tokens": {0: beam, 1: length}, "memory": {1: clip}}, ["logp"], args.out / "FlareDecoder.mlpackage",
            "Token prefix plus encoder memory to next-token log-probabilities", author, licence)


if __name__ == "__main__":
    main()
