# GTA VI Overlay for macOS

An experimental local English-to-Japanese translation overlay for PS5 video captured on a Mac. Phase A uses a local recording to verify the path from video frame to Apple Vision OCR, changed-subtitle detection, local Plamo translation, and a transparent click-through AppKit window.

The app does not modify the game or console. It uses an existing llama.cpp runtime and a model supplied separately by the user. The current phase targets a recording; live capture, reading mode, and collection mode are later phases.

## Data boundaries

Game footage, OCR corpora, dictionary entries, and GGUF models are **not distributed in this repository**. Keep the corpus and dictionary under `~/Library/Application Support/GTAOverlay/`, or another path outside the checkout. The app must also work without a dictionary. The local implementation brief and test video are ignored by Git.

Per-frame OCR and translation diagnostics are written to `~/Library/Application Support/GTAOverlay/diagnostics/`. These logs include text derived from the recording and stay outside the repository.

## Build and run Phase A

Requires macOS 14 or later, Xcode Command Line Tools, and Homebrew's `llama.cpp` (`brew install llama.cpp`). Put the separately obtained `plamo-3-translate-0.8b-Q4_K_M.gguf` at `~/Models/plamo-3-translate-0.8b-gguf/`. The model is not bundled or downloaded by this project. See the [PLaMo GGUF model instructions](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF) for its license and runtime details.

From the checkout:

```sh
swift test
zsh scripts/build-app.sh
open .build/GTAOverlay.app --args /absolute/path/to/english-subtitled-video.mp4
```

Alternatively, run `swift run GTAOverlay /absolute/path/to/video.mp4`. Running from the checkout without a path picks `misuzu_demo.mp4`; launching the app elsewhere without a path opens a file chooser.

The app starts a local `llama-server` on `127.0.0.1:18080`, waits for Vision's first OCR request to finish, plays the file, and places a separate transparent click-through translation window over the preview. Closing the preview stops the server started by the app. Vision's first request took approximately 24 seconds in the development environment; subsequent requests were about 0.03 seconds. This start delay occurs before playback.

## Current verification limit

The provided demo has small English subtitles near the bottom and, in later scenes, an existing Japanese translation higher on the screen. The app has recognized and translated some English lines from the actual demo, but the current implementation does **not** meet the required full-line benchmark. A temporary synthetic video established the full OCR → Plamo → overlay path. See the [work log](docs/WORKLOG.md) for the current measurements and remaining misses.
