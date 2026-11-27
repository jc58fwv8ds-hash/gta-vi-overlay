# Work log

## 2026-11-27 — Phase A kickoff

- Read the local implementation brief in full. The current authorization covers Phase A and creation of a public repository.
- Selected `gta-vi-overlay` as the repository name.
- Confirmed Xcode 27.2, Swift 6.4.2, a Plamo-3-translate 0.8B GGUF under `~/Models`, and the local demo recording.
- `llama-cli` / `llama-server` were not initially on `PATH`; runtime setup is part of the translation checkpoint.
- Planned checkpoints: repository/data exclusions; video OCR and subtitle change detection; local translation; transparent overlay and end-to-end verification. Build and commit at each code checkpoint.

The source brief, model, game recording, corpora, and dictionary files remain local and are not committed.

### Checkpoint: video input and OCR

- Added an AppKit video preview, 250 ms frame sampling, Vision OCR restricted to the bottom subtitle band, and a detector that waits for two matching blocks before emitting a translation unit.
- `swift test` builds successfully; two change-detector tests pass.
- Sampled the provided demo at 90, 160, and 220 seconds. The visible dialogue subtitles are already Japanese. This recording cannot establish that English OCR and English-to-Japanese translation work on real game footage. Keep the English input specification and verify the pipeline with a separate synthetic English-subtitle recording.

### Checkpoint: local Plamo translation

- Installed the existing llama.cpp Homebrew runtime (`llama-server`); no inference engine was implemented in this repository.
- Added a local server launcher using the user's external Q4_K_M GGUF and the model's recommended Jinja chat template options. Translation requests force `source_lang=en`, `target_lang=ja`.
- The first Vision request took about 24 seconds on this Mac; subsequent OCR took roughly 0.03 seconds. Playback now waits for a Vision warmup request, so the cold start delays launch rather than losing the first subtitle.
- Generated a temporary synthetic English-subtitle video outside the repository. Once playback began, OCR emitted `We need to get out of here.` at video time 0.25 s; Plamo returned `ここから出なきゃ。` with about 0.06 s model inference time. `swift test` passes.
