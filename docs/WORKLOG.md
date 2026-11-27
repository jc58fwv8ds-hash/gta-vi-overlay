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
- Initial still frames sampled at 90, 160, and 220 seconds emphasized an existing Japanese translation. This led to an incorrect early assessment that the demo could not verify English OCR. Later playback and closer frame inspection showed small English subtitles at the very bottom, with Japanese text higher on the screen. The correction is recorded below.

### Checkpoint: local Plamo translation

- Installed the existing llama.cpp Homebrew runtime (`llama-server`); no inference engine was implemented in this repository.
- Added a local server launcher using the user's external Q4_K_M GGUF and the model's recommended Jinja chat template options. Translation requests force `source_lang=en`, `target_lang=ja`.
- The first Vision request took about 24 seconds on this Mac; subsequent OCR took roughly 0.03 seconds. Playback now waits for a Vision warmup request, so the cold start delays launch rather than losing the first subtitle.
- Generated a temporary synthetic English-subtitle video outside the repository. Once playback began, OCR emitted `We need to get out of here.` at video time 0.25 s; Plamo returned `ここから出なきゃ。` with about 0.06 s model inference time. `swift test` passes.

### Checkpoint: overlay and app bundle

- Added a transparent, floating, click-through AppKit panel positioned over the video preview. It follows preview moves and resizes, and hides when minimized.
- Built the release executable into a local `.app` bundle. `swift test` and release build pass.
- Took a local desktop screenshot of the running synthetic English video. The Japanese translation appeared in a separate dark translucent panel above the original English subtitle. The screenshot and test media remain outside the repository.

### Correction after running the supplied demo

- The actual demo's lower English subtitle band works as input. Example: `Cop: Hey! Hey! Hold it right there.` was recognized and Plamo returned `警官：おい！おい！ちょっと待て。`.
- The initial OCR region was too tall and caught the demo's existing Japanese translation and other text. Restricted it to the lower 16% of the video, starting 4% from the bottom. Added punctuation-insensitive change comparison to avoid translating OCR flicker such as `Okay...` → `Okay.` twice.
- The user rejected the resulting subtitle accuracy. The 480×270 source, OCR region, preprocessing, sampling, and change detection are under investigation; the app does not yet meet the benchmark.

### Benchmark investigation and translation delivery

- Manually reviewed the full 278.4-second recording, including the subtitle sequence through approximately 194 seconds. The local reference and raw OCR output contain game-derived text and remain outside Git.
- The current narrow ROI recognized 43 of 67 reference physical subtitle lines at a 65% normalized string-similarity threshold. A wider recognition area with 2× scaling recognized 63 of 67 in an offline 4 fps frame pass. Strong contrast, monochrome processing, and Vision `.fast` were worse on sampled frames.
- In a real-time playback run, change detection emitted matching text for 51 of the 67 reference lines. This is below the required 67 of 67 and remains open.
- The original translation callback could discard a completed result when a newer OCR change incremented its version. Replaced it with an ordered queue that attempts every detected block and records detection, translation errors, display, and final counts in `~/Library/Application Support/GTAOverlay/diagnostics/`.
- Plamo translated clean multi-line input in a single request. A first line-only conclusion from the console log was incorrect because a translated second line appeared on the following console line. Output with no Japanese is now rejected, and incomplete multi-line translations are retried line by line. The demo run before this fix contained five English-only Plamo outputs from badly recognized input.
