<p align="center">
  <img src="docs/assets/banner.svg" alt="SilentType: type with your lips, no sound needed" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-111?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-native-8B5CFF" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-5.10-F05138?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/on--device-Core%20ML-FF6FB5" alt="Core ML">
  <img src="https://img.shields.io/badge/license-MIT-2EA043" alt="MIT">
</p>

**SilentType** turns silent lip movements into text. Hold a key, mouth your words, release, and the text
appears at your cursor in any app. It reads your lips through the webcam, so it works without a microphone or any sound.

<p align="center">
  <img src="docs/assets/how-it-works.svg" alt="Hold Right Option, mouth your words, release and the text is typed" width="100%">
</p>

## Features

- **Silent input.** Type in meetings, libraries, open offices or late at night without making a sound.
- **Works everywhere.** Text is inserted at the cursor in any app, from Slack to your code editor.
- **On-device by default.** Face tracking, lip reading and text cleanup can all run locally on your Mac.
- **Smart cleanup.** A language model corrects words that look alike on the lips (e.g. "bat" vs "pat") before inserting.
- **Custom vocabulary.** Add names, products and jargon, plus "heard → type" fixes. Lip look-alikes such as "get hub" are matched to "GitHub" automatically.
- **Native and lightweight.** A Swift menu-bar app built on Core ML and Apple Vision.

## Under the hood

```mermaid
flowchart LR
    K([Hold ⌥]):::key --> C[Camera<br/>25 fps]
    subgraph M [On your Mac]
        direction LR
        C --> F[Face landmarks<br/>Apple Vision]
        F --> L[Mouth crops<br/>96 × 96]
        L --> R[Lip-reading model<br/>Core ML]
        R --> G[Top guesses]
        G --> X{Text cleanup}
    end
    X -->|Apple Intelligence| T
    X -->|Ollama| T
    X -->|Claude · optional| T
    T([Typed at your cursor]):::out

    classDef key fill:#8B5CFF,stroke:#8B5CFF,color:#fff
    classDef out fill:#FF6FB5,stroke:#FF6FB5,color:#fff
```

## Text cleanup

Choose a cleanup engine in **Settings → Text Cleanup**:

| Engine | Runs | Notes |
|---|---|---|
| Apple Intelligence | On device | macOS 26 or later |
| Ollama | On device | Default model `qwen3:4b-instruct` (`ollama pull qwen3:4b-instruct`) |
| Claude (Haiku 5.5) | Cloud | Requires an Anthropic API key; only text is sent |
| Off | On device | Built-in rules |

## Requirements

- Mac with Apple Silicon
- macOS 14 or later (Apple Intelligence cleanup needs macOS 26)
- Camera access and Accessibility permission (to insert text)

## Build from source

```sh
cd native/App
swift test --filter SilentTypeAppCoreTests   # unit tests
swift build                                  # debug build
../scripts/build-app.sh                      # app bundle and DMG, see native/App/README.md
```

Model files are prepared once with `scripts/download-models.sh` and the tools in `native/export/`.

## Roadmap

- Whisper mode (lips plus whispered audio)
- Personalised lip model trained on your face
- iPhone keyboard

## Inspired by

SilentType remixes ideas from four apps into one built for silent dictation:

- [Lippy](https://github.com/farajgrow/lippy) – lip reading on the Mac, personal tuning
- [Lipflow](https://github.com/amywork777/lipflow) – a native Swift + Core ML lip-reading app
- [FluidVoice](https://github.com/altic-dev/FluidVoice) – on-device voice dictation with AI enhancement
- [Hex](https://github.com/anomalyco/hex) – fast local dictation, vocabulary and per-app output rules

Thanks to these projects for showing the way.

## License

SilentType is released under the [MIT License](LICENSE). Third-party components are listed in [NOTICE](NOTICE).
The bundled lip-reading model ([Auto-AVSR](https://github.com/mpc001/auto_avsr)) has its own terms, which
limit it to non-commercial use; see [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES).
