<p align="center">
  <img src="docs/assets/banner.svg" alt="SilentType" width="100%">
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-8B5CFF?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-FF6FB5?style=flat-square">
  <img alt="On-device" src="https://img.shields.io/badge/100%25-on--device-1A1440?style=flat-square">
  <img alt="MCP" src="https://img.shields.io/badge/AI%20agents-MCP%20%2B%20CLI-8B5CFF?style=flat-square">
</p>

**SilentType is fast, private voice dictation for the Mac.** Hold a key, talk, let go, and the text appears at your cursor in any app. Speech is turned into text on your Mac. SilentType also includes an experiment, in Labs: Silent mode, which reads your lips so you can dictate without a sound. It still gets many words wrong, so it's off until you turn it on.

<p align="center">
  <img src="docs/assets/how-it-works.svg" alt="Hold the key, say your words, the text is typed for you" width="100%">
</p>

## Features

- **Fast voice dictation from day one.** Parakeet Ultra (or Parakeet v3) runs on the Neural Engine. Hold or tap a key, and your words land wherever you type.
- **On device by default.** Speech, lip reading and Apple Intelligence cleanup run on your Mac, and audio is never kept. OpenAI or Anthropic cleanup is optional, uses your own key (stored in the Keychain) and sends only the recognised text and your vocabulary, never audio, video or your screen.
- **Small download, no forced models.** The app is about 19 MB to download and ships with no models. Dictation works right away with Apple's built-in speech; every other model downloads only when you click Download.
- **Transparent models.** A Models page shows each model's speed, accuracy, download size, memory, languages and licence.
- **Screen context.** Reads the app and the text around your cursor so names are spelled right and tone fits each app. Password fields and private apps are skipped.
- **Fits each app.** Choose what the dictation key does in each app: casual in chat, a polished email in Mail, exact in code.
- **Prompts with their own key and AI.** Saved instructions like "Make it concise", "Bullet points" or "Polished email", or your own. Give each one a key (hold Right ⌘ for a polished email) and the AI model that runs it: Apple Intelligence, any Ollama model, OpenAI or Anthropic.
- **Filler words removed.** Um, uh, erm and hmm are dropped automatically. Turn it off to keep every word.
- **Music pauses while you talk.** Spotify, Music or YouTube pause when you start and resume when you stop, or just get quieter.
- **Your vocabulary.** Names, products and jargon, plus fixes it learns when you correct a dictation. Import and export as JSON.
- **Everyday dictation basics.** A microphone order (the first connected mic wins; Bluetooth headset mics go last so your music keeps full quality), start and stop sounds, a live preview while you talk, and spoken commands ("new line", "new paragraph", "bullet point").
- **History and stats.** Search, copy, delete or export past dictations, re-paste the last one from the menu, and see words today, speaking speed and time saved.
- **Your own voice score.** Read 20 sentences aloud and see how many words each voice model on your Mac gets right, so you can pick the one that hears you best.
- **Transcribe files.** Drop an audio or video file onto Home to get its text, all on your Mac.
- **Reliable paste.** Text is typed at your cursor and also left on the clipboard, so ⌘V always works as a backup.
- **Built for AI agents.** A bundled `silenttype` command doubles as an MCP server, so Claude or ChatGPT can bulk-add vocabulary and tune settings locally.
- **Learns your lips as you go.** With the camera allowed, each voice dictation saves a small grey mouth clip labelled with what you said. A ring shows the share of your words it reads right, measured on dictations it never learned from, and you decide when to go silent.
- **Reading practice.** Read a few short messages, written on your Mac about the things you usually dictate, to give lip learning cleaner examples faster. Read them aloud, or mouth them silently to teach it, and score, how you move your lips without sound.
- **Tunes itself to you, on your Mac.** The lip model trains on your own dictations every 24 hours, while your Mac is plugged in and you aren't dictating, or whenever you press the button on the Lip learning page. It takes a few minutes, with nothing to install or upload. It then scores the old and new models on the same sentences, none of which they learned from, and keeps the better one.
- **Labs: Silent mode.** Mouth your words and the camera reads your lips. English only.
- **Labs: a second lip reader.** An optional 351 MB download that reads your whole face next to the main lip model. On test recordings of three people, the two together read 76% of words right without a sound, against 68% for the main model alone.

## How it works

```mermaid
flowchart LR
    K["Hold the key"] --> A["Microphone"]
    K --> C["Camera"]
    A --> S["Parakeet v3<br/>(speech, on-device)"]
    C --> M["Mouth clip<br/>(Apple Vision)"]
    S --> P["Cleanup<br/>Apple Intelligence · S1-mini · Ollama · OpenAI · Anthropic"]
    X["Screen context + vocabulary"] --> P
    P --> T["Typed at your cursor"]
    S -. "label" .-> D["Lip learning<br/>(clips on this Mac)"]
    M -.-> D
    D -. "when you're ready" .-> L["Silent mode<br/>(lip reading, Core ML)"]
    L --> P
```

