# SilentType

**Silent dictation for macOS.** Hold a key, mouth your words, release, and the text appears at your cursor in any app.
SilentType reads your lips through the webcam, so it works without a microphone or any sound.

## Features

- **Silent input.** Type in meetings, libraries, open offices or late at night without making a sound.
- **Works everywhere.** Text is inserted at the cursor in any app, from Slack to your code editor.
- **On-device by default.** Face tracking, lip reading and text cleanup can all run locally on your Mac.
- **Smart cleanup.** A language model corrects words that look alike on the lips (e.g. "bat" vs "pat") before inserting.
- **Native and lightweight.** A Swift menu-bar app built on Core ML and Apple Vision.

## How it works

```
hold ⌥ (right) → webcam → face landmarks → mouth crops (25 fps) → lip-reading model (Core ML)
                                                                         │
       insert at cursor  ←  text cleanup (Apple Intelligence · Ollama · Claude · rules)  ←
```

## Text cleanup

Choose a cleanup engine in **Settings → Text Cleanup**:

| Engine | Runs | Notes |
|---|---|---|
| Apple Intelligence | On device | macOS 26 or later |
| Ollama | On device | Default model `qwen3:4b-instruct` (`ollama pull qwen3:4b-instruct`) |
| Claude | Cloud | Requires an Anthropic API key; only text is sent |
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

- Custom vocabulary
- Whisper mode (lips plus whispered audio)
- Personalised lip model trained on your face
- iPhone keyboard

## License

SilentType is released under the [MIT License](LICENSE). Third-party components are listed in [NOTICE](NOTICE).
The bundled lip-reading model ([Auto-AVSR](https://github.com/mpc001/auto_avsr)) has its own terms, which
limit it to non-commercial use; see [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES).
