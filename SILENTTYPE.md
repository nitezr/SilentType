# SilentDictation

Nitesh's personal silent dictation app, based on [Lipflow](https://github.com/amywork777/lipflow)
(MIT). Mouth words at the webcam, the text is pasted at your cursor.

The lip-reading model (Auto-AVSR, LRS3) is licensed for **non-commercial research use only**,
so this fork is a personal tool, not a product. See `THIRD_PARTY_NOTICES`.

`upstream` is Lipflow; pull its changes with `git fetch upstream && git merge upstream/main`.

## What this fork adds

- **Ollama cleanup in the native Mac app** (Settings → Text Cleanup → Ollama (local)): the lip
  reader's guesses are cleaned up by a local model (default `qwen3:4b-instruct`; plain
  `qwen3:4b` thinks for minutes, so avoid it). It gets the short few-shot prompt; about 0.3 s
  per cleanup on an M-series Air. instead of Apple
  Intelligence or Claude. Nothing leaves the Mac.

## Roadmap

1. Baseline: build the native app, mouth 50 of my own sentences, record accuracy.
2. Local cleanup (this change) and my Dictation Vocabulary list as custom words.
3. Whisper mode in the native app (port from the Python app).
4. Train on my face in the native app (port the personal tune-up).
5. Later: iPhone keyboard, AirPods start trigger, Hinglish phrases.

## Build (Mac, Apple Silicon, Xcode)

```sh
cd native/App && swift test --filter LipflowAppCoreTests   # pure-Swift unit tests
native/scripts/build-app.sh                                # see native/App/README.md
```
