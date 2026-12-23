# Lip-reading model

SilentType converts a publicly released visual speech recognition model to Core ML with
`tools/model/export_coreml.py`. The model weights are not stored in this repository.

- Architecture and training code: [Auto-AVSR](https://github.com/mpc001/auto_avsr) by Ma, Haliassos,
  Fernandez-Lopez, Chen, Petridis and Pantic (Apache License 2.0).
- Weights: trained on the LRS2, LRS3 and VoxCeleb2 research datasets, whose licences permit
  **non-commercial use only**. Builds of SilentType that bundle these weights must not be sold or
  used commercially. A commercial release needs a model trained on licensed data.

Paper: P. Ma et al., "Auto-AVSR: Audio-Visual Speech Recognition with Automatic Labels", ICASSP 2023.

## Second lip reader (optional)

`tools/model/export_flare.py` converts FLARE Large to Core ML with 8-bit weights. SilentType offers it
as a separate download in Labs.

- Weights and architecture: [FLARE](https://github.com/jxzhanggg/FLARE) by Jing-Xuan Zhang, MIT licence.
  The export uses the plain PyTorch port from [Silent Dictation](https://github.com/KeWang0622/silent-dictation)
  (Apache License 2.0).
- Some of its training data (LRS2 and AVYT-talking) is licensed for **non-commercial research only**,
  so treat it like the main lip model until that is cleared.
