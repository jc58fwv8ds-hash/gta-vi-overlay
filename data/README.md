# data/

Translation dictionaries used by FreeCapture. **This folder is the canonical copy** (supervisor note 0138, 2026-11-29); the app reads its copies from `~/Library/Application Support/GTAOverlay/`, which `scripts/sync-dictionaries.sh` updates from here (keeping a timestamped backup of the previous copy).

| File | What it is | Used by |
|---|---|---|
| `reading-terms.json` | Fixed translations for reading mode (menus, signs, item and place names), keyed by the lowercased English line. A line is looked up whole, then with button hints and one-letter scraps trimmed; multi-line blocks are also looked up joined. | `AppDelegate.readingTerms` |
| `fewshot.json` | The fixed example pairs (決まり文句) sent before every translation: `{"user": English, "assistant": Japanese, "note": why}`. Read once at launch (note 1025). | `PlamoTranslator.fewShotExamples` |
| `reading-rules.txt` | The reading-mode rulebook: first-person rule, mild-tone note and replacements, context-slang line format, mouse/key notation, Gemma's instruction. `[見出し]` sections, `#` notes. Read once at launch (note 1025). | `ReadingRules` |
| `slang.json` | Slang and idiom rewrites applied to the English **before** translation (`from` → plain English `to`), whole-phrase and case-insensitive. Applies to subtitles and reading mode. An entry with `"context": true` (note 0746) is **not** rewritten: when the word appears, the reading-mode prompt tells the model that `to` is its meaning only where the context fits (`note` says the other readings), e.g. `cap` = 嘘 / 帽子. | `PlamoTranslator.loadSlangRules` |

DEA entries (`"source": "DEA-HOU-DIR-022-18"`, note 1025) come from the DEA's public report *Slang Terms and Code Words: A Reference for Law Enforcement Personnel* (July 2018, https://www.dea.gov/sites/default/files/2018-07/DIR-022-18.pdf), converted by `scripts/dea/` (see `build_dea_slang.py` for the rules).

Youth and gang slang (note 1113) come from Wikipedia's *Glossary of 2020s slang* (term list only; the Japanese meanings are our own) and the Missouri State Highway Patrol brochure *The Gang Glossary* (SHP-543 C, 2021), converted by `scripts/slang/youth_gang_slang.py`.

Sources: entries were decided by the user or by the supervisor under the user's delegation (see `docs/supervisor-notes-*.md` and `docs/review-phases-2026-11-28.md`), using public references (Stellar Gamer's GTA6 glossary, GTA Wiki, Rockstar's official site, on-screen text visible in public Japanese gameplay videos).

Rules:
- Edit the files here, then run `zsh scripts/sync-dictionaries.sh` and restart the app (no build needed; `GTAOverlay --data-check "text"` shows what a launch reads).
- Dictionaries, glossaries and slang data may be published (user decision 2026-11-28 21:53, note 2154).
- **The raw OCR corpus (text gathered from play) is never placed here** and stays in Application Support only.
