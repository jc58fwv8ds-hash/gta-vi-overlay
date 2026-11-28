# data/

Translation dictionaries used by FreeCapture. **This folder is the canonical copy** (supervisor note 0138, 2026-11-29); the app reads its copies from `~/Library/Application Support/GTAOverlay/`, which `scripts/sync-dictionaries.sh` updates from here (keeping a timestamped backup of the previous copy).

| File | What it is | Used by |
|---|---|---|
| `reading-terms.json` | Fixed translations for reading mode (menus, signs, item and place names), keyed by the lowercased English line. A line is looked up whole, then with button hints and one-letter scraps trimmed; multi-line blocks are also looked up joined. | `AppDelegate.readingTerms` |
| `slang.json` | Slang and idiom rewrites applied to the English **before** translation (`from` → plain English `to`), whole-phrase and case-insensitive. Applies to subtitles and reading mode. An entry with `"context": true` (note 0746) is **not** rewritten: when the word appears, the reading-mode prompt tells the model that `to` is its meaning only where the context fits (`note` says the other readings), e.g. `cap` = 嘘 / 帽子. | `PlamoTranslator.loadSlangRules` |

Sources: entries were decided by the user or by the supervisor under the user's delegation (see `docs/supervisor-notes-*.md` and `docs/review-phases-2026-11-28.md`), using public references (Stellar Gamer's GTA6 glossary, GTA Wiki, Rockstar's official site, on-screen text visible in public Japanese gameplay videos).

Rules:
- Edit the files here, then run `zsh scripts/sync-dictionaries.sh` and restart the app.
- Dictionaries, glossaries and slang data may be published (user decision 2026-11-28 21:53, note 2154).
- **The raw OCR corpus (text gathered from play) is never placed here** and stays in Application Support only.