1. **Voice:** speech is transcribed on your Mac, tidied, and pasted. If you allowed the camera and Learn my lips is on, it also keeps a 96×96 grey clip of your mouth, labelled with the transcript.
2. **Lip learning:** every 10 dictations SilentType tests the lip model on clips it hasn't learned from and shows the score, for example "reads you 41%". *Tune to my lips* trains a small add-on for the lip encoder on your Mac's GPU (Metal), using the clips you've saved, and *Tune automatically* repeats it once a day when there are new clips. One in four dictations, and one in four silent readings, is always set aside for scoring. Silent readings get a score of their own, because lips move differently without sound, once there are 20 the model has not learned from.
3. **Silent mode (Labs):** the lip-reading network (Conformer encoder, Transformer decoder, joint CTC and attention beam search) reads your mouth alone, showing your words as you go. Dictations over 20 seconds are split at your pauses and read in parts. Cleanup then fixes look-alike words using your vocabulary and screen, and is rejected if it strays from what your lips showed.

| Model | Job | Runs on |
|---|---|---|
| **Apple SpeechTranscriber** (default) | Speech to text, built into macOS, no download | On device |
| **Parakeet Ultra / TDT v3** | Speech to text, 25 languages (optional download) | Neural Engine |
| **Parakeet TDT v2** | Speech to text, English | Neural Engine |
| **Auto-AVSR VSR** | Lip reading (optional 220 MB download) | Core ML |
| **Apple Intelligence** (default) | Cleanup | On device, built into macOS 26 |
| **S1-mini** by Superwhisper | Cleanup (optional 484 MB download) | On device, built in via llama.cpp |
| **Ollama** | Cleanup | On device, any model you already have installed |
| **OpenAI** (`gpt-6-luna`) | Cleanup | Cloud, your own key, words and vocabulary only |
| **Anthropic** (`claude-haiku-5-5`) | Cleanup | Cloud, your own key, words and vocabulary only |

## Connect an AI agent

Open **Settings → AI agents** and copy the setup for your assistant, or run:

```bash
# Claude Code
claude mcp add --scope user silenttype -- "/Applications/SilentType.app/Contents/Helpers/silenttype" mcp
# ChatGPT (Codex)
codex mcp add silenttype -- "/Applications/SilentType.app/Contents/Helpers/silenttype" mcp
```

Then ask things like *"Add every product name in this document to my SilentType vocabulary."*

The same tool works in Terminal:

```bash
silenttype words add Kubernetes Figma
silenttype import team-names.txt      # one per line; "pria -> Priya" adds a fix
silenttype set cleanup ollama
silenttype history 10
```

| MCP tool | What it does |
|---|---|
| `list_vocabulary` | Lists your words and fixes |
| `add_words` / `remove_words` | Bulk-edits your words |
| `add_fixes` / `remove_fixes` | "When you hear X, type Y" rules |
| `get_settings` / `update_settings` | Reads and changes any setting |
| `recent_dictations` | Recent results, to suggest new vocabulary |

## Build from source

Requirements: macOS 14 or later, Xcode 16 or later, Python 3.12 (only to convert the model).

```bash
# 1. Convert the lip-reading model to Core ML (one time)
python3 -m venv .venv && .venv/bin/pip install -r tools/model/requirements.txt
git clone https://github.com/mpc001/auto_avsr tools/model/auto_avsr
.venv/bin/python tools/model/export_coreml.py --auto-avsr tools/model/auto_avsr \
    --checkpoint path/to/vsr_checkpoint.pth --out models
.venv/bin/python tools/model/verify_coreml.py --auto-avsr tools/model/auto_avsr \
    --checkpoint path/to/vsr_checkpoint.pth --models models

# 2. Build, test and install
swift test
scripts/build-app.sh --install
```

| Folder | Contents |
|---|---|
| `Sources/LipReader` | Mouth tracking, Core ML networks, beam search, on-device tuning |
| `Sources/SilentKit` | Settings, vocabulary, history, cleanup engines |
| `Sources/SilentTypeApp` | The menu bar app |
| `Sources/silenttype` | Command-line tool and MCP server |
| `tools/model` | Model conversion and verification |

## Roadmap

- Measure voice accuracy inside the app
- Silent mode leaves Labs when it reads 80% of words right on sentences mouthed without sound
- More languages, starting with Hindi and Hinglish

## Inspired by

SilentType remixes ideas from four apps into one built for silent dictation:

- [Lippy](https://github.com/farajgrow/lippy) – lip reading on the Mac, personal tuning
- [Lipflow](https://github.com/amywork777/lipflow) – a native Swift + Core ML lip-reading app
- [FluidVoice](https://github.com/altic-dev/FluidVoice) – on-device voice dictation with AI enhancement
- [Hex](https://github.com/anomalyco/hex) – fast local dictation, vocabulary and per-app output rules

SilentType's code is its own. Thanks to these projects for showing the way.

## Model credits

- Parakeet TDT v2 and v3 by NVIDIA, CC-BY-4.0. Parakeet Ultra, Core ML build by FluidInference, CC-BY-4.0.
- Cleanup can use "S1-mini" by "Superwhisper" (Apache-2.0 with a naming term; see its [LICENSE](https://huggingface.co/superwhisper/s1-mini/blob/main/LICENSE) and [NOTICE](https://huggingface.co/superwhisper/s1-mini/blob/main/NOTICE)). SilentType does not ship it; it downloads from Hugging Face only when you click Download, and runs inside the app.
- Built-in models run on [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT).
- Speech runs through [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0).
- Lip reading starts from Auto-AVSR (research use only, see MODEL_LICENSE.md).

## License

SilentType's code is released under the MIT License (see [LICENSE](LICENSE)). The lip-reading model weights are trained on research datasets and are licensed for non-commercial use; see [MODEL_LICENSE.md](MODEL_LICENSE.md).
