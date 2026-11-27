# GTA VI Overlay for macOS

An experimental local English-to-Japanese translation overlay for PS5 video captured on a Mac. Phase A uses a local recording to verify the path from video frame to Apple Vision OCR, changed-subtitle detection, local Plamo translation, and a transparent click-through AppKit window.

The app does not modify the game or console. It uses an existing llama.cpp runtime and a model supplied separately by the user. The current phase targets a recording; live capture, reading mode, and collection mode are later phases.

## Data boundaries

Game footage, OCR corpora, dictionary entries, and GGUF models are **not distributed in this repository**. Keep the corpus and dictionary under `~/Library/Application Support/GTAOverlay/`, or another path outside the checkout. The app must also work without a dictionary. The local implementation brief and test video are ignored by Git.

## Status

Phase A is in progress. See [work log](docs/WORKLOG.md) for build checkpoints and known limitations.
