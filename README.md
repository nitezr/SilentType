# SilentType

**Silent dictation for the Mac.** Hold Right Option, silently mouth what you want to say, let go,
and the text is typed at your cursor in any app. No microphone, no sound: just the webcam.

Personal tool by Nitesh. Lip reading, face tracking and cleanup can all run on the Mac.

```
hold ⌥ (right) → webcam → face landmarks → mouth crops (25 fps) → lip-reading model (Core ML)
                                                                         │
           paste at cursor  ←  cleanup (Apple Intelligence · Ollama · Claude · rules)  ←
```

## Text cleanup

The lip reader's raw guesses are tidied before they're pasted. Pick one in **Settings → Text Cleanup**:

| Choice | Where it runs | Notes |
|---|---|---|
| Apple Intelligence | On the Mac | macOS 26 or later |
| Ollama (local) | On the Mac | Default model `qwen3:4b-instruct` (`ollama pull qwen3:4b-instruct`), about 0.3 s |
| Claude | Anthropic API | Your own API key, text only |
| Off | On the Mac | Offline rules |

## Build and run (Apple Silicon, Xcode)

```sh
cd native/App
swift test --filter LipflowAppCoreTests   # unit tests
swift build                               # debug build
../scripts/build-app.sh                   # signed .app / DMG, see native/App/README.md
```

The app still uses Lipflow's internal names (bundle id, targets, `~/Library/Application Support/Lipflow`)
so upstream fixes merge cleanly.

## Roadmap

See [SILENTTYPE.md](SILENTTYPE.md). Next: your own vocabulary list, whisper mode and training on
your face in the native app, then an iPhone keyboard.

## Credits and licences

- Built on [Lipflow](https://github.com/amywork777/lipflow) by Amy Zhou (MIT, see [LICENSE](LICENSE)).
  Its original README is kept at [docs/upstream/LIPFLOW_README.md](docs/upstream/LIPFLOW_README.md),
  including the Python app for Windows and Linux.
- The lip-reading model comes from [Auto-AVSR](https://github.com/mpc001/auto_avsr) and is licensed for
  **non-commercial research use only** ([THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES)). SilentType is a
  personal tool and must not be sold or offered as a paid service with this model.
