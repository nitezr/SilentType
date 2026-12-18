<p align="center">
  <img src="docs/assets/banner.svg" alt="SilentType: type with your lips, no sound needed" width="100%">
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-8B5CFF?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-FF6FB5?style=flat-square">
  <img alt="On-device" src="https://img.shields.io/badge/lip%20reading-on--device-1A1440?style=flat-square">
  <img alt="MCP" src="https://img.shields.io/badge/AI%20agents-MCP%20%2B%20CLI-8B5CFF?style=flat-square">
</p>

**SilentType is silent dictation for the Mac.** Hold a key, mouth your words at the camera, let go, and the sentence appears at your cursor in any app. No microphone, no sound, nothing for the people around you to hear.

<p align="center">
  <img src="docs/assets/how-it-works.svg" alt="Hold the key, mouth your words, the text is typed for you" width="100%">
</p>

## Features

- **Works everywhere you type.** Mail, Slack, Notes, your browser, your editor. Text goes in at the cursor.
- **Private by design.** Lip reading runs on your Mac with Core ML. The camera is only on while you hold the key, and video is never saved or uploaded.
- **Smart cleanup.** Lips can't tell *p*, *b* and *m* apart. A language model turns the raw guesses into the sentence you meant. Choose Apple Intelligence, a local model through Ollama, or Claude.
- **Your vocabulary.** Teach it names, products and jargon. It also catches lip look-alikes, so "get hub" becomes **GitHub**.
- **Built for AI agents.** A bundled `silenttype` command doubles as an MCP server, so Claude or ChatGPT can bulk-add vocabulary, tune settings and learn from your recent dictations.

## How it works

```mermaid
flowchart LR
    K["Hold the key"] --> C["Camera frames"]
    C --> M["Mouth tracking<br/>(Apple Vision)"]
    M --> L["Lip-reading model<br/>(Core ML, on-device)"]
    L --> G["Top 5 guesses"]
    G --> P["Cleanup<br/>Apple Intelligence · Ollama · Claude"]
    V["Your vocabulary"] --> P
    P --> T["Typed at your cursor"]
```

1. While you hold the key, SilentType finds your face, crops a steady 96×96 view of your mouth and samples it at 25 frames per second.
2. A visual speech recognition network (a Conformer encoder with a Transformer decoder) reads the clip. A joint CTC and attention beam search produces the five most likely sentences.
3. The cleanup engine picks and repairs the right one using context and your vocabulary, then SilentType pastes it and restores your clipboard.

| Cleanup engine | Where it runs | Notes |
|---|---|---|
| **Automatic** | Best available | Ollama if running, then Apple Intelligence, then Claude |
| **Apple Intelligence** | On device | Built into macOS 26, no setup |
| **Ollama** | On device | Most accurate offline; `qwen3:4b-instruct` recommended |
| **Claude** | Cloud | Claude Haiku 5.5; only text is sent, never video |
| **Off** | On device | Best guess with basic punctuation |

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
| `Sources/LipReader` | Mouth tracking, Core ML networks, beam search |
| `Sources/SilentKit` | Settings, vocabulary, history, cleanup engines |
| `Sources/SilentTypeApp` | The menu bar app |
| `Sources/silenttype` | Command-line tool and MCP server |
| `tools/model` | Model conversion and verification |

## Roadmap

- Whisper mode: combine lips with a quiet whisper for higher accuracy
- Personal tuning: adapt the model to your face in a few minutes
- More languages, starting with Hindi and Hinglish

## Inspired by

SilentType remixes ideas from four apps into one built for silent dictation:

- [Lippy](https://github.com/farajgrow/lippy) – lip reading on the Mac, personal tuning
- [Lipflow](https://github.com/amywork777/lipflow) – a native Swift + Core ML lip-reading app
- [FluidVoice](https://github.com/altic-dev/FluidVoice) – on-device voice dictation with AI enhancement
- [Hex](https://github.com/anomalyco/hex) – fast local dictation, vocabulary and per-app output rules

SilentType's code is its own. Thanks to these projects for showing the way.

## License

SilentType's code is released under the MIT License (see [LICENSE](LICENSE)). The lip-reading model weights are trained on research datasets and are licensed for non-commercial use; see [MODEL_LICENSE.md](MODEL_LICENSE.md).
