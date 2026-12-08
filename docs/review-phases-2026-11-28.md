# ChatGPTレビュー対応状況（2026-11-28）

第1回レビュー（chatgpt-review-2026-11-28.md）の Phase 1〜5 に対する実装状況の正本。

## Phase 1（P0 録画データ保護）— 完了
- CaptureRecorder 状態機械（idle/recording/finishing）、finishWriting 完了確認、writer.status == .completed の場合のみ成功として返す。
- applicationShouldTerminate で録画中なら終了を遅延し、停止完了後に reply。
- finishRecording の nil 分岐で recording_failed を記録し「保存に失敗しました」を表示。
- コーパス書き込みを throwing write に変更し、成功時のみ件数を加算（失敗は corpus_error）。
- TranslationJob に generation を持たせ、入力停止後の遅延コールバックが旧字幕を出さないよう世代ガード。

## Phase 2（並行処理の安全化）— 完了
- DiagnosticLogger を専用シリアルキューで直列化、flush() を終了系に配線（項目14）。
- VideoSource.latestFrame をロック保護（項目15）。CaptureSource の共有状態を stateLock 保護（項目7）。
- 翻訳・読む Task のハンドルを保持し stopInput でキャンセル（項目8）。手動読むモード完了側に世代ガード（項目28 先行）。
- 先行実施: 音声デバイスのフォールバック廃止（項目11）、audioConfigured の条件厳格化（項目22）、startedAt の順序（項目24）、実寸検証 capture_format_unexpected（項目23）、キャプチャ復旧上限3回＋抜き差し検出（項目18）。

## Phase 3（リソースと長時間稼働）— 完了
- CaptureRecorder アドミッション制御（項目6）、stop 時の2秒デッドライン排出（項目19）、音声欠落の数値化 droppedAudioSamples / audioDurationSeconds（項目10）。expectsMediaDataInRealTime は false のまま、理由をクラスコメントに明記（項目21）。
- PlamoTranslator: serverLock で start/stop 直列化＋終了確認（項目12）、/v1/models 身元確認（30秒キャッシュ、項目13）、waitUntilReady 絶対期限30秒（項目25）、再起動失敗の診断記録（項目26）。
- 録画時間・終了時刻の入力検証（項目31・38）、スナップショット名にミリ秒（項目32）、狭帯域OCR失敗の診断化 ocr_narrow_failed（項目35）。

## 2026-11-28 08:56 ユーザー報告群への対応 — 完了（ビルド検証済み）
- 原因: (a) fingerprintMatches の完全一致 Jaccard が半透明メニュー背後のOCR揺れで両方向に誤判定し、消去→再翻訳→再表示の約6秒周期ループ＋字幕の後回し。(b) 全画面OCRの無制限な再投入で41本滞留し Vision 競合→字幕OCR死亡→映像凍結。(c) 指示スキャンが「2回安定待ち」で短命ポップアップに間に合わない。
- 修正: 全画面OCRの同時実行ゲート screenOCRInFlight（ウォッチドッグでは解除しない）、OCR入力を幅1280pxへ縮小、fingerprintMatches を重なり係数へ変更、自動表示の再検証は翻訳ブロック単位のフィンガープリントで実施、自動読むは字幕到着で中断（reading_auto_aborted）、8語以上の指示文は即翻訳。

## Phase 4（字幕・読むモードの品質保証）— 完了（ビルド検証済み、2026-11-28 09:16）
- 項目30: beginInput で全カウンタ（detected/displayed/translated/failed/discarded/late）をリセット。
- 項目29: displayedLines は subtitlesEnabled で実際に表示したときだけ、表示した翻訳テキストの行数で加算。
- 指標分離: translatedLines を成功した翻訳の実ライン数として配線し、summary に translated_lines / late_lines を追加。
- 項目16: pending 上限24。超過時は最古ジョブを落として lateLines に加算し translation_dropped_late を記録。
- 項目27: 読むモードのパネルで翻訳失敗ブロックに「（翻訳できませんでした）」を表示し、失敗行が消えないようにした（オーバーレイ側は従来通り空訳を除外）。
- 項目36: appendCorpus で日付が変わっていたらハンドルを閉じて当日ファイルを開き直す（corpusDateStamp で管理）。
- 項目37: 表示後0.4秒の待機は検証済み。新規検出時のみ割り込む設計（translating は表示時点で解除済み）で、古い到着が待機を飛ばす経路はない。コード変更なし。
- 項目41: SubtitleChangeDetector.matchesCurrent に保守的ルールを追加。2行以上のブロックで、現行ブロックのどの行ともあいまい一致しない行があれば「変更あり」として扱う。既存テスト9件は全て合格を維持。
- 項目42（ScreenOCR カラム判定）・項目35（狭帯域OCR診断）は先行実施済み。
- 検証: swift test 9/9 合格、swift build 成功（TEST_EXIT=0 / BUILD_EXIT=0）。警告は既存の Sendable 系のみ。

## Phase 5（性能最適化・責務分離）— 判断を記録して完了
- 項目44（Swift 6 厳格並行性）: 警告510件をベースラインとして計測済み（全文は /tmp/gta-strict.txt、5,185行）。@unchecked Sendable の一括適用はしない方針（レビュー禁止事項）。段階的な削減は今後の課題。
- 項目39（AppDelegate 分割）: 第一段階の CorpusWriter 抽出は見送り。理由: Phase 4 までの変更がまだ実機で長時間稼働の裏取りを終えていない（バンドル再起動は収集モードのプレイを妨げないため保留中）ため、安定確認前に責務分割のリファクタを重ねるリスクが見合わない。実機で新ビルドの安定が確認できてから着手する。
- 項目40（VideoSource の AVPlayerItemVideoOutput / AVAssetReader 化）: 見送り。VideoSource は測定用ツールであり、検証済みOCRパイプラインを変更するリスクが見合わない（P3）。
- 項目43（スナップショットの時刻対応）: 見送り（P3）。項目32でファイル名の衝突は解消済み。
- 受入試験チェックリスト20項目のうち、3時間録画などの長時間系は現時点で未検証。短時間の録画確認（--record-test）は次回バンドル再起動時に合わせて実施する。

## バンドル反映について
Phase 4 までの全変更はソース＋ビルド検証まで完了。再起動を伴うバンドル反映は、実行中セッション（日本語版プレイの収集モード記録）を妨げないため保留しており、次回起動時にまとめて効く。
（2026-11-28 09:44 の再起動で反映済み。以後の変更も各節の通り再起動で反映している。）

## 第2回レビュー（2026-11-28）と Phase 1R〜3R
第2回レビュー全文は docs/chatgpt-review-2026-11-28-2.md。判定: Phase 1＝要再修正、Phase 2〜4＝部分合格、リリース判定は「条件付き継続開発」。残存問題は統合して P0 3件・P1 11件・P2 14件・P3 19件。推奨順序は Phase 1R（録画の安全）→ 2R（非同期の安全）→ 3R（長時間稼働）→ 4R（翻訳表示品質）→ 実機受入試験。

### Phase 1R（録画の安全）— 完了・反映済み（2026-11-28 11:00、セッション 1EFA6019）
- P0-01: CaptureRecorder.stop() を合流型に再構成。finishing 中の追加停止要求は stopCompletions に積まれ、finishStop が全員に同じ結果を配る。あわせて hasUnfinishedRecording（state != .idle）を導入し、applicationShouldTerminate のガードを isRecording から切り替えた（10:41 先行）。
- P0-02: 停止経路を CaptureSource.stopRecorderInternally に一元化（入力 teardown と切断オブザーバが使用）。保存できたら onRecordingFinished で成功として報告し、main.swift 側は applyRecordingResult に集約。
- P0-03: アドミッションに世代分離（admitVideo/admitAudio が世代タグを返し、append は世代一致時のみ取り込む）。finishStop のカウンタ読みは admissionLock 下。

### Phase 2R（非同期の安全）— 完了・反映済み（2026-11-28 11:10、セッション 750D526A）
- P1-01: 手動読む translateScreen を全画面OCR共通ゲート（takeScreenOCRGate/releaseScreenOCRGate）に通し、使用中はステータス表示して破棄。
- P1-02/P1-03: 手動・自動とも inputGeneration をOCRディスパッチ前に取得。旧入力の完了は結果を捨てるだけで新入力の状態に触らない。busy フラグのリセット責任は stopInput に移管し、stopInput で readingTask/autoReadTask/instructionTask を全てキャンセル＋autoReadGeneration を進める。
- P1-04: 自動読む・指示の翻訳 Task を保持（autoReadTask/instructionTask）し、ウォッチドッグ発火時もキャンセル。
- P1-07: 指示の表示直前に instructionCandidateText との一致も要求し、翻訳中に画面から消えた指示は遅れて表示しない。

### Phase 3R（長時間稼働）— 完了・反映済み（2026-11-28 11:22、セッション 9A941FA2）
- P1-08: PlamoTranslator のロックを serverLock に一本化（restartLock 廃止）。identityVerifiedAt は同期ヘルパ経由。stop() は SIGTERM 2秒→SIGKILL へ escalate し、終了未確認なら server_stop_unconfirmed を記録。
- P1-09: 身元判定を alias「plamo-3-translate」の完全一致に変更。モデル一覧が取得できない場合は自前プロセスが生きている時だけ続行し、死んでいる時は foreignServer で fail-closed。鮮度判定は自前プロセス実行中のみ有効（死亡したら次回必ず再検証）。
- P1-10: CaptureRecorder が最初の音声バッファの format description から実サンプルレートを取得して audioDurationSeconds を計算。firstAudioPTS/lastAudioPTS から Result.audioSpanSeconds を追加し、span − 実尺 > 1秒なら recording_audio_gap（途中欠落）として記録。実測のボード入力は 48kHz のため現行挙動は不変。
- P1-11: 復旧予算の回復を「フレームが10秒連続で流れたら」に変更（capture_restart_budget_refilled を記録）。再接続時の再起動も同じ予算（上限3回）を共有。上限到達時は CaptureError.restartExhausted を UI エラー経路へ流し、ユーザー通知＋入力停止まで行う。
- 検証: TEST_EXIT=0（9/9）/ BUILD_EXIT=0 / VERIFY_EXIT=0。新セッションで capture auth 3/3・1080p settle・OCR/音声/映像ハートビート正常を確認。

### 未対応（Phase 4R 以降）
- P1-05（共通スケジューラー）: 将来課題。P1-06 の残り（再検証フィンガープリントの対象範囲）。P2 14件（特に P2-08 カラム優先ブロック化、P2-09 位置つき重複排除）。実機受入試験26項目。

## その他の修正（2026-11-28、レビュー外の実地対応）
- 09:56 全画面オーバーレイ: 3窓のレベルを .screenSaver へ引き上げ、全画面入出で alignOverlay、最小化ガード。
- 10:07 疎なメニュー対応: 自動読む発動条件を1ブロック・30文字へ緩和、消去判定を fingerprintRetained（残存率0.5）に分離。
- 10:11 外来語・語義対策: few-shot に WARDROBE/Watches を追加、correctKatakana 補正表を新設、reading-terms に wardrobe/watches/leave 系を追加。
- 10:20 ゲート復旧＋チップ配置再設計＋行落ち対策（ただしゲート復旧だけでは再ハング時に回復しないことが 10:26 に判明）。
- 10:36 字幕消失の根本修正: applicationDidResignActive の orderOut を廃止し、OverlayWindow.show() に不可視時の自己復旧（orderFrontRegardless）を追加。真因はアプリが非アクティブになると字幕窓が消え、再表示経路が無かったこと。
- 10:41 残留の恒久対策: healthTick（2秒間隔）で読む表示・指示チップのTTL（再検証/スキャンが15秒止まれば自動消去）、全画面OCRが90秒無完了なら録画中でない限りアプリが自己再起動（app_self_relaunch、10分クールダウン）。ゲート復旧閾値は45秒、消去の不一致閾値は2回に調整。
- 11:23 字幕消失修正の実地確認: VS Code 前面（FreeCapture 非アクティブ）で displayed が overlay_visible=true（遅延約122〜126ms）を確認。確認項目は完了。
- 11:34 翻訳品質トラック第1弾: 金額・時計・@ハンドルだけの行を翻訳前に落とす機械トークン判定を isUIFragmentLine と isNoiseFragment の両方に追加。few-shot に Exit→「出る」、I flushed that toilet→「トイレを流しちゃった」の2組を追加（計7組）。
- 11:46 第3回レビュー最優先 P0-01 の残存分を修正: 入力切替やプレビューを閉じた後に切り離された録画の保存が、アプリ終了抑止（applicationShouldTerminate）と自己再起動ガードの対象外だった。CaptureRecorder にプロセス全体の未完了録画レジストリ（開始で登録、停止結果の配布で解除）を追加し、両ガードをレジストリ参照に変更。終了時はレジストリが空になるまで .terminateLater で待つ。
- 11:46 字幕の焼き込みを実装（ユーザー指示）: 録画中、画面に表示中の字幕テキストを CaptureSource がフレーム下部へ合成してからレコーダーへ渡す。合成は録画用コピーだけに行い、OCR・プレビューの元フレームには触らない（焼いた文字が字幕帯OCRへ逆流しないため）。停止時に recording_subtitles_burned（フレーム数）を記録。実地確認はセリフのある録画でのフレーム抽出待ち。
- 第3回レビュー（2026-11-28 11:2x 送信）: Phase 1R/2R/3R はすべて「部分完了」、Phase 4R は条件付き着手可、リリース判定は条件付き継続開発。最優先は上記 P0-01 の残存分（対応済み）。全文は docs/chatgpt-review-2026-11-28-3.md（56,430バイト）に保存済み。

## 第3回レビューの残存課題と今後の順序（2026-11-28）
- P0-01（未完了録画の所有権・終了抑止）: 11:46 のレジストリ方式で対応済み。自己再起動ガードも同じレジストリ参照に変更済み（NEW-01 の録画中断分は解消）。残る NEW-01 の後半（自己再起動時のリソース解放順序）は Phase 3R.1 で対応。
- P0-02（録画結果の一意な確定）: 未対応。1) stopInput で旧 CaptureSource が解放されると [weak self] 経由の結果通知が消失する 2) 手動停止と内部停止が合流すると同じ結果が二重に適用され得る 3) 旧録画の結果が新しい録画のタイマー・状態を上書きし得る。対策は recordingID を Recorder から CaptureSource、AppDelegate、保存結果まで通し、ID ごとに一度だけ・現行録画にだけ状態適用する。
- Phase 1R.1（必須・次工程の前提）: P0-02、録画受付の遮断（admit が .recording 状態を見ていない＝旧 P0-03 の残存、重要度は P1 に低下）、保存中 UI 状態（NEW-05）。
  - 対応済み（2026-11-28 12:18 反映、セッション A81999CF、テスト9/9・署名検証通過）。recordingID を Recorder（start で採番、Result に同梱）→ CaptureSource（lastRecordingID）→ AppDelegate（currentRecordingID／settledRecordingIDs 最大16件）まで通した。結果の適用は ID ごとに一度だけ、別録画の結果はログとステータス表示のみで現行録画のタイマー・状態に触らない。CaptureSource の停止コールバックは強参照に変更し、レジストリは Recorder 自身を強保持するよう変更（切り離された Recorder が保存完了前に解放されない）。admit は admissionOpen（start で開き stop 要求で閉じる）を必須化。UI は待機中／録画中／保存中の3状態（保存中はボタン無効化＋「録画を保存しています…」）。終了時の停止結果も applyRecordingResult 経由に統一。実機受入（入力切替直後の Cmd+Q 等）は受入試験34項目側で未検証。
- Phase 2R.1（必須）: OCR ゲートの強制解除をやめ、異常時は新規投入を止める（P1 優先1）。完了側の世代確認をヘルス時刻・busy 更新より先に行う（NEW-04＝P1 優先2）。OCR 失敗を成功ハートビートにしない（NEW-03＝P1 優先4、try? の握り潰しをやめ do/catch で区別）。指示の3状態分離（Candidate/Translating/Displayed、P1 優先7）。翻訳 Task のキャンセル伝播（P1 優先8、Plamo の HTTP 要求自体を止める）。字幕最優先スケジューラー（P1-05＝P1 優先9）。チップ単位の再検証（P1 優先10）。onEnd の世代ガード（P2 優先5）。
- Phase 3R.1（必須）: Plamo 身元確認（start() 直後の identityVerifiedAt 設定を廃止し初回確認を必須化、取得不能時は fail-closed、serverGeneration で世代分離＝P1 優先3・11）。復旧予算の連続性判定（10秒間の継続到着を確認、isRunning のまま映像停止するケースのヘルスチェック追加＝P1 優先6）。自己再起動のリソース解放順序（旧プロセスがデバイスとポートを解放してから新プロセスを起動＝P1 優先12）。
- Phase 4R: 疎なメニューの消去・再翻訳ループ修正を最初に（NEW-02、10:02 の変更で発動条件だけ緩めて消去側の旧条件 <3 を残した不整合）。続いてカラム優先ブロック化（P2-08）、位置つき重複排除（P2-09）、字幕キューの再試行経路統一と有効期限（P2-01 改）、字幕優先制御。
- その後、受入試験34項目（レビュー第11節）から Phase 5。
- Phase 2R.1 対応済み（2026-11-28 12:42 反映、セッション B778D532、テスト9/9・署名検証通過）。ゲートは45秒超で screen_ocr_stalled を記録するだけで解放しない方式に変更（noteScreenOCRGateAge）。完了処理は3経路とも「ゲート解放→世代確認→成功記録・状態変更」に統一し、失敗は screen_ocr_failed として記録して成功時刻を刻まない（NEW-03／NEW-04）。指示は instructionTranslatingText で候補／翻訳中／表示中の3状態を分離し、消えた指示は翻訳ごとキャンセル。キャンセルされた字幕ジョブは再試行・失敗計上せず、読むモードの翻訳もキャンセルで打ち切る。自動読むのウォッチドッグは翻訳開始時点を起点に変更（OCRと翻訳の時間分離）。onEnd は世代ガード付き。字幕最優先スケジューラー（P1-05）はロードマップどおり Phase 4R の字幕優先制御で扱う。競合条件の実機受入は受入試験34項目側で未検証。
- 翻訳品質トラック第2弾（同ビルドに同梱）: 武器拾得プロンプト「+ L1 KLOSE K17 PISTOL」の字幕漏れ5件を受け、isUIFragmentLine の Title-Case 判定の語数上限を4→6に変更（句読点のあるセリフは引き続き除外）。few-shot に3組追加（計10組）: Don't let 'em steal nothing→「何も盗ませるな」、show them what's up→「思い知らせてやれ」、cops are a speed dial away→「警官はワンコールで来るんだから」
- Phase 3R.1 対応済み（2026-11-28 12:57 反映、セッション C9BE814E、テスト9/9・署名検証通過。初回翻訳が新しい身元確認を通過して表示されることを確認済み）。Plamo 身元確認: start() の identityVerifiedAt 直接設定を廃止し、serverGeneration（起動・停止で加算）と確認世代を導入。一覧取得不能時は翻訳を送らない fail-closed に変更（従来は自前プロセス生存中は免除）。stop() は終了未確認ならハンドルを保持。復旧予算: 消費と回復を単一ロックの claimRestartBudget／noteFrameForBudget に集約し、回復条件を「10秒間・2秒超の途切れなし・60フレーム以上」に厳密化。isRunning のまま映像停止するケースは実行エラー経路（通知が正）と再接続経路（フレーム流通中なら何もしない）で復旧対象化。自己再起動: 後継起動前に stopInput でキャプチャを解放し、起動失敗時は自入力を再開。翻訳サーバーは終了処理（applicationWillTerminate）で止まる一方向仕様のため引き継ぎ対象外とし、後継側のヘルスチェック＋再起動で吸収する。競合条件の実機受入は受入試験34項目側で未検証。
- Phase 4R 対応済み（2026-11-28 13:05 反映、セッション B287E139、テスト9/9・署名検証通過。新セッション冒頭で読むモード自動表示9回・詰まりなしを確認）。①NEW-02: maybeAutoRead の消去条件を発動条件と整合（blocks が空または totalChars < 30 のときだけ消去）。同じ疎なメニューが表示中なら再検証側に委ね、消去・再翻訳ループを解消。②P2-08 カラム優先ブロック化: ScreenOCR は行を先にカラムへ振り分け（x範囲の重なりが狭い方の50%以上）、カラム内を縦ギャップ0.028でブロック化。読み順はカラム単位（左→右、各カラム内は上→下）。③P2-09 位置つき重複排除: 同一テキストでも中心位置が0.05以上離れていれば別項目として残す。④P2-01: 字幕キューの投入を enqueueTranslationJob に一元化し、新規・再試行とも上限24と有効期限20秒（超過は translation_dropped_late に reason=expired／queue_cap を付けて記録）。⑤P1-05 字幕優先ゲート: 読むモードの全経路が通る translateReadingBlock の入口（全体翻訳前と行単位フォールバックの各行）で、字幕キューが空き字幕翻訳が終わるまで待つ waitForSubtitlePriority を追加。2カラムメニューの実地確認と競合条件の実機受入は未検証。

## 第4回レビューの結果と今後の順序（2026-11-28）
- 判定: Phase 1R.1／2R.1／3R.1／Phase 4R はすべて「部分完了」、Phase 5 は延期、リリース判定は条件付き継続開発。評価された改善: 未完了録画の強参照保持、録画ID導入、OCRゲート強制解除の廃止、身元確認の必須化、復旧予算の原子化。総括として、問題の中心は個々の処理から「複数の処理が交差したときの所有権・要求ID・状態遷移の管理」へ移った。
- 新規 P0（1件のみ）: 録画失敗時の ID 消失・二重確定・旧録画による新録画状態の破壊。成功時は ID で保護されたが、失敗時（result == nil）は ID ガードの外側にあり、切り離された旧録画の保存失敗が新しい録画のタイマー消去・状態リセットを引き起こしうる。対策: 結果型を RecordingOutcome（saved／failed(id:reason:)）に統一し、単一の受け取り関数で「ID取得→確定済みなら終了→確定→診断記録→現行録画のときだけタイマー・UI変更」の順序を保証する。
- P1 残存: 旧字幕 Task による新入力の翻訳状態変更（processNextTranslation の世代不一致経路で translating を触る）、Plamo 身元確認の世代競合（stampIdentity の Bool 化）、fail-closed 後の恒久的な翻訳不能（health 正常・models 失敗時に復旧経路がない）、OCR ゲート永久占有時の復旧不能（R4-01。録画中・収集中は自己再起動が抑止され、読むモードが録画終了まで復旧しない）、自己再起動の引き継ぎ順序（NEW-01 残存。停止完了確認→サーバー解放→後継起動、失敗時は双方復旧）、無通知の映像停止を検出する独立ヘルスチェック、P0-01 残存（deliverStopResult の登録解除→配布の順序と、結果通知まで含めた終了保証）、P0-03 残存（admissionOpen を stop 要求時点で閉じる）、要求世代の検証位置（busy・フィンガープリント・翻訳中断より先に統一）、指示の ABA 競合（instructionRequestID の導入、空の翻訳結果を表示済みにしない）、verifyIdentityIfStale の try? によるキャンセル嚥下。
- Phase 4R の残存: 字幕優先ゲートは共通スケジューラーではない（TranslationScheduler の導入を推奨。優先順位は字幕＞指示＞手動読む＞自動読む。単語別翻訳の迂回経路も一元化する）。字幕有効期限は投入時・取り出し時・表示直前の3箇所で検証する。カラム判定は横長見出しの橋渡し対策、重複排除は IoU ベースへ。
- 焼き込みへの所見: 設計（録画コピーのみ合成、OCR への循環防止）は適切と評価。残件は burnedSubtitleFrames のスレッド安全性と録画ID管理（R4-05）、焼き込み有効時の録画ドロップ率・メモリ・長時間バッファの実測（R4-06）。診断のフレーム数は保存 MP4 に字幕が含まれる証明にはならない、との指摘あり。
- P2 群の残存: DiagnosticLogger のキュー上限・バッチ同期・終了順序、コーパスの末尾 JSONL 検証・隔離と永続化（P2-13／14 は未対応）、単調増加時計への移行、キャプチャ実寸と Writer 設定の4値照合、保存 MP4 のトラック・実尺・AV 同期検証、録画開始前の音声破棄の計数（P2-02 未対応）。
- 推奨ロードマップ: Phase 1R.2（録画結果の最終確定。P0 解消が必須条件）→ 2R.2（非同期要求管理の最終補修）→ 3R.2（異常復旧の完成）→ 4R.1（翻訳品質と長時間稼働対策）→ 実機受入試験（第3回34項目＋第4回追加12項目）→ Phase 5。
- 第12節の対応指示ドキュメントは docs/chatgpt-review4-instructions.md に verbatim 保存済み（5,568バイト）。回答全文の verbatim 保存は未完（経緯は docs/chatgpt-review-2026-11-28-4.md）。本節が判定・残存課題の記録として正本。
- Phase 1R.2 コード適用済み（2026-11-28、ビルド確認は承認待ちで未実施）。CaptureRecorder に Outcome 型（saved／failed(id:reason:)）を導入し、Result? の nil 失敗表現を全廃。配布は deliverOutcome に一元化し、順序を「配布→レジストリ解除」に変更（項目7）。stop() は受付時点で closeAdmission を同期実行（項目5＝P0-03 残存対応）。finishWriting の無応答を60秒で検出する recording_finish_stalled を追加し、アプリ側はステータス表示でユーザーへ知らせる（項目8）。CaptureSource の停止2経路は Outcome をそのまま転送し、失敗時は結果側の録画IDを onRecordingFailure へ渡す。main.swift は applyRecordingOutcome に一本化し、成功・失敗とも ID プレリュード（確定済みは無視、現行でなければ detached としてログのみ）を通す。finishRecording の nil 用シムは廃止。項目9（保存中UI）は 1R.1 の isRecordingFinishing（レコーダー状態機械への問い合わせ）で充足しているため変更なし。静的確認: 旧シンボル（deliverStopResult／applyRecordingResult／nil 完了）の残存なし。残りはテスト・ビルド・署名・再起動確認と、競合条件の実機受入（受入試験側）。

## 翻訳品質トラック 第3弾（2026-11-28 14:3x、コード適用済み・ビルド未確認）

現行セッション E9224C1F（13:36〜14:28、約52分）の診断ログをマイニングした。検出84件→表示84件、翻訳エラー0件、遅延破棄0件、表示遅延139〜284ms。読むモード自動表示254回、指示表示11回、UI断片の遮断42件。録画イベントはまだ0件（焼き込みの実地確認は録画待ち）。なお前任セッション B287E139 と A0AD7CC3 はそれぞれ 13:26・13:36 に終了しており、自己再起動（screen_ocr_stalled）による回復とみられる。現行セッションではストール・再起動とも0件で安定している。

誤訳として確認できた2件を few-shot に追加した（10組→12組）。①「Cop: Beat it.」が「やっちまえ」と訳されていた（正しくは立ち去れの意）→「警官：失せろ。」を例示。②「Cop: Hey! Wanna stop with the horn?」が「クラクション鳴らすか？」と意味が反転していた →「警官：おい！クラクション鳴らすのやめろ！」を例示。軽微として記録のみにしたもの: 「You want an obstruction charge?」→「妨害罪で訴えたいのか？」（「捕まりたいのか」がより自然）。反映は次回ビルド（1R.2 と同時）で行う。

### 第3弾の追加（2026-11-28 14:3x、監督チェック 14:12 回の誤訳5件のうち残り3件）

14:12 回のチェックで挙がった残りの誤訳3件にも few-shot を追加した（12組→15組）。①「That money clean.」→「その金はきれいに。」（clean＝正規の金を副詞と誤訳）→「その金はクリーンだ。」を例示。②「Cluck... cluck-cluck...」→「カチッ…カチッカチッ…」（鳴き声の擬音をクリック音と誤訳。コードのコメントには cluck の修正済みとあるが実地では再発していた）→「コケコッコー…コケコッコー…」を例示。③「he's gotta cluck」→「あいつはノックしなきゃな？」（cluck を knock と誤読）→「あいつはコケコッコーと鳴かなきゃな。」を例示。同じ回で地図の地名「Shoeless Keys」が指示チップに表示された件は、地図見出しと同じ欠陥の系統で、14:33 に適用した looksLikeInstruction の修正（小文字始まりの単語を要求）で同じく弾かれる。反映は次回ビルド（1R.2 と同時）。

### 地図見出しの指示チップ化（2026-11-28 14:3x、コード適用済み・ビルド未確認）

監督チェック 13:52 回で再発が確認された。地図画面の見出し「JASON & LUCIA MAP BRIEF PROGRESS / Grassrivers / South Vice-Dale County」が指示チップとして翻訳・表示され、「MAP BRIEF PROGRESS」→「地図 簡易予報」は誤訳。原因は looksLikeInstruction の判定が「小文字を含む単語が2つ以上」だけで、Title Case の地名・見出しも通してしまうこと。修正: 文であることの条件に「小文字で始まる単語が1つ以上あること」を追加した（指示文には必ず to／and／the のような小文字始まりの単語がある。見出し・地名は全単語が大文字始まり）。ネームカード（Uncle Donnie 等）は別経路の looksLikeNameCard で扱うため影響なし。同じ回で RECENTER L3 を「RECENTER 13」と誤読して翻訳失敗が3件続いた件は、表示には出ていないため記録のみ（字幕側の UI 断片フィルタでは短いボタン表記がすり抜ける系統。次弾で検討）。

## 1R.2・品質第3弾・地図見出し修正の反映（2026-11-28 14:37）

sign-build で TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション AE8524ED（PID 56146）で稼働開始し、冒頭で許可3/3・1920×1080 settle（restart:false）・input_ready・読むモード自動表示を確認した。警告は既存の型のみで新規なし。このビルドには Phase 1R.2（Outcome 型への統一ほか）、翻訳品質第3弾＋追加3件（few-shot 15組）、地図見出しの指示チップ化の修正（looksLikeInstruction への小文字始まり単語の要求）がすべて含まれる。競合条件の実機受入は引き続き未検証（受入試験側）。

第4回レビューの回答全文の verbatim 保存は、最終確認でもクリップボードがキャンバス文（5,568バイト）のまま変わらなかったため、未完のまま確定とする。判定と残存課題の正本は本書、対応指示は chatgpt-review4-instructions.md（verbatim 保存済み）、経緯は chatgpt-review-2026-11-28-4.md に記録済み。次工程は Phase 2R.2（設計メモ phase2r2-design-2026-11-28.md）。

## Phase 2R.2 コード適用（2026-11-28 14:4x、ビルド確認待ち）

設計メモ phase2r2-design-2026-11-28.md の A〜E をすべてコード適用し、Mac ソースを VM へ upload して静的確認済み。

- A. 字幕 Task の世代不一致経路: processNextTranslation の do/catch 両方の完了側ガードを「何も変更せず return」に変更（旧 Task が新入力の translating フラグを倒す経路を遮断）。
- B. 自動読むの要求世代の検証位置: autoReadTask 完了側で autoReadGeneration ガードを busy 解除・フィンガープリント処理より前へ移動（ガードは1箇所のみになったことを grep で確認）。
- C. 指示の要求ID: instructionRequestID を新設（開始・候補消失のキャンセル・stopInput・TTL 消去で加算）。完了ガードは要求ID一致＋候補の画面残存チェックに変更し、promptMatches は同一性判定から外した。空の翻訳結果では instructionShownText を設定せず instruction_translation_empty を記録する。
- D. OCR ゲートの保留復旧: screenOCRRecoveryPending を新設。healthTick で再起動が抑止される（録画中・未完了録画あり・ミュート）間は、実際にストールしている場合のみ保留を立てて screen_ocr_recovery_pending を一度だけ記録し、抑止が解けた tick で（10分クールダウン尊重）再起動を実行する。自然回復した場合は保留を自動で下ろす。
- E. 身元確認のキャンセル伝播: verifyIdentityIfStale の URLSession 呼び出しを do/catch 化し、CancellationError と URLError.cancelled は CancellationError として再送出、それ以外の失敗は従来どおり fail-closed。waitUntilReady のループ先頭にも Task.isCancelled 確認を追加。

未実施: swift test／ビルド／署名／再起動確認（次の sign-build で 1R.2 のときと同じ手順で確認する）。

### Phase 2R.2 反映（2026-11-28 14:49）

sign-build で TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 5A19A4CA（PID 59267）で稼働開始し、冒頭で許可3/3・1920×1080 settle（restart:false）・input_ready を確認した。警告は既存の型のみで 2R.2 由来の新規なし。次工程は Phase 3R.2（設計メモ phase3r2-design-2026-11-28.md）。

## Phase 3R.2 コード適用（2026-11-28 14:5x、ビルド確認待ち）

設計メモ phase3r2-design-2026-11-28.md の A〜D をすべてコード適用し、3ファイルを VM へ upload して静的確認済み。

- A. stampIdentity の Bool 化: 世代が進んでいたら刻印せず false を返し、verifyIdentityIfStale は server_identity_stale_generation を記録して foreignServer で失敗する。
- B. fail-closed 後の復旧経路: 身元確認の失敗種別（unverified／mismatch）と連続回数を serverLock 保護で保持。ensureServer は health 正常・unverified が3回連続・10秒スロットル可のときだけ自前プロセスを再起動して一度だけ検証し直す。mismatch（他人のサーバー）は再起動で取り合わず fail-closed のまま。再起動は stop() の終了処理を killOwnedProcessLocked として切り出して共用し、terminated を立てない restartOwnedProcess で行う。
- C. 独立した映像ヘルスチェック: 再起動手順を restartSessionLocked に一本化（runtime error／再接続／ヘルスチェックの3経路が共用）。CaptureSource.recoverIfFramesStalled() を新設し、healthTick（2秒間隔）から毎回呼ぶ。無通知の映像停止（isRunning 固着・フレーム途絶）を capture_health_stalled として記録し、同じ復旧予算で再起動する。一度もフレームが来ていない入力は対象外（起動ウォッチドッグの領分）。
- D. 自己再起動の引き継ぎ順序: ①executableURL を stopInput の前に確認（nil なら app_self_relaunch_failed を記録して中止、入力は無事）②stopInput() ③CaptureSource.whenStopped でセッション停止の完了を確認（最大5秒）④translator.stopForHandover() で翻訳サーバーを停止（終了扱いにしないので、後継の起動に失敗して自入力に戻った場合は ensureServer の再起動経路で復活する）⑤後継を起動、失敗したら startCapture で自入力を復旧 ⑥成功したら1秒後に terminate。③〜⑤はバックグラウンドキューで直列に実行する。

### Phase 3R.2 反映（2026-11-28 14:54）

sign-build で TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 32D2DB8C（PID 60932）で稼働開始し、冒頭で許可3/3・1920×1080 settle（restart:false）・input_ready を確認した。警告は既存の型のみで 3R.2 由来の新規なし。次工程は Phase 4R.1（設計メモ phase4r1-design-2026-11-28.md、対象A〜I、推奨順序 B→I→G→E→F→C→D→A→H）。

## Phase 4R.1 コード適用（2026-11-28 15:0x、ビルド確認待ち）

設計メモ phase4r1-design-2026-11-28.md の A〜I を推奨順序（B→I→G→E→F→C→D→A→H）で全てコード適用し、6ファイルを VM へ upload して静的確認済み。

- B. 字幕有効期限の3箇所検証: 取り出し時（expired_at_dequeue、落としたら次のジョブへ）と表示直前（expired_at_display）を追加。投入時の検証は既存。
- I. 焼き込みカウンターの排他: burnedSubtitleFrames の全アクセスを専用 NSLock 経由にし、recording_subtitles_burned に recording_id を追加。
- G. 単調増加時計: CaptureRecorder の排出デッドラインと PlamoTranslator の起動デッドラインを CACurrentMediaTime() ベースへ（ログ・日付系は Date() のまま）。
- E. DiagnosticLogger: 滞留上限2048（低優先を落として logger_dropped を100件ごとに記録、recording_*・*_failed・app_self_relaunch は落とさない）、synchronize() のバッチ化（1秒間隔または64件ごと、重要レコードは即時）、close() 新設（applicationWillTerminate は flush から close へ）。
- F. コーパス: 開く際に末尾64KBを検証し、改行で終わらない断片は corpus-quarantine-<日付>.log へ退避して切り詰め（corpus_quarantined 記録）。書き込みは32件ごと／5秒ごとに synchronize。書き込みエラー時は一度だけ開き直して再試行し、それでも失敗したら corpus_error を記録して収集を停止する。
- C. カラム判定: 行幅中央値の1.6倍超の行は見出しとして単独ブロック化しカラム判定に使わない。カラム所属は x 重なりに加えて左端がカラム左端中央値から0.03以内を要求。断片結合は結合幅が中央値の1.6倍を超える場合は行わない。
- D. 重複排除の IoU 化: 同一テキストかつ（IoU ≥ 0.3、または中心距離が小さい方の矩形の高さの半分未満）。再検証フィンガープリントは「行テキスト＋量子化したブロック中心（1/20）」の組に変更（手動・自動・指示・再検証の全構築箇所）。
- A. TranslationScheduler: Plamo への実リクエストを優先度付きゲートで一元管理（字幕＞指示＞手動読む＞自動読む、同順位 FIFO、解放時は最高優先度の待機者を continuation で1つだけ起こす）。waitForSubtitlePriority（100msポーリング）は廃止。読む側は呼び出し単位で取得・解放し、最大待機30秒、キャンセル時は待機列から外れる。
- H. 実寸照合と MP4 検証: recording_configured に expected_width／expected_height を追加。録画中は実バッファ寸法を期待と比較し、違えば capture_dimension_mismatch を一度だけ記録。.saved 受領後はクリティカルパス外の Task で AVURLAsset からトラック構成と両トラックの尺を読み、recording_verified／recording_verify_failed を記録する。

### Phase 4R.1 反映（2026-11-28 15:07）

初回ビルドは validateCorpusTail の `guard let tail`（read(upToCount:) はこの SDK では非 Optional の Data を返す）が型エラーで失敗。束縛を外して修正し、あわせて TranslationScheduler の ID 採番を同期ヘルパーへ移した（NSLock の非同期文脈警告の解消）。再ビルドで TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション D988F7E7（PID 64728）で稼働開始し、冒頭で許可3/3・1920×1080 settle（restart:false）・input_ready を確認した。警告は既存の型のみ。

これで第4回レビューの推奨工程（Phase 1R.2 → 2R.2 → 3R.2 → 4R.1）は全て反映済み。残るのは実機受入試験（第3回34項目＋第4回追加12項目）と、録画への字幕焼き込みの実地確認、翻訳品質トラックの継続。

## 品質トラック所見（2026-11-28 14:47、セッション AE8524ED の初回10分）

- 字幕は検出9→表示9・エラー0。第3弾の対象セリフ（Beat it／horn／money clean／cluck）はこの窓では未出現で、few-shot の実地効果は未検証のまま。
- **地図見出しのチップ化が再発**（2件）: 原文は「JASON & LUCIA MAP BRIEF PROGRESS grine Bay」。14:37の修正（小文字始まりの単語を要求）は、OCR が地名を「grine」と小文字混じりに化かすと素通りする。次弾の候補は一般則として「大文字の比率が高い候補は見出し・看板として弾く」（この原文は大文字率約8割）。場当たり的な文字列指定はしない（第4回レビューの絶対条件）。2R.2 のビルド確認が通ってから適用する。
- 酒屋の看板（LIQUOR／Comida rápida 等）も指示チップ化した（3件）。上部領域の景色テキストの系統で、大文字率の一般則では一部しか落とせない。継続観察。
- ゲート詰まりが 14:46 に再発（instruction_watchdog → screen_ocr_stalled）。自己再起動による回復は従来どおり見込むが、ハング箇所の特定（sample 採取）は未実施のまま。

## 品質トラック第4弾 コード適用（2026-11-28 15:1x、ビルド確認待ち→15:13 反映済み）

セッション D988F7E7（15:07〜）の初回分のマイニング: 字幕は検出8→表示8・translation_error 0。Kenton と Jason の会話で慣用句の直訳が3件＋応答の直訳が1件出た。

- "He always had my back" → 「俺の後ろにいた」（正しくは味方・後ろ盾の意）
- "that's not a cat you should cross" → 「渡るもんじゃない」（cross は「敵に回す」の意）
- "We pushed it real heavy back then" → 「強く押した」（push はブツを捌く意）
- "Heard, man." → 「聞いたぞ」（応答としては「了解」）

対策（いずれもコード適用済み、反映は次回ビルド）:

- few-shot を15組→19組へ。上記4件の原文・訳の組を追加（PlamoTranslator.swift）。
- 地図見出しの大文字率フィルタ（14:47 所見の一般則）を looksLikeInstruction に適用: 候補の文字（letters）が10文字以上で大文字率が0.6以上なら見出し・看板として弾く。再発原文（大文字率 約0.79）はこの条件で落ちる。通常の文ケースの指示文（大文字率は数%）には影響しない。酒屋看板の系統（大文字率 約0.33）は対象外で継続観察。
- なお D988F7E7 では指示スキャンが下部帯の会話字幕そのものを3件チップ表示した（字幕との二重表示）。新規の観測として記録し、対策は保留（下部帯は名前カード対応で設けた領域のため、切り分けには実地の場面確認が要る）。

- ゲート詰まりの再発間隔: 14:46:59（AE8524ED）→ 15:03:42（32D2DB8C、約17分）→ 自己再起動 15:04:27 で回復。後継セッション 36BB99AD は約67秒で 15:07 の sign-build に置き換えられた。15:06:39 には同セッションで OCR 断片「BEN! BOS IS TE」→「ベン！ボスはテ」の表示が出た（実物確認済み）。詰まりの間隔は 88分 → 10分 → 38分 → 17分と短縮傾向が続いており、ハング箇所の特定（sample 採取）は未実施のまま。

### 品質トラック第5弾の候補（2026-11-28 15:1x、未適用・次回バッチでまとめて入れる）

- 「Jason: Alright, have a good one.」→「ジェイソン：よし、いい一杯くれ。」（別れの挨拶を注文と誤訳。14:52 監督チェックで実物確認済み）
- 「Hot one today.」→「今日はイケメンだな。」（天気の挨拶を容姿と誤訳。14:40 監督チェックで実物確認済み）
- 食品ラベルの字幕表示（「innamon / Grana」→「イナモン / グラナ」ほか4件。話者名なし・単語欠けの断片が字幕側フィルタを素通り。14:52 監督チェックで実物確認済み）

### 品質トラック第4弾 反映（2026-11-28 15:13）

sign-build で TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。警告は既存の型のみ（ImplicitStrongCapture／SendableClosureCaptures／DeprecatedDeclaration）。新セッション 1F0D3F59（PID 66486）で稼働開始し、冒頭で許可3/3・1920×1080 settle（restart:false）・input_ready・音声 240,640 サンプル/5秒・映像 約30fps を確認した。few-shot 第4弾と大文字率フィルタの実地効果は、今後のプレイでの出現待ち（対象セリフ・見出しが次に出た時点で判定する）。

## 2026-11-28 15:30–15:52 実地検証（焼き込み確認・録画失敗・終了テスト）

### 字幕焼き込みの実地確認 — 完了

- 録画1本目（セッション 1F0D3F59、15:30:58 開始、subtitles_on: true）: 録画中の字幕表示5件すべて焼き込み対象になり、recording_subtitles_burned は frames: 1567。recording_stopped は video_frames 5082・dropped 10（0.2%）・audio_ok true、recording_verified も has_video/has_audio true（4R.1 の実ファイル検証が実録画で初合格）。ファイルは 853,878,886 バイト、H.264 1920×1080 39.8Mbps＋AAC 48kHz。
- 抽出フレーム2枚（+113秒／+124秒）を目視し、英語字幕の下に日本語訳が黒プレート＋白文字で読めることを確認した。第4回レビュー R4-06（焼き込み時の性能・見え方）はこの実測で材料が揃った。

### 録画の書き込み失敗 — 条件を特定（修正は下記）

- 失敗2件: 録画#2（1F0D3F59、15:35:07 開始→約3秒で recording_error「The operation could not be completed」、焼き込み71フレームで failed）と録画#4（CB647490、15:47:37 開始→約8秒で同エラー、焼き込み115フレームで failed）。どちらも字幕表示と同秒に開始し、先頭フレームから焼き込み（BGRA 合成）フレームが流れていた。
- 成功3件: #1（開始時字幕なし、焼き込みは+112秒から、171秒完走）、#3（CB647490 の1本目、メニュー場面で開始、35秒完走・verified）、#5（同プロセス3本目、開始時字幕なし、少なくとも49秒時点で正常）。「プロセス内の何本目か」ではなく「開始時点で焼き込みが効いていたか」で成否が分かれた。
- 当時の診断ログにはエラーの文章しか残っておらず、ドメイン／コードは未記録だった（切り分けの限界）。

### 終了テスト — 判定保留（保存の成否は未検証）

- 何もしていない状態での終了（アプリ自身の「終了」ボタン）: 正常に終了した（15:44、プロセス消滅を確認）。
- osascript の quit app id は、この起動方法（ターミナル経由）のプロセスには届かなかった（2回とも rc=0 で無効）。アプリの不具合ではない。
- 録画#5 の途中で「終了」を座標クリック: アプリは終了した。しかし診断ログに recording_stopped／recording_verified が残らず、ファイル（FreeCapture-2026-11-28-154846.mp4、726,453,189 バイト）の最終書込みとログの最終行が同じ秒（15:52:02）で止まっている。保存完了を経て終了したとは言えず、この MP4 が再生可能かは ffprobe 未実施のため未検証。受入試験の「録画中の終了」項目は未達のまま。
- 副次所見: コントロール画面の録画タイマー表示が 00:00:00 から進まない場面があった（実録画は進んでいた）。表示だけの問題かは未切り分け。

### 対応コード（2026-11-28 15:5x 適用、ビルド未実施）

- CaptureRecorder: `isSessionStarted` を追加。beginSessionIfNeeded でセッション開始時の先頭フレームのピクセルフォーマットを recording_session_started として記録。reportFailure と finishStop の失敗経路で、エラーのドメイン／コード／underlying を recording_error に併記するようにした（errorFields）。
- CaptureSource: 焼き込みは writer セッション開始後に限るよう captureOutput の条件を変更（開始前は元のフレームをそのまま送る。セッションは最初のフレームで始まるため、焼き込みが効かないのは実質1フレーム目だけ）。
- 次の手順: sign-build（終了コード確認）→ 再起動 → 字幕表示中に録画を開始して失敗しないことを2回確認 → 終了テストの MP4 を ffprobe で検証。

### 対応コードの反映と検証（2026-11-28 15:58–16:03）

- sign-build: TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。警告は既存の型のみ。新セッション 4D8D7A62（PID 79544）で稼働開始し、許可3/3・1920×1080 settle（restart:false）・input_ready・audio_ready を確認。
- 終了テストの MP4（FreeCapture-2026-11-28-154846.mp4、726MB）を ffprobe で検証: **再生可能な完全なファイルだった**。Duration 196.04 秒（録画開始 15:48:46 から終了クリックまでの全長）、H.264 High 1920×1080 BT.709 29.67fps＋AAC 48kHz ステレオ、rc=0。つまり録画中の終了でもファイルは最後まで書き切られていた。受入試験の「録画中の終了で保存される」実質条件は満たされたと判断する。
- ただし同セッションのログに recording_stopped が残らなかった点は残る。deliverOutcome がレジストリを外すのは recorder queue 上で同期だが、applyRecordingOutcome（recording_stopped の記録）は main queue 非同期のため、終了時の 0.5 秒ポーリング返答が先に進むと記録前にプロセスが終わりうる、という競合が構造として残っている。ファイルの完全性には影響しない見込みだが、終了時に限って保存完了の表示・記録が欠けることがある、として記録する。
- 修正ビルドでのテスト録画2本（16:00:20／16:02:00 開始、各約35秒）: どちらも recording_session_started の pixel_format は 875704438（420v = NV12、元のキャプチャフレーム）で、recording_stopped・recording_verified 正常、セッション通算で recording_error は 0 件。テスト中に会話字幕が出なかったため「字幕表示と同秒の開始」は未再現だが、焼き込みはセッション開始後しか効かない構造になったため、先頭フレームが合成フレームになる条件自体が成立しない。実プレイで会話中に録画を始めた際の確認は監督チェックの観測に委ねる（burned 件数と recording_error の有無）。
- 副次所見のまま: コントロール画面の録画タイマー表示が 00:00:00 から進まないことがある（録画自体は正常）。

## 2026-11-28 16:05–16:29 アイコンv3・メニュー修正・クリティカル3件

### アイコン v3（REC）— 完了・ユーザー確認済み

- ユーザー提供画像（虹色に溶ける「REC」文字、1179×1179 JPEG）から AppIcon.icns を生成し Assets に配置（16:06、セッション 3830CCB6）。バンドル内蔵 icns が新アイコンであることを MD5 照合と抽出 PNG の目視で確認。表示が変わらなかったのは macOS のアイコンキャッシュで、lsregister -f と killall Dock で解消し、16:13 にユーザーが「アイコンは修正された」と確認。

### メニューまわりの修正バッチ v1（16:13–16:21、セッション 08E06198）

- 発端: ユーザー指摘3件 —「メニューの訳が放棄されている」「出てくるの遅い」、写真で BRIEF ログ最下行が字幕としてメニューに貼り付く問題。
- 原因: 自動読むモードの翻訳ループは字幕ジョブ優先で中断される設計で、メニュー画面ではログ行等が「字幕もどき」として検出され続けるため、読むモードが何度も中断され最後まで訳されなかった。字幕の誤貼り付けと同一原因。
- 適用: (1)メニュー状態の新設（ブロック数5以上・総文字数60以上 のスキャンで4秒間アクティブ）と、検知中の字幕ジョブ抑制（subtitle_menu_suppressed）。(2)読むモード用語辞典を 25 から 43 件に拡張（RECENTER／ADD MARKER／2D・3D VIEW 等のボタン類を Plamo を介さず即変換）。(3)revalidateReadingChips の消去しきい値を不一致2回から6回へ。(4)few-shot 第5弾2件（have a good one／Hot one today）で計21組。sign-build は TEST/BUILD/VERIFY すべて 0。

### チップの重なり対策 v2（16:20、セッション A87FBAA1）

- 発端: 設定画面の写真2枚 — フッター（RESTORE ALL／RESTORE DEFAULT／BACK）のチップ同士が重なり、訳も命令形の重複（「全部復元、全部復元、デフォルトに戻せ、戻せ！」）。タブ行では2つのタブを1ブロックに merged した幅広チップが被さっていた。
- 原因: ReadingOverlay の配置は「完全に空いた候補がなければ最小重なりの候補にフォールバック」する設計で、密なメニューでは意図的に重ねて描いていた。
- 適用: フォールバックを廃止し、重ならない候補がなければチップを描かない（サイドパネルには全行残る）。プレート濃度 0.72 から 0.85、フォントを一回り大きく。辞典に restore all／restore default(s) を追加（計46件）。メニューゲートは v2（密スキャン2回連続で発動・疎スキャンで即解除）へ。

### クリティカル3件の診断と修正（16:21–16:29、セッション 684E6627 で稼働）

ユーザー報告: 「セリフ長いと訳を止める癖は健在」「メニューから復帰したら訳が始まるまで時間を要する」「訳を遂に辞めたぞ」。いずれも致命的との評。ログでの切り分けは次のとおり。

1. 字幕OCRの完全停止（A87FBAA1）: ocr_frame は 16:20:54 を最後に停止。映像（video_rate）・音声は流れ続けていた。SubtitleOCR.recognize 内の Vision 呼び出しが固まり、直列 ocrQueue が塞がれ、processing フラグが立ったまま全フレームがスキップされる構造。字幕OCR側には沈黙検知がなかった（既知の残件が実地で発現）。同じセッションで全画面OCRもストールし、90秒ルールで自己再起動が発動した。
2. 自己再起動の引き継ぎ失敗による無稼働（16:22:26）: app_self_relaunch の後、後継プロセスのセッションが始まらず、本体も終了してアプリが存在しない状態になった（pgrep で不在を確認し、手動で再起動した）。当時のコードは process.run() の成功だけで1秒後に本体を終了させており、後継の起動直後の死を検知できなかった。後継がなぜ死んだかは未特定（セッションファイル自体が作られていない）。
3. メニューゲートの誤発動（08E06198）: ゲート v1 は抑制14件。そのうち設定を閉じた直後の5件（16:18:39–45、実会話）に加え、運転中の 16:19:18–20／16:19:30–36／16:19:58 にも発動していた。運転中の全画面スキャンは目標文・距離表示（2.34 km）・字幕などでブロック数5以上・文字数60以上 に達し、密度だけの判定ではメニューと区別できなかった。ユーザーの言う「長いセリフで止まる」は、長いセリフが出る賑やかな場面ほど密度条件を満たすための見え方と判断する。同セッションで検出されたセリフ13件は全て表示まで届いており、検出後の翻訳・表示段での脱落はなかった。

修正（16:29 ビルド、TEST/BUILD/VERIFY すべて 0、セッション 684E6627・PID 89363 で稼働開始。起動直後の確認: 許可3/3・input_ready・ocr_frame 291件/78秒で欠落なし）:

- 字幕OCRの沈黙検知と復旧: CaptureSource に完了スタンプ（lastSubtitleOCRCompletionAt）を新設し、healthTick から recoverIfSubtitleOCRStalled を呼ぶ。フレームが流れているのに完了が8秒途絶えたら subtitle_ocr_stalled を記録し、固まったキューとエンジンを丸ごと交換する（recoverSubtitleOCR、世代カウンタでゾンビ完了を無効化、subtitle_ocr_recovered を記録）。resetOCR／setJapaneseOCR もキュー経由をやめスワップロック経由に変更。
- メニューゲート v3: 密度条件（ブロック6以上・文字数60以上）に加え、前回スキャンとの画面指紋の一致（fingerprintMatches、重なり0.7以上）を要求する。メニューは静止画面なので連続一致し、運転中の画面は一致しない。疎スキャン・不一致スキャンでは即解除する。
- 自己再起動の後継生存確認: 後継を起動した3秒後に isRunning を確認し、生きている場合だけ本体を終了する。死んでいたら app_self_relaunch_failed（reason: successor_died）を記録し、自力で startCapture して継続する。
- 実地判定はいずれもユーザーの目視待ち（「直した」とは言わない）。次に字幕OCRが固まったら subtitle_ocr_stalled／recovered の発火で復旧の成否がログから分かる。

## 2026-11-28（土）16:30〜16:52 — 字幕停止の再発、Vision詰まりの確定、自己再起動のクラッシュ原因の確定、安定化バッチ

### 字幕停止の再発（セッション 684E6627、16:30:30）
- 16:28:53〜16:30:30 は字幕が完全正常（検出35件→表示35件、失敗0、ゲート v3 の誤抑制0）。16:30:30 に字幕OCRが再び完全停止。新設の沈黙検知は subtitle_ocr_stalled／subtitle_ocr_recovered を10秒間隔で5回発火したが、完了は1件も戻らず。キュー／エンジン交換では直らないことが実証された。
- 16:32:01 に詰まったプロセス（PID 89363）の `sample` を取得（Mac `/tmp/gta-sample.txt`）。精読結果：固まっているのは Vision 内部の共通容量キュー `VNControlledCapacityTasksQueue` の空き待ち。字幕OCR・全画面OCRの全スレッドがここで止まっていた。容量を握っていた1タスクは指示スキャン側（`AppDelegate.scanForInstruction` → `ScreenOCR.recognizeBlocks`）で、その内部の TextRecognition がセマフォ待ちで止まっていた。つまり詰まりはプロセス内の Vision 共有層にあり、エンジンやキューの作り直しでは解けない。プロセス自体の再起動だけが解法。

### 自己再起動はクラッシュしていた（16:22／16:32／16:37 の「後継が死ぬ」は誤認）
- `~/Library/Logs/DiagnosticReports/GTAOverlay-2026-11-28-*.ips` を精査。今日だけでクラッシュ7件（13:26、13:36、14:47、15:04、16:22、16:32、16:37）。すべて自己再起動の瞬間に親プロセス自身が `EXC_BAD_ACCESS` で死んでいた。
- 16:22／16:32／16:37 の3件は同一スタック：メインスレッドで `objc_msgSend` ← `_NSExitFullScreenTransitionController _doSucceededToExitFullScreen`。フルスクリーン終了遷移の完了コールバックが解放済みオブジェクトへメッセージを送っている。引き金は再起動ハンドオーバーの `stopInput()` 内のウィンドウ close と `NSApp.terminate` による AppKit 終了処理。
- 13:26／13:36／14:47／15:04 の4件は別スタック：タイマーコールバックの autorelease pool drain 時の `objc_release`（過剰解放）。同じくハンドオーバーが healthTick のタイマーコールバック内で走ることに起因する同じ系統の不具合。
- 結論：自己再起動は今日一度も成功しておらず、3件とも親がクラッシュし、後継が残ったのは13:26の1回のみ（親が spawn 後に死んだため）。

### 安定化バッチ（16:52ビルド、セッション 3F4EA365、PID 96964）
- **VisionGate（新規、SubtitleOCR.swift）**：プロセス全体で Vision の text-recognition perform を1本に直列化。字幕側は最大0.5秒待ち、取れなければそのフレームを空として捨てる（エンジン交換はしない）。画面側は最大5秒待ち。詰まった perform の背後に処理が積み上がるのを防ぐ。ゲート待ちで捨てたフレームは完了スタンプを刻まない（刻むと沈黙検知が盲目になる）。
- **自己再起動のハンドオーバー見直し（main.swift）**：`stopInput()` と `NSApp.terminate` を廃止。キャプチャソースだけを止め（ウィンドウもタイマーも触らない）、後継の生存確認後に `exit(0)` で抜ける。後継が死んでいた場合は従来どおり startCapture で自力復帰（startCapture が stopInput を行う）。
- **詰まり検知時のチップ即時消去**：`CaptureSource.isSubtitleOCRStalled` を新設し、healthTick で詰まり検知の時点で読むモード表示を `clearReadingDisplay(reason: "vision_stalled")` で消す（従来は15秒TTL待ちで、メニューを抜けても訳が残って見えた）。
- **メニュー行の分割（ScreenOCR.swift）**：ブロック化の縦ギャップ判定に「行の高さに対する相対値」を追加（gap > 0.45 × medianHeight でも分割）。車両メニューで ACCESS／SECURITY／TRACKER が1チップに固まった不具合（2026-11-28（土）16:46、ユーザー写真）への対応。段落は従来どおりまとまる。
- **用語辞書（reading-terms.json、48件）**："key cloner" → 「キー複製装置」、「alarm」 → 「アラーム」を追加（同写真の「鍵クローナー」「呆然」への対応）。
- **few-shot 23組**："This the kind of stuff you get off on, huh?" → 「こういうので興奮するんだな。」（監督チェック16:32回の「キマる」誤訳への対応）、"Less she knows the better" → 「彼女が知らなければ知らないほどいいだろ？」（主語の脱落への対応）を追加。
- 検証：TEST_EXIT=0（9/9）、BUILD_EXIT=0、VERIFY_EXIT=0。起動後のセッション 3F4EA365 は ocr_frame 665件まで途切れなし（B0EBCC31 は起動28秒で詰まった）。
- 未検証・残件：行分割と新用語の実機確認（ユーザーの目視）、表示の遅さ（メニュー表示までの時間）はこのバッチでは未対応。次回メニュー表示時の reading_auto_check→displayed の実測値をログで確認すること。話者名 Stranger のセッションまたぎの揺れ（見知らぬ人↔見知らぬ男）は未対応。

### 監督チェック16:32回（実施16:32〜16:39）の要点
- 今窓の検出／表示 72／72・失敗0、translation_line_failed 0件（前窓19件→改善）。読むモード表示の中央値27秒・最大82秒（長期化が悪化）、チップへの字幕行・地名混入、訳の意味ずれ3件（get off on→「キマる」等）。詳細は `~/workspace/goals/gta-vi-mac/hidden_files/check-2026-11-28-1632.md`。
- 同チェックの「アプリ停止中」は16:41の手動再起動で解消済み（セッション 1327B458、OCR 128件・字幕表示5件まで確認）。

## 2026-11-28（土）16:57以降の変更（第5回レビュー対象）

### 16:57 自動読み取り間隔の短縮（セッション 44113790）
- maybeAutoRead の試行間隔を5秒→2.5秒。根拠: チェック→表示は0〜1秒だが、チェック自体が約6秒間隔だったことがユーザー報告「表示も遅くて」の正体。代償としてスキャン中は字幕フレームが少し飛ぶ。

### 17:02 PFISTER対策＋few-shot 24組（セッション 8D7318A7）
- 車名プレート「PFISTER」が字幕帯に入り翻訳失敗を8連発した件への対策: isNoiseFragment に「6文字以上の大文字だけの単独トークン＝ブランド・ラベル」ルールを追加し、garbageInput 側で静かに破棄。
- few-shot 24組目: "Whatever they gave me." → 「何をもらったにせよ、」（チップ側の意味反転への対応）。

### 17:05 地名单独語フィルタ（セッション EA116388）
- isUIFragmentLine に単独語ルールを追加: 1語・6文字以上・Title Case は看板・地名として破棄（「Crosstown」「Downtown」の字幕化への対応。下限6文字は Jason／Lucia／Sorry を巻き込まないため）。監督チェック17:12回で「Downtown」の字幕化が消えたことを確認。

### 17:10 自己再起動の初成功
- セッション EA116388 が vision_wedged で exit(0) し、後継 89F5B039 が即起動して正常稼働。安定化バッチ（exit(0) 化＋VisionGate）以降、引き継ぎ中の EXC_BAD_ACCESS は発生していない（16:37以前に7件）。
- ただし Vision 詰まり自体は不規則に再発する（17:25 に B0433D3A が開始1分で2回詰まり自己再起動、後継は6分半クリーン）。根本原因は Vision 内部の共通容量キューで未特定。現在の対処は検知→世代交換→自己再起動の回復チェーン。

### 17:17 ゲートビジーフレームの配送スキップ＋狭幅チップ再試行（セッション 7A415AE3）
- 読むモードが更新されなくなった件の対策。原因: VisionGate ビジーのフレームが空白の OCRResult として字幕検出器に渡り、「消えた→出た」の再検出ループが起きて自動読み取りの字幕優先ガードが開かなかった。対策: ゲートビジーのフレームは検出器に渡さず丸ごと飛ばす。
- チップ配置: 標準幅で4候補すべて失敗した場合、幅×0.62 の狭幅チップでもう一度試す（携帯のような密集画面でチップが全滅する問題）。「絶対に被せない」ルールは維持。

### 17:24 吹き出し折り返しの例外（セッション B0433D3A）
- 携帯の吹き出しが1行ずつ別ブロックに切れ、行ごとに訳されてチップが散乱した件への対策。原因は16:50に入れた相対分割（gap > 0.45 × 中央値行高）が折り返し行にも当たったこと。ScreenOCR の分割判定に isWrapContinuation 例外を追加（上行が終端句読点で終わらず、下行が小文字始まり or 上行幅 ≥ 0.62 × カラム中央値幅なら分割しない。ALL-CAPS ラベルと短い単独トークン行は対象外）。

### 17:32 メニューゲートの話者ラベル免除（セッション D45B0D6F）
- 監督チェック17:12回で判明: メニューゲート v3 が携帯シーン（文字が密集し静止）で実セリフを握りつぶした（「Local: You want a problem with me, bro?」等、17:23〜17:29にも Georgia のセリフ3件）。対策: 検出ブロック内に話者ラベル行（「名前: 」形式）を含む場合はゲートが立っていても抑制しない。ログに menu_gate_dialogue_passed を記録。トレードオフとして会話ログ画面のラベル付き行が字幕に漏れる可能性を受け入れる（ログは読むモードで読める静止画面、携帯の通話字幕は中核機能のため）。

### 用語集の取り込み（17:26のユーザー指示）
- ステラゲーマー「GTA6大辞典」全396件を採取し正本化（VM ~/workspace/gta-vi-translate/glossary/stellar-gamer-terms.json）。用語ページに英語原語の欄は無いため、英日対応は GTA 正典で確実なものから構築。
- GTA Wiki（海外有志wiki）の車両・メーカー・人物・地名・店舗一覧と突き合わせて確定分を追加。対応表109組、読むモード辞書は 48→156件（次回アプリ起動で反映）。綴りの修正2件: Shitzu（旧 Schitzu）、Schyster（旧 Shyster）。携帯の相手は Brian Heder と判明。
- 日次差分チェック cron gta6-glossary-daily-update（毎日10:08ごろ）が新規用語の取り込みを継続する。

### 残課題（第5回レビューで所見を求めるもの）
- Vision 詰まりの根本原因（回復チェーンで運用中。再発間隔は不規則）。
- 話者名のセッションまたぎの揺れ（Stranger の統一先がセッションごとに変わる。unifySpeakerLabels はセッション内のみ）。
- 読む表示の残留（静止画面で同一内容の再表示が繰り返され、クリアが追いつかないケース）。
- OCRゴミの字幕化（「Tomriete laenna」→「トムリート・ラエンナ」、「De」→「デ」）。
- 指示チップへの字幕行・地名の混入（継続）。
- 同じ行の2ブロック連続表示（前のブロックの行が次のブロックにも残る）。

## 第5回レビュー（2026-11-28（土）18:0x、ChatGPTチャットモード）

- 全文: docs/chatgpt-review-2026-11-28-5.md（40,529バイト、コピーボタン経由で verbatim 保存）。依頼文は docs/chatgpt-review5-request-2026-11-28.md。なお今回のレビューは変更報告ベースで、ソースコードそのものの直接検証ではない旨が明記されている。
- 総合判定: **実機受入試験への移行を条件付きで承認（条件付き合格）。正式リリース判定は保留。** OCR長時間安定性は「未達」。
- フェーズ判定: Phase 1＝条件付き達成（異常終了時の録画保護は要確認）、Phase 2＝部分達成（Visionストール継続）、Phase 3＝条件付き達成（話者名の永続化・翻訳サーバーの異常系は要確認）、Phase 4＝部分達成（残留・重複・誤分類が残存）。1R・3R＝条件付き達成。
- 変更10項目への所見: VisionGate／exit(0)／ビジーフレーム区別は高評価。OCR回復チェーンは「暫定対策として有効、根治ではない」（条件付き承認）。折り返し例外は「例外ルールの構造化が必要」。話者ラベルのゲート免除は「中核機能を優先する判断は妥当」。用語辞書の拡充も所見あり。
- Vision方針への判定: 暫定運用として承認、最終仕様としては保留。原因切り分け試験の推奨と、最終代替案として「OCR専用ワーカープロセス化」の提示。
- 残課題は P0（受入試験前に解決または安全性を証明）／P1（正式リリースまで）／P2（受入試験で判定）／P3（運用並行）に再整理された。個別提案: 話者名のセッション間統一、読むモードの残留・再表示、字幕行の重複表示。
- 受入試験: チェックリスト46項目を提示（ログ判定・実機判定の内訳つき）。長時間安定性の受入基準として耐久試験 30分→2時間→4時間を提案。
- 次回レビュー: 最新ソースコードと耐久試験ログを照合し、Phase 5A〜5E の実装・達成状況を検証する形を提案。

## 2026-11-28（土）18:19〜18:24 キャプチャ喪失・アプリクラッシュ・バンドル改名

- 18:19:37〜18:19:47、セッション D45B0D6F（17:32:05開始、約47分無ストール＝本系列最長）が字幕OCRストール2回で vision_wedged 自己再起動。後継 E6EE86AF は字幕を1件表示した後、18:20:03から映像フレームが停止し、capture_restart を3回試して 18:20:21 に capture_restart_exhausted（アラート表示）。引き継ぎ直後のキャプチャセッション喪失で、原因は未特定（前任プロセスの exit が後継のキャプチャ開始3秒後だった点が候補）。
- 18:21:58、E6EE86AF のプロセスが EXC_BAD_ACCESS でクラッシュ（本日8件目の .ips: GTAOverlay-2026-11-28-182158.ips）。署名は従来のグループB（_NSExitFullScreenTransitionController の _doFailedToExitFullScreen → 死んだオブジェクトへの objc_msgSend）と同一。ただし今回は再起動引き継ぎ中ではなく、キャプチャ失敗アラートへの対処前後に発生した点が新しい。フルスクリーン遷移の発生元は未特定。
- 対応（18:23ビルド）: ①アプリバンドルを GTAOverlay.app から **FreeCapture.app** に改名（build-app.sh の app_root 変更。実行ファイル名とバンドルID local.gtaoverlay.phasea は不変のため TCC 許可・自己再起動〈Bundle.main.executableURL 参照〉に影響なし）。Dock のツールチップが GTAOverlay と表示される問題（CFBundleName は FreeCapture だが Dock はバンドル名を表示）への対処。②ビルド成果物を ~/Applications/FreeCapture.app にも配置し lsregister で登録（Launchpad に表示されるように）。③few-shot 25〜27組目（On it.／help me up／get me up → 引き上げてくれ）を反映。テスト9/9・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 7B766186 が 18:23:36 に開始し、キャプチャ正常（OCRフレーム連続・ストール0）を確認。

## 2026-11-28（土）18:55 配置・断片化・固有名詞の修正ビルド

- ユーザー写真（18:42、チュートリアル表示）: 指示文が断片ごとに訳され（「R1へ」「ヘルメットを……から……」）、チップが原文の1行目に被っていた。原因2点: ①ReadingOverlay の配置で、画面端からはみ出した候補を内側へ寄せた先が自分の原文の上でも、重なりチェックが自分のブロックを対象外にしていた。②プロンプト箱の行がブロック分割されたまま翻訳されていた。
- 対応: ①ReadingOverlay: 自分のブロックも障害物に含める（寄せ配置で自分の文に被るケースだけが落ちる）。②ScreenOCR.mergeSentenceBlocks を新設し、読む／自動／指示の全スキャン経路に適用: 縦に詰まり（gap ≤ 0.02）・同じカラム・上が文末記号で終わらず・文が続く（下が小文字始まり、または上が5語以上の断片）ブロック同士を結合してから訳す。大文字ラベルと短い行は結合しない（メニュー行の分離を維持）。
- ユーザー写真（18:53、Donnie の携帯）: 「Kingfishers」（集団名）が「カワセミ」と鳥に訳された（別のチップでは「キング・フィッシャーズ」と正しく出ていた）。用語集396件に該当なし。few-shot に2組追加（Kingfishers／king fishers → キングフィッシャーズ）。ついでに同写真の「Whatever you say, Donnie.」→「どういたしまして」の誤りにも1組追加（計30組）。
- テスト9/9・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 54F9C401 が 18:55:08 に開始、キャプチャ正常。~/Applications のコピーも更新済み。効果判定はユーザーの目視待ち（次のチュートリアル表示と Donnie の携帯シーン）。

## 2026-11-28（土）19:05 残作業1: 指示チップへの字幕行混入（反映済み・目視待ち）

- 原因（ログで確定）: 09:41:23（UTC）の2行字幕「Locals: Yeah I need police over here, / I got a runaway crackhead on the loose.」で、全画面OCRが2行目だけを別ブロックにした。2行目にはコロンが無いので下部帯の `!contains(":")` を通り、字幕全体との語の Jaccard は 8/14≈0.57 で promptMatches のしきい値0.6を下回り、除外されなかった。上部帯には字幕除外そのものが無かった。
- 対応（main.swift）: 直近12秒に検出した字幕の行を recentSubtitleLines に保持し、matchesSubtitleLines（ブロックの各行について、語の60%以上が同じ1行の字幕に含まれるか。2語以下は全語一致。Jaccard ではなく包含率）で判定する。①候補選定時に上部帯・下部帯の両方から除外 ②翻訳完了後の表示直前にも再判定（スキャンが字幕検出より先に字幕を読む競合への対応）。どちらも instruction_subtitle_excluded（stage: candidate／display）を記録する。
- 過去ログでの再生検証: 全セッションで表示された指示チップ46件のうち34件が除外対象となり、全件が会話のセリフだった。残る12件は目的文（Drive to the man's house 等）とOCRゴミで、実際の指示を誤って除外する例は無かった。
- ビルド: TEST_EXIT=0（9/9）・BUILD_EXIT=0・VERIFY_EXIT=0。~/Applications のコピーも更新済み。
- 再起動で判明した事項（19:04〜19:06）: このセッションのシェルや `open` から起動すると、カメラ許可の帰属先が VS Code にならず video_auth=0（未決定）となり、キャプチャが始まらないままクラッシュした（.ips 190526／190557、2件とも EXC_BAD_ACCESS、メインのランループで autorelease pool の過剰解放＝本日の13:26〜15:04 と同じ系統）。以前のセッションは responsibleProc=Code（VS Code のターミナルから起動）で許可を得ていた。FreeCapture 自体にはカメラ・マイクの許可が付いていない。許可なし経路で同系統クラッシュが再現する点は残作業6の手がかりとして記録する。
- 翻訳サーバー: 11/27 22:22 起動の llama-server（PID 52645、alias plamo-3-translate）が孤児としてポート18082を保持しており、新プロセスの自前起動は bind 失敗になる。身元確認は alias 一致で通るため動作上は既存サーバーを使う。

## 2026-11-28（土）19:2x 残作業2: 字幕のOCRゴミフィルタ＋マップ画面の訳（コード適用・テスト済み、再起動待ち）

### 字幕のOCRゴミフィルタ（新規 SubtitleNoiseFilter.swift）
本日の全セッションの検出727件から、字幕として翻訳に回ったゴミを分類し、文字列の個別指定ではなく一般則で落とす。話者ラベル行は一切対象にしない。
- 行単位（既存の isUIFragmentLine に OR で追加）:
  - 英字と数字の混在語が過半: HUDコード・看板の誤読（J26,1B7／HK 7. 78K／* 600DTIME STATE.／HP6, 13S など12件）。
  - あり得ない大文字配置の語が過半（小文字の直後の大文字、または先頭2大文字＋小文字）: ロゴ文字の誤読（CheFt／GRand／PRand／ReDI／lICLES）。
  - 大文字率0.8以上・英字6文字以上で「!」「?」が無い行: 句点付きの看板（GOODTIME STATE 4.／IOUSEHOLD ORDER.／NERSTERER.. など）。旧ルールは句読点があるだけで素通りしていた。
- ブロック単位（行フィルタの後）:
  - 話者行の無いブロックで、全行が句読点なしの1語: タイトルロゴ（grand / Cheft / auto）、単独断片（antrax／De／qp-games）。
  - 最初の話者行より上にある、句読点なしの1〜2語の行: 場面の文字の混入（marračho／rainé／Malc／Tomriete laenna）。話者行より下の1語は折り返しの続き（descent／achieve）なので残す。
- 再生検証（Python で同じ規則を全727件へ）: 落ちるのは上記のゴミだけで、話者行・句読点付きのセリフの誤除外は0件。単体テスト3件を追加（swift test 12/12）。
- 対象外のまま: 「Typing...」（携帯UI、句読点つき）、重複表示（残作業3）。

### マップ画面（監督指示 19:10）
- 「SET DESTINATION」は辞典に「目的地を設定」があるのに自由訳（運命を刻め）になっていた。辞典照合は行の完全一致のみで、ボタン記号（X／R3 等）が行に付くと外れる構造。照合を「完全一致→両端のボタン記号・記号だけの語を除いて再照合」に変更（lookupReadingTerm）。実際のOCR文字列はログに無く未確認のため、読むモードの各ブロックの原文と訳を reading_block_translated として記録するようにした（次回から原因を追える）。
- EXIT は「閉じる」に統一（組込み辞典・reading-terms.json・few-shot。reading-terms.json は reading-terms.json.bak-20261128-1915 に退避してから変更）。
- few-shot 30組→33組: SET DESTINATION→目的地を設定、QUICK PICKS MINI MART→クイックピックス・ミニマート、Neighborhood bodega…→スナック、飲み物、タバコを売る近所のボデガ。
- FEATURES（見出し）は正訳の指定が無いため未対応。カード寄せの配置は後続の配置課題として切り分け。

### 反映（2026-11-28（土）19:30）
- TEST_EXIT=0（12/12）・BUILD_EXIT=0・VERIFY_EXIT=0。~/Applications/FreeCapture.app を更新し、`open -n ~/Applications/FreeCapture.app --args --capture`（LaunchServices 経由、アプリ自身が責任プロセス）で起動。カメラ許可はユーザーが設定し直した後のため、このセッションからの起動でも video_auth=3／audio_auth=3 だった。
- 新セッション F01951DD（PID 45393、19:30:53開始）: 1920×1080 settle（restart:false）・input_ready・audio_ready、起動23秒で ocr_frame 82件、読むモード自動表示3回、エラー・新規クラッシュなし。新設の reading_block_translated が記録されることを確認した。
- 起動直後のメニュー画面で得た新しい所見: アイコンがOCRで文字化して見出しの前に付く（「m Game」「di Settings」「3 Help」）。訳にもそのまま残る（「mゲーム」「di 設定」）。ボタンマーク除去は記号・既知ボタン名だけを対象にしているため、この1〜2文字の英字は外れない。次弾の候補として記録する。
- 字幕フィルタと指示チップの除外は、ゲーム内で会話・看板が出た時点でユーザーの目視判定待ち。

## 2026-11-28（土）19:42 残作業3: 字幕の重複表示（反映済み・目視待ち）

- 実地（監督報告）: 19:38:58 の「Cal: Yeah, me too. It sucks that we're not famous.」が約3秒で6回再表示（id 110〜115）、同じ検出にゴミ行「YOU FLUSH WE ARE unBuckLED」の訳（「お前が嘘つけ、俺たちはアンバックLEDだ」）が混入（id 111）。
- 原因（ログで確定）: 字幕の上に映る看板文字（DAMYWAYS／YOU FLUSH WE ARE UNBUCKLED／HONK 等）のOCR結果がフレームごとに揺れる。変化検出（SubtitleChangeDetector）はゴミ除去「前」の全文を比べていたため、セリフが同じでも揺れのたびに新しい字幕と判定され、除去後の同じセリフが翻訳・表示し直されていた。セリフ自体の翻訳・表示は毎回正常（遅延144〜396ms）。
- 対応: ①ゴミ除去（行ルール＋ストレイ行）を変化検出の「前」に移した（stripSubtitleNoise を onResult で適用し、検出器には除去後の本文だけを渡す。収集モードは日本語なので素通し）。全行ゴミのフレームは ui_fragment_discarded を5秒に1回だけ記録。②看板行の補強: 3語以上で6割以上が全大文字の語なら看板（大文字の文字率0.8未満の「YOU FLUSH WE ARE unBuckLED」は77%で旧規則をすり抜けた）。当日の全OCR行への再生で、新たに落ちるのはこの看板の3変種だけ。③FEATURES→「特徴」を組込み辞典と reading-terms.json に追加（ユーザー決定 19:36）。
- 再生検証（DetectionReplayTests、実際の検出器コードに記録済みの ocr_frame を流す。GTA_REPLAY_LOG 指定時のみ実行）:
  - F01951DD（今回の現場）: 検出 138→73、同一字幕の連続再検出 58→0。
  - 7B766186: 183→176、連続再検出 5→0。D45B0D6F: 213→211。
  - 消えた検出をあいまい照合で突き合わせた結果、本当に失われたのは「MY * LEO!」「(US) a」の画面文字2件だけで、セリフの欠落は0件。
- ビルド: TEST_EXIT=0（14件、うち再生テスト1件はスキップ）・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 12EB9204（PID 49604、19:42:22開始）: video_auth=3／audio_auth=3、1920×1080 settle、input_ready、OCR・読むモード稼働、新規クラッシュなし。

## 2026-11-28（土）19:52 読むモード: 吹き出しを1つの文として訳す（監督ノート1949、反映済み・目視待ち）

- 原因（コードで確定）: translateReadingBlock は辞典・トークン行以外の行を改行のまま1回で翻訳に渡していた。モデルは改行を写して行ごとに訳し、行数が合わなければ1行ずつ訳し直す経路に落ちるため、行をまたぐ句が壊れていた。
- 対応（main.swift）: 翻訳の単位を「行」から「ユニット」に変更。連続する地の文の行は空白でつないで1つの文字列にし、1回で訳す（ハイフン折り返しは詰める）。次の場合はユニットを切る: 辞典・トークン行、短い Title Case のラベル行（isStandaloneLabel、3語以下・句読点なし）、前の行が文末記号（. ! ? …）で終わるとき（チャット一覧で次の送信者行が前のメッセージに付く例「Cool, see you then.」+「Lucia (Yolanda…」への対応）。訳文は1本の文字列で返し、折り返しはチップ側（word wrapping）が行う。指示チップも同じ関数を通るので同様に効く。
- 実機サーバーでの比較（ReadingJoinLiveTests、GTA_PLAMO_LIVE=1 のときだけ実行）: 19:48:07 の吹き出し7行を
  - 従来どおり改行つきで渡す →「よし。金が入ってるな。/ 後ろの方。持っていけるぞ。/ 手間をかけたな。それにお前は。/ 店に行くか…… / 気分転換に何か。/ 警官どもの服が…… / お前に構うなよ。」（監督ノートの症状を再現）
  - 結合して渡す →「よし。奥に金があるぞ。面倒なら持ってけ。あと、警官に囲まれないように店かどこかに寄って着替えておけよ。」（1本の流れる訳文。「for your trouble」→「面倒なら」は語義のずれとして残る）
- 過去ログの複数行ブロックへのユニット分割の試算: 説明文・チュートリアル文は1ユニットに、看板・メニュー（大文字行）は従来どおり行ごとに分かれた。残る弱点: 「Cal's fishing spots / Locating...」のような、文末記号の無いラベルと状態表示は結合される。
- 未対応（別課題）: 部分状態の吹き出し（19:47:54 の lines=3、「…」で切れた状態）を先に訳してしまう件は、残作業3／5の再表示の課題と合わせて扱う。また店名「QUICK PICKS MINI MART」が崩れたのは、全大文字行が isTokenLine で1語ずつ訳される経路のためとみられる（few-shot は1語ずつの経路には効かない）。次弾の候補。
- ビルド: TEST_EXIT=0（15件、うち環境変数指定時のみの2件はスキップ）・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 4EA4465D（PID 52531、19:52:11開始）: video_auth=3／audio_auth=3、1920×1080 settle、input_ready、新規クラッシュなし。

## 2026-11-28（土）21:22 誤訳バッチのコード側対策 C1〜C5（反映済み・目視待ち）
辞書・few-shot の追加は本人確認待ち（候補一覧 docs/dictionary-candidates-2026-11-28-2120.md、A=読む辞書27件、B=few-shot 16組、未適用）。以下は辞書・few-shot を増やさないコード側の対策。
- C1（main.swift cleanReadingLine）: 読むモードで翻訳モデルに渡す前に、行の両端のボタン記号（O／X／×／R3／L1 等、記号だけの語）を外す。「BUY X BACK O」の「お前」化、「REMOVE DESTINATION O」など。辞書照合は「元の行→整えた行」の順（「2d view r3」のような項目を壊さないため）。
- C2（同）: 1〜2語の Title Case の名前の前に付いたアイコン化け（1文字、記号入り、小文字・大小混在の2文字、数字＋小文字。例「3 Help」「Ni Settings」「#I Map」「[6] Photo Studio」「m Game」）を外す。全大文字の行（「3 AXLES」「5 O'CLOCK SHADOW」）、略語（DJ／TV）、年式（'84）、スペイン語の冠詞（La 等）は外さない。過去ログの読む行で再生し、誤って外す例を潰してから入れた。
- C3（PlamoTranslator.containsForeignScript）: 訳文にラテン文字・かな・漢字・全角以外の文字（アラビア文字等）があれば、その訳を不採用にして再試行・修復経路へ回す。過去ログで該当は「5時ظواهر」1件のみ。
- C4（isSpuriousProfanity）: 3語以下で罵倒語を含まない原文の訳が罵倒語だけ（クソッ 等）なら、訳の代わりに原文を出し reading_profanity_suppressed を記録。過去ログで該当6件（THIEVES／CHUCKO／gurt／StOLLO／CEAN／FLET）、誤該当なし。
- C5（SubtitleNoiseFilter.isDanglingFragment）: 字幕で、句読点なしの2語が the／a／an／of／and／with／for／my／your で終わる断片を落とす（Make the／Hake the／Helen the／lake the／Hako the の6件）。on／in／at／to は「Come on」「Hold on」を守るため対象外。
- テスト: ReadingCleanupTests 4件を追加、swift test 20件（環境変数指定時のみの2件はスキップ）合格。
- 反映: 新セッション BEAA06FD（21:22:54開始、video_auth=3、字幕・全画面ワーカー稼働）。直前の 431B106D（20:55〜21:22、約27分）はワーカー交換・ストール・自己再起動・クラッシュ 0件。
- 未着手: C6（「In Spanish:」を台詞の前置きとして扱う）、C7（字幕へのメニュー説明文の混入の遮断）。

## 2026-11-28（土）21:44 承認済み辞書・few-shot の適用、C6、C7（計測段階）（反映済み・目視待ち）
- 本人承認（21:41）: docs/dictionary-candidates-2026-11-28-2120.md の A・B を案のとおり適用。変更は B8「本物のストッピングパワーがある。」と A26 THIEVES「シーヴズ」、★の残りは第一案（LONGARMS→長物、SELF DEFENSE→護身用、IN HAND→手持ち、5 O'CLOCK SHADOW→無精ひげ、B7 案どおり、Secret Stash→秘密の隠し場所！）。
  - 読む辞書 reading-terms.json: 178→205件（27件追加、既存キーとの衝突なし。変更前を reading-terms.json.bak-20261128-2142 に退避）。
  - few-shot（PlamoTranslator.swift）: 33→49組（B1〜B16）。
- C6「In Spanish:」: 実ログでは「地元の連中：スペイン語で：運転がクソだな！」とコロンが二重になり、「スペイン語で」が話者名のように読める形だった。訳文の「スペイン語で：」を前置き「（スペイン語）」に置き換え（normalizeSpanishCue）、行頭の「In Spanish:」は話者名の統一対象から外した。
- C7（字幕へのメニュー文の混入）: 20:44:53 の実例は、武器メニューの警告文「Equipping this weapon will permanently discard…」が Andrew の2行字幕の**間**に並べられて訳に混ざったもの。文字列だけでは安全に見分けられないため、まず字幕OCRの各行の位置と大きさ（中心x・中心y・幅・高さ）を記録するようにした（OCRResult.lineBoxes、ワーカー経由も含む。ocr_frame の boxes は2行以上のときだけ記録）。実データが集まったら、字幕行と高さや中心位置が違う行を落とす規則を決める。
- テスト: 21件（環境変数指定時のみの2件はスキップ）合格。TEST_EXIT=0・BUILD_EXIT=0・VERIFY_EXIT=0。新セッション 6E29C2B4（21:44:51開始、video_auth=3、両ワーカー稼働）。

## 2026-11-28（土）21:52 配置 P1・P2、ネームド女性話者の性別対応（反映済み・目視待ち）
- P1 位置の記憶（ReadingOverlay.swift）: チップを置いた位置を「原文＋量子化した中心」ごとに映像座標で覚え、同じ原文・同じ訳のチップは前回の位置が空いていればそこへ置く。塞がっていたときだけ候補を探し直す。60秒使われない位置は忘れる。根拠は docs/placement-research-2026-11-28.md（動的ラベリングの「ちらつかない・飛ばない」）。
- P2 段落は原文の真下を優先: 2行以上のブロック、または5語以上で文末記号で終わるブロックは、候補の順を「下→右→左→上」にする（短いメニュー行は従来の「右→左→下→上」）。19:10 の本人指摘（説明文のチップがカードから離れて右に浮く）への対応。
- P3・P4 は効果を見てから（本人判断）。
- 話者の性別（監督ノート2148、本人指示で「公式資料から作ってそのまま適用」）:
  - 一覧（Rockstar 公式 GTA VI サイト「People & Places」rockstargames.com/VI/only-in-leonida、2026-11-28 に確認）: Lucia Caminos（"taught her to fight"）、Bae-Luxe と Roxy（Real Dimez、"girls with the savvy"）、Lori（Brian の "third wife"）。話者ラベル Lucia／Lucia Caminos→ルシア、Bae-Luxe→ベイラックス、Roxy→ロキシー、Lori→ローリ。
  - 公式資料に無いため**未適用**: Mandy（ログで33行、「俺」になる例あり）、Shirley（26行）。採否は本人の判断待ち。野良NPCは対象外（本人決定）。
  - 仕組み（PlamoTranslator.speakerGenderExamples）: 字幕の話者ラベルが一覧に一致したら、その同じラベルでの女性の話し方の例を2組、依頼の直前に足す（出力の後処理による置換はしない）。口調は日本語版コーパスでのルシアの台詞の傾向（一人称「私」、〜よ／〜の／〜でしょ）に合わせた。例文はこのために書いたもので、コーパスの文はリポジトリに入れていない。
  - 実機サーバーでの比較: 「I'm done with that life.」→ ルシア「あの生活はもう終わりよ。」／運転手「もう御免だ。」、「My dad taught me how to fight.」→ ルシア「お父さんに戦い方を教わったの。」／運転手「親父に喧嘩の仕方を教わったんだ。」、「Are you coming with me or not?」→ ルシア「一緒に来るの？来ないの？」／運転手「一緒に来るのか、来ないのか？」。
  - 注意: 比較中の1件が HTTP 500 になった（アプリの翻訳と同時に要求したため。単独で再送すると成功）。few-shot 49組でプロンプトだけで約1,300トークン（女性の例を足すと約1,370）、翻訳サーバーの文脈は2,048トークン。長い段落でも1,369トークンで収まったが、few-shot をこれ以上大きく増やすと上限に当たる。
- テスト23件（環境変数指定時のみの3件はスキップ）合格。新セッション 016EC6ED（21:52:25開始、video_auth=3、両ワーカー稼働）。

## 2026-11-28（土）22:30 監督ノート2215・2223 の適用、0.53秒の原因（反映済み・目視待ち）

### 0.53秒（2本同時の書き込み失敗）の原因と修正
- 原因（再現テストで確定）: ワーカー交換時の killLocked が、受信側のパイプを**番号で直接 close()** していた。その番号はまだ Pipe の FileHandle が持っており、古い Process／Pipe が解放されるときに**同じ番号がもう一度閉じられる**。その時点で番号はもう一方のスロットの新しいパイプに再利用されており、そのワーカーは標準入力が閉じられて終了（exit 0）していた。ホットスタンバイの「凍結→切替→もう一方を強制終了」の順序をそのまま再現する testPoolSurvivesFreezeThenKillOfTheOther で、修正前は1フレーム失敗・最悪2,075ms。
- 修正: パイプは FileHandle 経由でだけ閉じる。あわせて、テスト中に `waitUntilExit()` が SIGKILL 後に戻らず止まる事象が出たため、2秒上限の待ちに置き換えた。期限切れの書き込みは write_timeout と記録する（poll の丸めで write_failed と誤記していた）。
- 修正後: POOL_SEQ 失敗0・最悪101ms、凍結時の切替 433ms、別ワーカーへの影響の再現テスト3種も失敗0。

### 辞書（監督判定、reading-terms.json 205→222件、変更前を reading-terms.json.bak-20261128-2225 に退避）
- 2215: BINOCULARS→双眼鏡、Surfside Dr→サーフサイド通り、SPARE→スペア、HVY→HVY、HARPOON→ハープーン、REMOVE→取り除く。
- 2223: FOCUS→フォーカス、THROW→投げる、LOOK ACCELERATION→視点移動の加速、INVERTED CONTROLS→反転操作、HORIZONTAL LOOK SENSITIVITY→横方向視点感度、CONTROL SCHEME→操作方法、DONNIE'S TRAILER→ドニーのトレーラー、SHOELESS KEYS→シューレス・キーズ、MARKED BILLS→マーク付き紙幣、VERY LOW→非常に低。
- **注意**: 2215 は「辞書に『フォトスタジオ』があるのに末尾の記号で一致しなかった」としていたが、実際には辞書に photo studio は無かった（「[•] Photo Studio」は翻訳モデルの訳、「PHOTO STUDIO」は全大文字の語ごと訳で「写真 スタジオ」になっていた）。2215 の意図どおり photo studio→フォトスタジオ を追加した（222件目）。末尾の記号は C1 で既に外している。

### コード側
- ボタン行（translateButtonRow）: 「PHOTO STUDIO • SELECT X BACK」のように、全大文字の語句がボタン記号・区切り記号で区切られた行は、語句ごとに辞書で置き換え、記号は残す（例「SELECT X BACK」→「選択 X 戻る」）。一つでも辞書に無い語句があれば従来の経路。
- アイコン化け: 「I」「II」「l」「|」が既知のメニュー語（辞書にある語）の前に付いた場合は外す（「I Settings」「II Map」）。「I Love You」のような文は外さない。
- 読むモードのOCRゴミ（isReadingNoise）: 数字の語を含み1〜2文字の英字で終わる4語以下の行（「12 scored P」「$1,153 sag SO」）と、辞書に無く英単語でもない10文字以上の全大文字1語（「VONEENGINEERE」、macOS のスペルチェッカーで判定）は訳さない。
- 字幕の孤立ラベル: 話者なし・句読点なしの2〜3語で大文字始まりの1行だけのブロックは落とす（「Gambit bay」＝地図カード見出しの字幕混入。C7 の位置データは2行以上でしか記録しておらず、このケースはカバーしていなかった）。全ログで該当は Gambit bay と既に C5 で落としている断片だけ。代償として、句読点の無い「Come on」が単独で出た場合も落ちる（全ログで実例なし）。
- 読むモードの自動消去: 21:54 回の vision_stalled 64件は、実装側が字幕ワーカーを意図的に凍結した試験（21:55）の時間帯のもの。ストール中・15秒TTL経過時とも、**画面が最後の確認時から変わっていなければ表示を残す**ように変更（変わっていれば screen_changed_during_stall／TTL で消す）。
- 保留3件（tight booty／KEY LENTO／buy Jimmy a drink）: 手元のログに該当する行が見つからず、文脈を確認できなかった。見送り。「Vetman bay」は記録のみ（OCR 側の誤読）。
- テスト31件（環境変数指定時のみの3件はスキップ）合格。新セッション C2C46433（22:30:09開始、video_auth=3、字幕ワーカー2本＋全画面ワーカー稼働）。字幕らしさの指標（textiness）を ocr_frame に記録し始めた（間引き改良版の較正用。録画は削除済みのため実プレイのデータで較正する）。

## 2026-11-28（土）22:42 監督ノート2231、間引き改良版、計測（反映済み・目視待ち）

### 2231
- 辞書（監督判定）10件を追加（reading-terms.json 222→232件、変更前を reading-terms.json.bak-20261128-2240 に退避）: SEARCH FOR THE SKUNK APE→スカンク・エイプを探せ、SEARCH THE DIVE SITES→ダイブサイトを探せ、POINTS OF INTEREST→見どころ、HAVE YOU SEEN→見かけませんでしたか、ARRAS BULLHEAD→アラス・ブルヘッド、LONGARM→ロングアーム（既存の LONGARMS→長物 とは別項目）、EXPLORATION→探索、UNSAVED EYEWEAR→未保存のアイウェア、JUVENILE AMERICAN CROCODILE→アメリカワニの幼体、ADOLESCENT AMERICAN CROCODILE→アメリカワニの若齢個体。
- 読むブロックの途中切れ: 13:25:01 の実例では、続き「for information about…」が別ブロックになり、読み順で間に「MARIANA COUNTY」が挟まっていた。結合は読み順で隣り合うブロックだけだったため。mergeSentenceBlocks に第2段を追加: 文末記号で終わらないブロックの真下（隙間0.06以内、横の重なりが狭い方の半分以上）に小文字始まりのブロックがあれば、隣り合っていなくても結合する。テストを追加。
- 指示チップへの地図ラベル混入（「Pawn a Collectible Card / Leonida Straits」）: 候補ブロックに文の行がある場合、2〜3語の Title Case のラベル行（isStandaloneLabel）を候補から外す。
- 記録のみ: 話者名のOCR化け（BKirk、ペルican）、スカンクエイプのチラシ全文のOCR崩れ。

### 間引き改良版（2158 の第2版）
- 字幕らしさの指標 textiness（字幕の行が来る帯＝画面の上から80〜95%、横の中央60%で、2px間隔の輝度差が90を超える段差の数）を作り、実プレイで較正（セッション C2C46433、22:30〜22:35、字幕の台詞は出なかった）: 文字ありのフレーム（52、画面上のUI文字）は最小13・中央値27、文字なし（809）は中央値3・p90 15。間引き中の起こし条件を「字幕帯の変化」から「textiness 10以上、または前回OCRから8以上の上昇」に変更。1秒に1回の下限は維持。
- CPU（アプリ＋全ワーカー、60秒）: 旧規則 28.3%（22:36、ほぼ静止した場面で OCR は既に毎秒1回）→ 新規則 28.2%（22:39、場面が変わり textiness の中央値20、OCR 毎秒2.7回）。**どちらも差なし**。
- 内訳から分かったこと: アプリ本体（キャプチャ・プレビュー・録画の経路）は OCR と関係なく 12〜15%。OCR 関連は字幕ワーカー計 7〜15%＋全画面ワーカー 4〜9% で、字幕の無い時間に OCR を止め切っても下がるのは最大 10〜20 ポイント。
- しきい値10は、文字の無い場面でも textiness が20前後になる場面（22:39）があり低すぎた。台詞の字幕が出る場面のデータ（話者付きの行の textiness）が取れたら、しきい値を上げる。再開直後の1行目の遅延は、台詞の場面がまだ無く未計測。
- 新セッション（22:42:06開始）。テスト32件（環境変数指定時のみの3件はスキップ）合格。

## 2026-11-28（土）22:47 監督ノート2241（反映済み・目視待ち）
- 辞書（監督判定）9件（reading-terms.json 232→241件、変更前を reading-terms.json.bak-20261128-2250 に退避）: ARRAS FLASHER→アラス・フラッシャー、SWAMP BAIT AKULUS→スワンプ・ベイト・アクルス、HEAVY REVOLVER→ヘビー・リボルバー、SCORPIO AKULUS→スコーピオ・アクルス、EXAMINE→調べる、PICK UP→拾う、MUSCLE→マッスル、REMOVE MARKER→マーカーを削除、FLASHER FLARE GUN→フラッシャー・フレアガン。
- 金額行: 「$1,153 b」は 22:30 に入れたゴミ判定（数字の語＋末尾1〜2文字）に丸ごと引っかかって消え、残った「$3,024」だけが翻訳モデルで「3,024ドル」になっていた。金額の後ろの切れ端だけを外して金額は残し（「$1,153」）、金額だけの行は翻訳に回さない（原文のまま＝チップを出さない）ようにした。
- 同一マップ画面の再表示: C2C46433 の流れは「表示 → 次の自動チェックで0ブロック → その1回で消去 → 次のチェックで同じ画面を再翻訳・再表示」の繰り返しだった。空の判定が2回続いたときだけ消すように変更（autoReadEmptyStreak）。
- 指示チップへの地図ラベル（Pelican Valley、Cottonmouth Lake）: 下部帯の「ネームカード」判定（2〜4語の Title Case）と同じ形で通っていた。ネームカードは「直近15秒に字幕の検出があり、メニュー画面でないとき」だけ候補にする（ネームカードは登場人物の紹介で台詞と一緒に出る）。
- 記録のみ: 地名のOCR化け（Palican Valaw など）、「RECENTER (L3」等のボタン記号化け。
- テスト33件（環境変数指定時のみの3件はスキップ）合格。新セッション（22:47:07開始）。

## 2026-11-28（土）23:06 監督ノート2259（反映済み・目視待ち）
- 辞書（監督判定）5件＋表記揺れ1件（reading-terms.json 241→247件、変更前を reading-terms.json.bak-20261128-2300 に退避）: SOULEY KANTÉ→ソウレイ・カンテ（アクセントなしの SOULEY KANTE も同じ訳で追加）、PUT AWAY→しまう（「PUT AWAY O」は末尾のボタン記号を外して一致）、GULLET MARSH→ガレット・マーシュ、HAMLET THRIFT→ハムレット・スリフト、5 NOTIFICATIONS→通知 5件。
- 1. 訳文の一部に入った罵倒語: 4語以下で原文に罵倒語が無い行は、訳文中の罵倒語（クソッ等）を後ろの記号ごと取り除く（scrubEmbeddedProfanity。「ソウルイー クソッ！」→「ソウルイー」）。取り除くと空になる場合は従来の全体判定（原文を出す）。
- 2. 同一内容の再表示: 画面の指紋はブロックの位置も含むため、選択中の項目や数字が少し動くポーズメニューが毎回「別の画面」と判定され、約4秒ごとに再翻訳・再表示されていた。自動読むの判定の前に、読める文字列の集合（3文字以上、金額だけの行は除く）を表示中のものと比べ、85%以上重なれば再翻訳・再表示せず確認時刻だけを更新する。
- 3. ラベルの「！」: 4語以下で原文に「!」の無い行は、訳文末尾の「！」「!」を落とす（tidyLabelTranslation。語ごと訳の経路にも適用）。
- 4. 「ADD MARKER C」の空訳: 末尾の「C」はボタン記号の誤読で、ボタン名として外されず辞書に一致しないまま翻訳モデルに渡り、空の訳が返っていた。辞書照合で、末尾の1文字の語を除いた形でも引くようにした（空の訳は表示しない）。
- 5. 末尾のゴミ文字: 5語以上の文の末尾の孤立した1文字（a／I 以外）を外す。
- テスト34件（環境変数指定時のみの3件はスキップ）合格。新セッション（23:06:07開始）。

## 2026-11-28（土）23:2x 間引きのしきい値再較正、C7 の規則化、読む表示の残留、監督ノート2317（23:24:40 反映済み・目視待ち）
23:20 から監督主導の録画（字幕焼き込みでの目視確認）が進行中のため、アプリの再起動を伴う反映は録画終了後にまとめて行う。

### 間引き（2158）のしきい値
- 台詞の出た場面のデータで再較正（5セッション、話者付きの行のフレーム464、文字なしのフレーム4,867）: 話者付きの行の textiness は21〜343（中央値134）。しきい値と取りこぼし／誤起こしは、10: 0%／33.2%、15: 0%／17.2%、20: 0%／10.3%、25: 0.2%／7.2%。**20 に変更**（取りこぼし0のまま誤起こしを約3分の1に）。上昇による起こしは8→15。

### C7（字幕へのメニュー文の混入）
- 記録した行の位置（2行以上のフレーム130）から: 話者付きの行254本は、画面の横中央からのずれが**最大0.008**。ずれが0.03を超える行はすべて台詞以外（MODS、RANGE、地図ラベル「Key Lento」＝2215 で保留した「KEY LENTO→鍵」の出所、看板の「…NO LUNATICS」、名札「Laval 214」、「• BOTTLE」など）。
- SubtitleOCR（アプリ内・ワーカー共通）で、中央から0.025を超えてずれた行を字幕OCRの段階で落とす。20:44 の武器メニュー警告文の混入が中央寄せだったかは、当時の位置データが無いため未確認。

### 読む表示の残留
- 17646B83（23:10:48〜23:19:25）: メニューではない会話の場面（店のシーン）で、画面内の文字（看板など6〜7ブロック、約75文字）が台詞の合間（4秒超）ごとに自動で読まれ、9分間で84回再表示されていた。文字が少しずつ違うため、2259 の85%一致スキップにも掛からなかった。
- 対策: ①字幕（台詞）を検出したら、メニュー画面でない限り自動読むの表示を消す（reason: dialogue_started）。②自動読むは、メニュー画面でない限り最後の台詞から10秒（従来4秒）経つまで行わない。電話などメニュー扱いの画面は従来どおり読める。

### 監督ノート2317
- 辞書（reading-terms.json 247→250件、変更前を reading-terms.json.bak-20261128-2325 に退避）: 401K→401K、EMPEÑO→質屋、看板の表記どおり CASA DE EMPEÑO→質屋 も追加。
  - 注意: 「401K, medical, the works!」は**字幕**（台詞）での誤訳で、読む辞書は字幕には効かない。字幕側で直すには few-shot（例文）の追加が要る。例文はすでに約1,300トークンで翻訳サーバーの文脈2,048の大半を使っているため、追加は監督判断を仰ぎたい。
- 1. 読むモードの罵倒語: 「PROR HONDAYS TO SURDAS」は全大文字の語ごと訳の経路で、1語（SURDAS）の訳が罵倒語だけになったもの。この経路では、1語の訳が罵倒語だけなら原文の語を残すようにした（2259 の除去は語ごと訳にもかかっていたが、語全体が罵倒語の場合は除去すると空になるため残っていた）。
- 2. 電話番号の末尾のゴミ: 数字を含む語の末尾に付いた非ASCIIの文字を外す（「305-555-0156îŚ」→「305-555-0156」）。
- 3. 空訳「WAiNK IT」: 読むモードのチップは空の訳を表示しない（ReadingOverlay.show で除外）。reading_block_translated の記録に空が残るのは記録だけ。
- 4. 「#I Map m Game」: アイコン化けの語が2つ以上挟まった短い Title Case の名前の並びは、ラベルごとに「Map / Game」と分けてから訳す。
- 5. quality_note polite_form: 訳文に「です／ます」が入った行を品質監査用に記録するだけの印で、表示は変えない。対象の「お願いします！」は、命乞いの場面の「Please!」として不自然ではなく、対応不要と判断。
- テスト35件（環境変数指定時のみの3件はスキップ）合格（アプリ本体のビルドは録画終了後）。
- 反映: 録画（23:20:09〜23:23:16、184.7秒、recording_verified 正常）の終了後に再起動。テスト35件（環境変数指定時のみの3件はスキップ）合格、新セッション（23:24:40開始）。

## 2026-11-29（日）00:03 監督メモ2330 への対応（反映済み・目視待ち）
- 401K（字幕）: 本人の判断で few-shot に1組追加（50組目）: 「401K, medical, the works!」→「401K、医療保険、全部込みだ！」。実機サーバーで、例文以外の文でも 401K のまま訳されることを確認（「We got a 401K plan and dental.」→「店長：401Kプランと歯科保険に入ってるぜ。」、「You still paying into your 401K?」→「まだ401Kに払ってるのか？」）。プロンプトの増分は約30トークン。
- 字幕プレートと英語字幕の間隔（所見）: プレートの下端は英語字幕のOCR上端から約2pt上で、OCRの上端は字の上端より少し低く出るため英語がプレートの縁に透けていた。間隔を「8pt＋映像の高さの1.2%」に広げた（プレビュー窓で約16pt）。
- テスト36件（環境変数指定時のみの4件はスキップ）合格。新セッション（00:03:15開始）。

## 2026-11-29（日）00:30 監督ノート2354・2339・0009 の誤訳バッチ（反映済み・目視待ち）
適用順は 0009 の指示どおり 2354 → 2339 → 新規。

### 辞書（reading-terms.json 250→278件、変更前を reading-terms.json.bak-20261129-0015 に退避）
- 2354: LOTTERY→宝くじ、LOTTERY TICKETS→宝くじ券、Juega hoy→今日プレイ、TURN OFF→オフにする、¡TIEMPO DE CERVEZA!→ビールの時間だ！（「!」なしの形も）、HOT DOG→ホットドッグ、THE RUSTY ANCHOR／RUSTY ANCHOR→ラスティ・アンカー（**既存の RUSTY ANCHOR→ラスティーアンカー を上書き**）、SHOOT→撃つ（「SHOOT R2」はボタン記号を外して一致）、SAVED HEADWEAR→保存済みのヘッドウェア、CIRCOLOCO RECORDS RADIO→CIRCOLOCO レコード ラジオ、HIDE TEXT→テキストを隠す、PUT DOWN→置く。
- 2339: JOYERIA／JOYERÍA→ジュエリー、EMPEÑOS→質屋、ZEKES GADGETS／ZEKE'S GADGETS→ズィークス・ガジェッツ、ZEKES→ズィークス。
- 0009: I DROPPED AT THE RUSTY ANCHOR→ラスティ・アンカーで降ろした、DIRTY SOUTH CLASSICS→ダーティ・サウス・クラシックス、DIRTY SOUTH→ダーティ・サウス、GREEN LIGHT→グリーン・ライト、LORDE→ロード、PATRIOT BEER→パトリオット・ビール、PROTEIN SHAKE→プロテインシェイク、RAINÉ WATER／RAINE WATER→レイネ・ウォーター。
- 見送り（要確認のまま）: LOGGER（ブロガー）、Retread（再訓練）。文脈が不明で断定できないため。
### few-shot（50→51組）
- 「Seafront dive bar in Key Lento.」→「キー・レントにある海辺の場末のバー。」。実機サーバーで、例文以外の「A dive bar on the edge of town.」→「街外れの場末のバー。」も確認。
### コード側
- **2259 の修正の不発を発見・修正**: 辞書照合で、両端のボタン記号を外しても形が変わらない行は途中で照合を打ち切っていたため、2259 で入れた「末尾の1文字を外して再照合」（ADD MARKER C）が一度も効いていなかった。打ち切りを外し、あわせて**先頭の1文字**を外す再照合も追加（「A CLOSE」→閉じる、「E REMOVE X EXIT O」→「取り除く X 閉じる」、「PUT DOWN C」→置く、「HIDE TEXT A」→テキストを隠す）。
- ボタン行の処理は Title Case の語句も対象に（各語句が辞書にあることは引き続き必須）。
- 記号の付いたボタン記号（「•O」「(L3」）もボタン記号として外す（「•O PROTEIN SHAKE」の行が落ちていた）。
- 1〜2文字の語＋既知のメニュー語1語の2語の行は、前の語を外す（「Hi Settings」→設定）。名前の間に挟まったアイコン化けは1個でも区切りとして扱う（「[•] Photo Studio di Settings」→「フォトスタジオ / 設定」）。
- 2語で前置詞・冠詞で終わる断片（「ED AT」「IPPED AT」）は訳さない。
- 1文字だけ化けた金額（「$Ч,660」）と、1〜2文字だけの行（「SO」→「というわけで」）は翻訳に回さず原文のまま（チップは出ない）。
- 複数行にまたがる名前（「DIRTY SOUTH / CLASSICS」「I DROPPED AT / THE RUSTY ANCHOR」）は、ブロック全体をつなげた形でまず辞書を引く。
- テスト38件（環境変数指定時のみの4件はスキップ）合格。新セッション（00:30:00開始）。

## 2026-11-29（日）01:16 監督ノート0108（本人の写真報告）への対応（反映済み・目視待ち）
1. 読むパネルの左端切れ・表示順
   - 原因: パネルの文字ビューを固定幅460ptで手作りし、スクロールビューにそのまま入れていた。表示域（スクロールバーと枠のぶん狭い）より文書が広く、横にずれて表示され、全行の先頭文字が切れていた。
   - 修正: AppKit の NSTextView.scrollableTextView() で作り直し（表示域に合わせた幅）、横スクロールなし、更新ごとに左上へ戻す。表示順は画面の位置順（上から、同じ高さなら左から）に並べ替える。
   - 確認: テスト内で画面に出さずに描画した画像で、左端の欠けがなく位置順に並ぶことを確認（ReadingPanelRenderTests、GTA_PANEL_PNG 指定時のみ）。実画面上でのずれは表示域とスクロール位置の問題なので、実機の目視で最終確認が要る。
2. チップとパネルの訳の食い違い／ブロックの二重化
   - 原因（ログで確定）: 2231 で入れた「隣り合っていない続きのブロックも結合する」処理が、相手として**リスト順で最初に見つかったもの**を選んでいた。電話の4行の吹き出しで、1行目＋3行目（「Mandy's rent just came / you could charm her, you」）と2行目＋4行目（「through. See that? I knew / salty dog!」）が組になり、どちらも文が壊れていた（16:06:39）。
   - 修正: 相手は**真下で最も近いブロック**を選ぶ。読み順と行の上下が食い違う並びで、修正前は 1＋3 が結合されること（実例と同じ）、修正後は1文になることをテストで確認。
3. 誤訳
   - salty dog: スラング辞書（slang.json、48→49件、変更前を slang.json.bak-20261129-0115 に退避）に「salty dog → lady-killer」を追加。実機サーバーで「…you lady-killer!」→「…この女たらしが！」（「salty dog」のままだと「この塩臭い野郎」）。
   - Cal: few-shot に「Send Cal next time.」→「次はカルを寄こしてくれ。」を追加（52組目）。実機サーバーで例文以外の「Send Cal next time, okay?」→「次はカルを寄こしてくれ、いいな？」、「Cal can pick it up tomorrow.」→「カルが明日受け取れる。」。読む辞書にも cal→カル（279件）。
4. チップが原文に被る
   - 自動の読むモードは画面の全ブロックを障害物にしていたが、**指示チップ（上下の帯のプロンプト・メッセージ）は自分の候補ブロックしか障害物にしていなかった**。指示スキャンで得た画面の全ブロックを障害物として渡すようにした（ReadingOverlayWindow.show の obstacles 引数）。「Map Pin Expired」の件が同じ経路か読むモード側かは、写真の場面のログだけでは断定できなかった。
- テスト40件（環境変数指定時のみの5件はスキップ）合格。新セッション（01:16:00開始）。push は本人の回答待ち。

## 2026-11-29（日）01:24 監督ノート0024・0039・0054・0109・0119・0116・0121 の誤訳バッチ（反映済み・目視待ち）
適用順は 0109 の指示（0024 → 0039 → 0054 → 0109）、続けて 0119（0109 の次・0116 の前）、0116、0121。

### 辞書（reading-terms.json 279→319件、変更前を reading-terms.json.bak-20261129-0125 に退避）
- 0024: KENTON'S SEA ENCHANTRESS→ケントンのシー・エンチャントレス（SEA ENCHANTRESS／ENCHANTRESS も）、I'D RATHER BE→アイド・ラザー・ビー、UNDER WATER／UNDERWATER→水中、Adrenaline の説明文→「アドレナリンが一時的に被ダメージを軽減し、スタミナと集中力の消耗を遅らせる。」（意味の反転の修正。複数行のブロックは全体をつなげた形で引くので、行が分かれていても一致する）、THE TROOPER→ザ・トゥルーパー、IRON MAIDEN→アイアン・メイデン、TAKE OFF→脱ぐ、HULLS→船体、THE WIPE→ザ・ワイプ。
- 0039: VIEW COMMENTS→コメントを見る、SURFACE→浮上、SCUBA GEAR→スキューバ装備（SCUBA も）、HEALTH BUFFED→体力強化、UNDERWATER DISCOVERIES→水中発見物。
- 0054: MAP BRIEF→マップ概要、JASON'S '70 GANADO→ジェイソンの70年式GANADO（'70 GANADO も）、Repairs engine and collision damage.→エンジンと衝突による損傷を修理します。
- 0109: TAKE PHOTO→写真を撮る、SHOW GRID→グリッド表示、REPAIRED→修理済み（「V Repaired」は先頭の1文字を外して一致）、GET SHIRLEY'S RUM→シャーリーのラムを手に入れろ、STASH TOTAL→隠し場所の合計、QUIT MISSION→ミッションを終了。
- 0119: MORNING GLORY→モーニング・グローリー、PASSIONS→情熱、DENSE→デンス、雑誌の「Getting DENSE / Growing DENSER / Achieving SUPERDENSITY / Inspiring DENSITY in others.」は語句ごと（デンスになる／もっとデンスに／スーパーデンスの達成／周りもデンスに。）と全体の両方で固定。
- 0121: SCRUB→こする（「SCRUB (R2」の「(R2」はボタン記号として外れる）、MOVE HANDS→手を動かす。
- 見送り: 「Health buffed」は「体力強化」で固定（0039 の要確認は第一案で判断）。「Kenton u to check out」は OCR の崩れが大きく見送り。「Whatever you say, Do...」は軽微として見送り。
### スラング辞書（slang.json 49→61件、変更前を slang.json.bak-20261129-0130 に退避）
- got/bring/packing/carrying a piece → … a gun（字幕・読む両方。実機サーバーで「make sure you got a gun.」→「銃を忘れずに持っておけよ。」、「Bring a gun.」→「銃を持ってこい。」）、ballsack／ball sack → testicles（「金玉」）、another drop off → another delivery（「また配達が来たな。」）、dropped that stuff → delivered that stuff、the hog cleaned → the motorcycle cleaned（「バイクを洗ってもらった」）、them wrecks → them wrecked cars（「ボロボロの車」）、veteran hunted meat → meat hunted by veteran hunters（「ベテランハンターが…」）。
### few-shot（52→56組）
- 0116 シャーリーの会話: 「Did you get my rum?」→「私のラム、買ってきてくれた？」、「Oh, did you leave it in your car?」→「あら、車に置いてきたの？」、「You really are a sweetheart, getting me this bottle.」→「このボトルを買ってきてくれるなんて、本当に優しいのね。」、「Jason: Hope your Mai Tais are good. / Shirley: Oh, they will be for sure!」→「…ええ、絶対おいしいわよ！」。例文以外でも「Did you get my cigarettes?」→「私のタバコ、買ってきてくれた？」、「did you leave them at the bar?」→「バーに置いてきたの？」となることを実機サーバーで確認。
### コード側
- 例文の丸写し防止（0109 の最優先）: 指示チップに Mandy の台詞の訳として few-shot の例文の訳（場末のバー）が出ていた。訳文が例文の答えとほぼ同じ（文字の2字組の重なり0.8以上、10文字以上。短い答えは完全一致のみ）で、入力がその例文でない場合は不採用にして再試行へ回す（PlamoTranslator.isEchoedExample）。実例の「キー・レントの海辺の場末のバー。」は重なり0.87で検出、通常の訳は約0.02。
- 長い全大文字の看板文（5語以上）は語ごとに訳さず文として訳す（isTokenLine を4語以下に限定）。「NOTICE NO ALCOHOL TO BE SERVED…」→「21歳未満のお客様にアルコール類は提供いたしません。」、「WARNING WE WILL NOT TOLERATE…」→「警告：スタッフへの身体的・精神的な虐待は一切容認いたしません。」（実機サーバー）。崩れた看板文は翻訳モデルが英語を返すため不採用になり表示されない。
- 読むモードのゴミ: あり得ない大文字配置の行（「GIeft」「gRand SETTINGS」）は訳さない（字幕と同じ規則）。「@」で始まる行（崩れたハンドルを含む）は訳さず原文のまま。
- 字幕の文末の後ろの1文字（「…know. o」）を落とす。
- 0119 本・雑誌ページ: ①読むモードの訳を原文ごとにキャッシュ（セッション中、4,000件まで）。同じ原文は再翻訳しないので、遅さと訳の揺れが止まる見込み（ログでは2分間に128種の原文を269回翻訳し、同じブロックが最大14回）。②同じ画面とみなす文字列の重なりを85%→75%に。③15ブロック以上の画面（本・雑誌の見開き）は画面上のチップを出さず、サイドパネルだけにする（reading_chips_skipped_dense）。④辞書に無い2語以下・6文字以下の全大文字の欠片（「TH HIS」「NG」）にはチップを出さない。画面変化→最初のチップまでの秒数は次の実地で計測する。
- 翻訳サーバーの文脈を2,048→4,096トークンに（例文だけで約1,530トークンになったため）。11/27 から動いていた旧サーバー（PID 52645、-c 2048）を止め、アプリが新しい設定で起動し直した（PID 50177、-c 4096）。新しいサーバーで字幕の表示（遅延333・248ms）と読むモードの訳が出ることを確認。
- テスト41件（環境変数指定時のみの5件はスキップ）合格。新セッション 86A0F6E1（01:23:56開始）。push は本人の回答待ち。

## 2026-11-29（日）01:49 監督ノート0124・0140・0143・0139（反映済み・目視待ち）
辞書・スラング辞典は 0138 以降、リポジトリの data/ を正本として編集し scripts/sync-dictionaries.sh で反映している。

### 0124
- スラング（data/slang.json 61→64）: fumble your bag／fumble the bag → blow your chance at the money（字義の「落とす」ではなく「金のチャンスを逃す」という俗語の意味に合わせた。実機サーバーで「金を逃す手はないぞ。」）、bad bitch → badass woman（「最高にかっこいい女」）。
- 辞書（data/reading-terms.json 319→326）: DRINK→飲む、「getting denser by the day」→日に日にデンスになって、「helping others to densify themselves」→周りがデンスになるのを手伝ってる、Pénétrante の文（アクセントなしの表記も）→「ルストレのペネトランテ。色彩の爆発的科学。」、PÉNÉTRANTE→ペネトランテ。「You do not.」は文脈依存のため見送り。「VOLUME (HIGH) OP」は軽微で見送り。
### 0140 読むパネルの録画への焼き込み
- 字幕焼き込みが有効な録画で、読むパネルが画面に出ている間、その内容（訳と原文、パネルと同じ画面順）をフレームの右側30%に半透明の欄として合成する。字幕のプレートより上に置き、長い字幕と重ならないようにした。入りきらない分は「…ほか N 件」と出す。「録画中は字幕・翻訳を止める」がオンのときは焼き込まない。パネルの状態はパネル自身がロックつきで保持し、録画側は AppKit に触れずに読む。
- **既存の字幕焼き込みにも関わる修正**: 合成用の画像を NSImage.lockFocus で描いていたため、Retina 画面の Mac では 1920×1080 のつもりが 3840×2160 で描かれ、テスト描画ではパネルが映像の外に出ていた。字幕プレートとパネルの両方を、ピクセル数を指定した 1 倍のビットマップに描くように変更。テスト描画（PanelBurnInRenderTests、GTA_BURN_PNG 指定時のみ）で 1920×1080 に字幕とパネルが正しい位置に載ることを目視確認。
- 実録画での確認（雑誌を開いた録画でパネルの出入りと内容をフレームで追えること）は未実施。ノート0140の完了判定どおり監督の録画で確認する。なお、読むモードのチップ（画面上の訳）は従来から焼き込まれていない（ノートの「字幕とチップ」は字幕のみ）。
### 0143
- コントロール画面の録画の「保存先:」の行に「保存先を開く」ボタンを追加（Finder で保存先フォルダを開く。無ければ作る）。
### 0139
- 辞書（326→336）: SAVED OUTFITS→保存した衣装、SAVE CURRENT OUTFIT→今の衣装を保存、WEAR→着る、ADD TO TRUNK→トランクに入れる、RIPPED→引き締まった、OPEN CARRY→オープンキャリー、SAVE FOUND EYEWEAR?→拾ったアイウェアを保存しますか？、拾ったアイウェアの説明文→「拾ったアイウェアがある。なくす前にワードローブに保存しよう。」、「another ounce of bitch leaves my body」→また体から弱さが一滴抜けていく（翻訳モデルは英語のまま返すか無関係な文を返したため辞書で固定）。
- スラング（64→66）: 50k run → 50-kilometer run（「オーシャンビーチまで50キロの道のり。」）、jacks you with → pumps you up with（「早めのワークアウトで気分を盛り上げてくれる。」）。
- ボタン行: 全大文字の行では1文字の大文字（「A SAVE CURRENT OUTFIT A BACK」）と「(1/5)」も区切りとして扱う（「A 今の衣装を保存 A 戻る」「トランクに入れる (1/5) • 着る X 閉じる」）。
- 読むモードの訳のキャッシュのキーを、大文字小文字・空白・記号の違いを無視する形に変更（同じ行の OCR の微差で別キーになり、訳が揺れていた）。
- 120秒の「残留」: ログでは 01:32:35〜01:34:25 の間、自動チェックは毎回同じページ（30ブロック、約2,390文字）を見ており、ページが実際に表示されていた時間だった。01:34:29 にページが変わり（23ブロック）、01:34:35 に消去、01:34:37 に新しいページを表示。残留ではないが、ページ変化から切り替えまで約8秒かかっている点は改善の余地として記録する。
- denser／DRINK の再発は 0124 の辞書同期（01:4x）より前の時間帯のもの。
- テスト43件（環境変数指定時のみの6件はスキップ）合格。新セッション（01:48:49開始）。

## 2026-11-29（日）02:11 監督ノート0154（反映済み・目視待ち）
01:52:01 からの録画（02:09:16 終了、約17分、recording_verified 正常）が終わるのを待って反映した。
- スラング（data/slang.json 66→72）: 「I'm good.」「I'm good,」「I'm good!」「Im good.」→ i'm fine（「I'm good at …」を巻き込まないよう、後ろに記号が続く形だけ）。実機サーバーで「I'm fine. Thanks for the money.」→「大丈夫。お金ありがとう。」。bailed me out → helped me out、LMK → let me know（「また助かったぜ、相棒！…教えてくれよ！」）。
- 辞書（data/reading-terms.json 336→342）: MEET BRIAN→ブライアンに会え、VIEW ON MAP→マップで表示（「- VIEW ON MAP」は先頭の記号を外して一致）、TIREDNESS KILLS→疲れは命取り（「TIREDNESS KILLS DAINK」の形も）、AMMU-NATION→アミュネーション。
- コード: 距離（「1.40 km」）は訳さず原文のまま。行末のハイフンは次の行と単語をつないで結合（「or any Ammu-」＋「Nation • ahead of a job.」→1文）。「TO GET」のような前置詞・冠詞で始まる2語の断片は訳さない。
- 空訳の表示（要確認への回答）: 読むパネルは、訳が空のブロックを「（翻訳できませんでした）」として表示していた（空白行ではない）。2語以下の断片（「J26 4B7」「PaL!」「COOP」等）は一覧から外すようにした。長いブロックの失敗は引き続き表示する。チップは空の訳を従来から出さない。
- 見送り: 字幕の断片化（OCR の行区切りで訳が途中で切れる例）は要確認のため今回は手を入れていない。
- テスト44件（環境変数指定時のみの6件はスキップ）合格。新セッション（02:10:59開始）。

## 2026-11-29（日）02:17 監督ノート0213（録画フレームの確認より、反映済み・目視待ち）
### 1. 速度（最優先）
- ログ（02:06〜02:10、読むモードの翻訳142件）の内訳: 原文は125種類で大半は新しく出たブロック。ただし同じ原文の繰り返し（「BODY COPY - ISSUE 79」×9 など）は**すべて訳が空＝失敗**だった。失敗はキャッシュに入れていなかったため毎回やり直され、しかも失敗は再試行・修復を伴う一番重い経路だった。
- 対策（ReadingTranslationCache）: ①失敗も10分間キャッシュし、その間は再翻訳しない。②完全一致しないときは、4語以上の文で語の重なり0.8以上のキャッシュの訳を使う（OCR の綴りの揺れ「morning→mornng」でも再利用）。③取り消された読み取りはキャッシュに入れない。
- 字幕・指示の優先: 翻訳サーバーの要求は既存の優先度つきゲート（字幕＞指示＞手動の読む＞自動の読む）を通り、自動の読むは字幕が来ると中断する。字幕の表示遅延は監督の集計でも中央値218ms。今回は変更なし。
- 同一画面の扱い: 文字列の重なり75%以上なら再翻訳・再表示しない（0259・0119 で導入済み）。
### 2. パネル（ReadingPanel.panelBlocks）
- 失敗した行（「（翻訳できませんでした）」）は出さない。訳が原文と同じ行（「$569」などの金額、そのままの名前やハンドル）は出さない。同じ画面で、より長いブロックに文字列として含まれる、または語の8割が含まれるブロック（「NG GLORY」と「MORNING GLORY」）は短い方を出さない。
- 録画への焼き込みは、9ブロック以上のときは原文を省いて訳だけを並べる（「…ほか 16 件」で本文が読めなかった件）。
- 見送り: 人物紹介ブロックがカタカナ転写の塊になる件は翻訳モデルの質の問題で、今回は手を入れていない。
### 3. スマホ（ブライアンとのメッセージ）
- 辞書（data/reading-terms.json 342→347）: COOL→いいね（「.」「!」つきも）、HOW'S DIP?→ディップは元気か？、「Left your pay for those packages and that Mandy and Arnold business in your mailbox.」→「その荷物代とマンディとアーノルドの件の金は、郵便受けに置いといたぞ。」。
- few-shot（56→57組）: 主語の省略された送信者自身の行動（「Left your pay for those packages in your mailbox.」→「荷物代は郵便受けに置いといたぞ。」）。実機サーバーで写真の文全体が「荷物代とマンディとアーノルドの件は郵便受けに置いといたぞ。」と正しい向きになった。
- LMK は 0154 のスラング（let me know）で「ケニーの件、どうなったか教えて。」になることを確認（写真は 0154 反映前の時間帯と思われる）。
### 4. 字幕の状況説明
- 字幕の [glass shatters] のような角括弧の部分を取り除き、それだけの行は落とす。
- テスト47件（環境変数指定時のみの6件はスキップ）合格。新セッション（02:17:20開始）。

## 2026-11-29 02:40 頃 — ノート 0227・0232・0215（反映済み・目視待ち）、0230 は保留

- **0232 オーバーレイ全体のオンオフ**: コントロール画面に「翻訳の表示（字幕・チップ・読む表示）をオンにする」を追加。オフにすると字幕・チップ・読むパネル・本の表示・指示チップをすべて即時に消し、自動の読むチェックと指示スキャンも止める。「字幕を表示」とともに設定は再起動後も保持（UserDefaults overlayEnabled / subtitlesEnabled）。録画の焼き込みも同じ判定に従う。
- **0227 本・雑誌の読書表示**: 「次のページ」「文字を隠す」「戻す」などの操作表示が2つ以上ある画面を本の画面と判定し、プレビュー右半分に暗い読書欄（BookReaderWindow）を出す。本文を読む順に訳し終えた行から追加し、ページが変わると前の訳はすぐ消して置き換える（積み上げない）。欄はトラックパッドでスクロール可。録画では右半分に同じ訳を焼き込む。本の画面ではチップとパネルは出さない。
- **ページ遅れの修正**: 同一画面判定を「小さい方との重なり＋共通の操作ラベル」から Jaccard ≥ 0.75（操作ラベル除外）へ変更。ページ送り直後に前ページの訳が残る1ページ遅れの原因。
- **断片だけの画面は出さない**: 3語以上の行も20文字以上の内容もない画面では読む表示を出さない（ログ reading_auto_suppressed_fragments）。
- **0215 誤訳4件**: 辞書に stow longarms／take ammo pack／take explosives pack／throb protein bar／current outfit と go get em の各形を追加（347→356 項目）。字幕側に few-shot「Go get 'em!」→「やっちまえ！」を追加。Plamo サーバーが停止中のため実訳での確認は未実施。
- **0230 4K**: PS5 の電源が入るまで保留。既定の 1920x1080 は変更していない。
- ビルドは ~/Applications/FreeCapture.app へ導入済み。監督がアプリを終了済みのため起動はしていない（再起動はユーザー）。

## 2026-11-29 02:50 頃 — ノート 0233（反映済み・目視待ち）

- 辞書に HOTTEST GYM→最高にホットなジム（VICE CITY'S HOTTEST GYM→バイスシティで一番ホットなジム）、BODY COPY→本文、SELFIE→セルフィー、SKINDECENT→スキンデセント、DYNAMIX FITNESS→ダイナミクス・フィットネス、LaRouche on Giving Geriatrics a Glow-Up→ラルーシュ、お年寄りを輝かせる、PLEASE DRINK RESPONSIBLY／DON'T SPILL A SINGLE DROP! を追加（356→366）。OCR 崩れ版の「垂れろ！」は辞書では直していない。
- 失敗キャッシュの効き漏れ: 0213 のキャッシュはブロック単位で、周りの行が変わると別のブロックとして訳し直していた。翻訳器に行単位の失敗記憶（10分）を追加し、同じ行は再試行・修復をせず translation_line_failed_cached として記録する。
- recording_subtitles_burned の 121 フレーム（022810、subtitles_on=false）: 件数は字幕・読むパネル・本の表示のどれかを焼いたフレームの合計だった。内訳 subtitle_frames／panel_frames／book_frames を追加。0232 以降は字幕表示オフでは読む表示も出ないため、パネルも焼き込まれない。
- 字幕ワーカーのタイムアウト再起動の連続は観察のみ（コード変更なし）。確認済み録画の削除は未実施。

## 2026-11-29 07:45 頃 — ノート 0733 misuzu 方式の読む表示（反映済み・目視待ち）

参照 docs/ref-misuzu-book.jpg／ref-misuzu-phone-messages.jpg／ref-misuzu-sns-chips.jpg に合わせた。画面と録画の焼き込みは同じ描画コード（ReadingLayout.swift）を使う。

- **本・雑誌**: 0227 の右半分をやめ、プレビューのほぼ全面（縁 2〜3.5%）を濃い半透明の箱で覆い、本文を2段組で表示。左段から右段へ文の途中でも続けて流す。見出しに「読み物モード：翻訳中...」、右上に「...（続きを翻訳中）」を、ページの翻訳が終わるまで出す。訳せたブロックから順に追加。文字は箱の高さに合わせ、収まらなければ下限まで縮め、それでも溢れたら右段を延ばしてスクロール（省略しない）。ページが変われば作り直し、操作ラベルは訳さない（0227 のまま）。録画では下限サイズで箱の端まで。
- **スマホのメッセージ**: 読むパネルをタイトル付きの別ウィンドウから、プレビュー右上の濃い半透明の箱（幅 36%）に変更。小さな「読み物モード」見出しの下に1項目1行、先頭行が送信者名のブロックは「名前：訳文」。長い行は末尾「…」、行は落とさずスクロール。「Messages」見出しか送信者名で始まるブロックが2つ以上ある画面では、スマホの吹き出しにチップを重ねずパネルだけにする。
- **SNS のコメント**: 「@ハンドル」行が2つ以上ある画面はパネルを出さず、コメントごとのチップのみ（チップの文にはハンドルを入れない）。配置規則は従来どおり。
- その他の画面は従来どおりパネル＋チップ（パネルの見た目だけ新方式）。判定は reading_layout（kind=sns_chips／messages_panel／panel_and_chips）で記録。
- テスト 52 件（7 件は環境変数・実サーバー条件でスキップ）失敗 0。本・パネル・焼き込みを PNG に描いて参照画像と見比べた。
- 起動中のアプリ（PID 40958）の下で ~/Applications のバンドルを差し替え済み。新しい表示は次の再起動から。参照画像は他者の動画のスクリーンショットのため公開リポジトリには入れていない。

## 2026-11-29 08:15 頃 — ノート 0746 misuzu 方式で活かせる部分（反映済み・目視待ち）

0733 の表示形式は変えていない。字幕エンジンは Plamo 0.8B のまま。

1. **読むモードのプロンプト統合**（ReadingPrompt.swift）: 読むモードの翻訳には毎回、作品の雰囲気（コントロール画面で編集・保存。初期文はノートの文面）、登場人物（公式資料の男女の名前を自動で追加）、一人称ルール（男性と分かる話者だけ「俺」、他は「私」）、トーンを渡す。Plamo には自身のテンプレートが持つ system の参照文脈と用語集（`[plamo-translate]` ブロック）として渡す。トーン切替「原文通り（既定）／控えめ」をコントロール画面に追加。「控えめ」では性器などの直接表現を訳文で言い換える。これは配信向けなので字幕にも効く。決まり文句は既存の few-shot・辞書のまま。
2. **画面種別のルール**（ScreenAnalysis.swift、Vision を使わない 96x54 の縮小画像で判定）:
   - 紫が画面の 45% 以上を占める本体・ストア画面は、断片パネルにせず全画面の読む表示にする。
   - 本体・ストア画面（紫、または PlayStation Store などの語がある画面）では、辞書にない2語以下の断片を自動表示しない（「PSS * Extra→追伸：おまけ」対策）。
   - 明るい縦長の矩形（上下に暗い枠）をスマホと判定したら、その内側の文字だけを読む。参照画像では正しく検出した。紫の判定は合成した画素でしか確かめていない。手元の PS5 設定画面の録画は灰色で、紫ではなかった。
   - 設定「看板・ポスター・ネオンは訳さない」を追加（既定オフ）。オンのときは、メニュー・スマホ・本・本体の画面以外を自動で読まない。
3. **UI**: 記号だけの行と、アイコンを読み違えた1文字だけの行は翻訳に送らない。`[E]` などの角括弧のキー表記と Shift などのキー名は原文のまま残す（用語集で指定）。LMB→左クリック、RMB→右クリック（MMB→中クリック）を辞書に追加。
4. **スラングの文脈フラグ**: slang.json に `"context": true` を追加。フラグ付きの語は書き換えず、出現したときだけ「文脈に合うときだけこの意味」とプロンプトに入れる。追加した語:
   - 書き換えるもの: strapped（ただし strapped for cash は「金欠」）、booger hook、opps。
   - 文脈フラグ付き: cap（嘘／帽子）、twelve（警察／数字）。
5. **読むモードのエンジン実測**:
   - 翻訳エンジンを切り替えられるようにした。コントロール画面の「読むモードの翻訳エンジン」で選ぶ（既定 Plamo）。
   - Gemma 4 12B は mlx-community/gemma-4-12B-it-4bit（6.3GB）を使う。mlx_lm.server を 127.0.0.1:18094 で初回に起動する。失敗したら Plamo に戻す。
   - ベンチ: `GTAOverlay --reading-engine-bench`。実際の読むブロック18件で測った。

   | 種別 | Plamo 中央値 | Plamo＋文脈 | Gemma 中央値（最大） |
   |---|---|---|---|
   | 本・雑誌 | 0.43 秒 | 0.43 秒 | 4.96 秒（11.3） |
   | スマホ・SNS | 0.21 秒 | 0.21 秒 | 2.05 秒（4.3） |
   | メニュー | 0.23 秒 | 0.23 秒 | 1.01 秒（2.9） |

   - Gemma は約10倍遅い（misuzu の約0.5秒／セリフは RTX 5080 での値）。
   - Gemma は文意が良い場面が多い。Plamo は「警察から逃げ切れないと失う」を逆の意味に訳し、商品名2件が失敗したが、Gemma は正しく訳した。一方で、行数をそろえる指示のせいで文の途中が崩れる例、@ハンドルをカタカナにした例、特殊トークンの混入が各1件あった。混入は除去を追加した。
   - 文脈を足しても Plamo の時間は変わらない（+0〜30ms）。
   - 対訳表は原文がコーパス由来のため手元保管（Application Support/GTAOverlay/bench/）。
   - 逐次表示との組み合わせでは、本の1ページ（6ブロック）は最初の段落が約3秒で出て、全部そろうまで約30秒かかる。
   - 採否は本人・監督の判断待ち。既定は Plamo のまま。
   - 測定時の失敗: 最初の計測では、ポート 18083 を別のツール（LocalCode）の mlx_lm.server が使っていた。その server が要求されたモデル名で Gemma を読み込んで答えていた（訳は再計測と18件中17件で同一）。ポートを 18094 に移し、起動前にポートが使われていたら他人の server とみなすように直した。LocalCode の server には要求を約19件送ったので、モデルが入れ替わっている可能性がある。
- テスト: 58件中50件成功、失敗0（8件は環境変数などの条件でスキップ）。ビルドは ~/Applications に導入済み。アプリは起動していない（再起動は監督の指示待ち）。

## 2026-11-29 08:25 頃 — 読むモードのエンジン選択（本人回答、反映済み・目視待ち）

- 本人の決定: 本・雑誌だけ Gemma 4 12B にし、スマホ・SNS・メニューは Plamo のまま。理由: 本は 0733 の逐次表示で遅さが隠れるが、スマホなどは速さが要る。これを既定値にした。
- 「読むモードの翻訳エンジン」は3択にした:
  - 本・雑誌は Gemma、他は Plamo（既定）
  - Plamo のみ
  - Gemma（すべて・試験）
- 本の判定は 0227 の isBookScreen（ページ送りなどの操作表示が2つ以上）。紫の本体・ストア画面は全画面表示でも Plamo。指示チップも Plamo。
- 記録: reading_engine_timing に engine と book を出す。
- Gemma の初回（モデル読み込み込み）は 3.3 秒、2回目以降は短文 1.3 秒。ファイルがメモリに残っている状態での実測で、再起動直後の初回はもっとかかる見込み。
- Gemma は最初の本のページで起動し、以後は常駐する（約7GB）。「Plamo のみ」に切り替えると止まる。
- テスト: 59件中51件成功、失敗0（8件は条件付きでスキップ）。導入済み。起動中のアプリ（PID 56043）は旧版のままで、新しい既定は次の再起動から有効。

## 2026-11-29 10:29 頃 — ノート 1025（反映済み・目視待ち）。1021 は 1025 に置き換え

1. **DEA 隠語一覧の取り込み**:
   - 一次資料: DEA-HOU-DIR-022-18「Slang Terms and Code Words: A Reference for Law Enforcement Personnel」（2018年7月、dea.gov の PDF）。
   - 本文の薬物33分類の隠語 2,053語と、追加項目（量・場所・武器・その他）205語を解析した。本文の解析は付録の索引と1,696語で一致し、43語の食い違いは注記の書き方だけだった。
   - **取り込み 2,206件**:
     - 置き換え 68件（例: Percs→Percocet pills、Zannies→Xanax pills、Yeyo→cocaine）。英語にもスペイン語にもない造語で、名前やブランドでないものに限った。
     - **文脈フラグ付き 2,138件**（brick、ice、snow、pot、work、plug、chopper、old lady など）。英語・スペイン語の普通の単語、名前、ブランド、アクセントの抜けたスペイン語と同じ形のもの。翻訳前の書き換えはせず、読むモードのプロンプトで「文脈に合うときだけ」と伝える。
     - 除外 37件: 2文字以下の27件（E、X、Go、Up など。ほぼどの文にも当たる）と数字だけの10件（7、62、420 など）。
     - 既存の項目との重複は1件（下記の bricks）で、既存を優先した。
   - **brick**: to「麻薬のブロック（1kg分）」、note はノートの文面どおり。DEA の一覧では複数形の Bricks がザナックスの隠語なので、自前の bricks（1kgブロックの複数。ザナックスの意味も併記）を先に置いた。
   - 文脈フラグの照合は語の並びの索引にした（1行0.2ms未満）。1回のプロンプトに入れる注記は長い語句から最大8件。
   - 変換の手順とスクリプトは scripts/dea/ に置いた。
   - 注意: 文脈フラグはプロンプトを使う読むモードでだけ効く。字幕は従来どおり Plamo への素の依頼なので、字幕に効くのは置き換え68件だけ。
2. **決まり文句のデータファイル化**:
   - few-shot 58組を data/fewshot.json に移し、コード内の直書きは削除した。辞書と同じく sync-dictionaries.sh で同期し、起動時に読む。
   - 確認した: 内容が移行前と同じこと（テスト）。同期先に1組足すと、ビルドなしの次回起動で 58→59 になること（`GTAOverlay --data-check`）。
   - 女性話者の例文は話者名を差し込むひな形なのでコードに残した。
3. **ルールブックのデータファイル化**:
   - data/reading-rules.txt に移した: 一人称、控えめトーンの一文と置換14語、文脈スラングの書式、マウス表記、キー名、Gemma への指示。
   - 移行前のプロンプトと文字単位で同じことをテストで確認した。作品の雰囲気は従来どおりコントロール画面側。
- テスト: 60件中52件成功、失敗0（8件は条件付きでスキップ）。ビルドは導入済み。アプリは終了中のため、次回起動で有効。

## 2026-11-29 10:39 頃 — ノート 1035（途中。使用上限のため中断）

済み（反映済み・目視待ち）:
- A1 既知の誤訳の固定: 辞書に看板・駐車まわり（EXIT ONLY→出口専用、PARK HERE→ここに駐車、NO PARKING→駐車禁止 など）と、WORK FOR KENTON、DISABLE AUTO DRIVE、CARL CHANT、South Vice-Dale County、new levels of leonida unlocked、指名手配ポスターを追加（371→419）。EXIT の固定訳「閉じる」は単独の行だけで効く。辞書に丸ごとある行は、行の整理ルール（先頭の短い語を削る、アイコンとみなして分割する）より先に固定するようにした。
- A2 字幕の訳ブレ防止: 正規化後に一致する字幕は15分間、最初の訳を使い回す（subtitle_translation_reused）。
- A3 OCR 誤読の補正表: data/ocr-fixes.json（PSS→PS+、NARNING→WARNING）。語単位で、翻訳と辞書引きの前に直す。
- A4 字幕の文脈: 直前の字幕と訳を、例文の最後の1組として渡す。実際の会話30行で中央値 166→171ms（+4ms）、14行が変化した。主に改善で、悪化は1行（This business→「この店」）。参照文脈として渡す方式は訳が変わらず、時間が倍（167→348ms）になったため不採用。前の訳をそのまま返したら、文脈なしで訳し直す。
- B5 文字の下限: 本・パネルは下限より小さくせず、ページに分けて自動で送る。ヘッダーに「ページ 1/2」を出し、録画にも焼き込む。
- B6 字幕の最低表示時間: 1.2秒＋1文字0.07秒（設定で倍率を変更、上限8秒）。以前は一律0.7秒。
- B7 表示設定: コントロール画面に、字幕の文字サイズ、字幕の最低表示時間、読む表示の文字サイズ、ページ送りの間隔を追加。
- B8 画面種別の誤判定: 全部大文字の行と看板の語を送信者名とみなさない。07:48 の NARNING／NO SMOKING の画面は、パネルとチップの表示になる。reading_layout に判定に使った特徴を出す。
- C9 Gemma の事前起動: 読むモードで Gemma を使う設定のときは、起動時に読み込む。コントロール画面に状態とメモリを表示する。「Plamo のみ」では起動しない。

残り（未着手）: C10 読むブロックの生成上限、C11 調整後の再測定と Gemma 適用範囲の判断、C12 字幕の表示遅延の確認。コントロール画面の見た目と、Gemma のメモリ表示の値は、まだ確かめていない。
- テスト: 61件中53件成功、失敗0（8件は条件付きでスキップ）。導入済み。アプリは終了中のため、次回起動で有効。

## 2026-11-29 16:49 頃 — ノート 1035 の残り C10〜C12（反映済み・目視待ち）

- **C10 生成上限（済み）**: 読むモードの1回の依頼の max_tokens を「原文の文字数＋32」（48〜768）にした。以前は一律1024・256・128。日本語訳は英語1文字あたり1トークン未満なので、正しい訳は切れない。Gemma で上限あり・なしの出力が同じ（75トークン、finish=stop）であることを確かめた。
- **C11 再測定と適用範囲（済み、判断: 本だけ Gemma を維持）**:
  - ベンチは、読む経路と同じく折り返し行を文にまとめてから訳すように直した。前回までは OCR の改行のまま渡していたため、行数がずれて行ごとのやり直しに落ちる不利な条件があった（LESSON TWO が43秒）。
  - 測定中は、本アプリと無関係の llama-server（~/Tools/llama.cpp-upstream）が CPU 77% で動いていた2回分を除外し、負荷のない状態で取り直した。

  | 種別 | Plamo＋文脈 中央値（最大） | Gemma 中央値（最大） |
  |---|---|---|
  | 本・雑誌 | 0.54秒（0.66） | 4.26秒（5.45） |
  | スマホ・SNS | 0.17秒（0.45） | 1.48秒（2.64） |
  | メニュー | 0.30秒（0.42） | 0.99秒（2.82） |

  - 速さ: メニュー1秒以内・スマホ1.5秒以内には中央値でぎりぎり入る。最大は 2.6〜2.8秒。
  - 訳の質: メニューでは Plamo が失敗した2件（LT DUKE 556 ASSAULT RIFLE、CIGARETTES (FULL)）を Gemma は訳せた。他は同等。スマホは一長一短で、Gemma はケントンの依頼文が正しい一方、会話調が硬い（「ワニのような胃腸を持っている…息子よ」）。
  - 「明確に上回る」とは言えないため、メニュー・スマホは Plamo のまま、本だけ Gemma を維持する。
  - 代わりに、読むモードで Plamo が訳せなかったブロックは、Gemma が読み込み済みなら Gemma でもう一度訳すようにした（reading_gemma_rescue）。
- **C12 字幕の表示遅延（確認）**:
  - これまでの display_latency_ms の中央値は 223〜309ms、p90 は 276〜420ms（11/29 00:03〜01:48 の6セッション）。
  - 0746 以降のビルドでは、字幕が出た実プレイの記録がまだない。今回の変更による増加は、A4 のベンチ（実際の会話30行）で中央値 +4ms。同じ行の再表示では A2 の使い回しで翻訳を省くので、遅延は減る方向。
  - 実プレイの値は次の録画で確認する。
- テスト: 61件中53件成功、失敗0（8件は条件付きでスキップ）。導入済み。アプリは終了中のため、次回起動で有効。

## 2026-11-29 16:54 頃 — ノート 1113 若者言葉・ギャング系スラング（反映済み・目視待ち）

- 出典（一次資料）:
  - 若者言葉: Wikipedia「Glossary of 2020s slang」（旧「List of Generation Z slang」。2026-11-29 に wikitext を取得、156語）。語の一覧だけを使い、日本語の意味は自前で書いた（定義文は写していない）。
  - ギャング用語: ミズーリ州ハイウェイパトロール「The Gang Glossary」（SHP-543 C、2021年8月。出典は米司法省）、約55語。
  - 公開されていて本文を取得できたギャング用語集は、これだけだった。NCJRS の大型の辞典（5,400語など）は書誌情報だけで、本文を入手できない。
- 取り込み 187件（若者言葉 143、ギャング 44）:
  - 置き換え 82件（例: rizz→charm、icl→I can't lie、bffr→be for real、gangbanger→gang member）。
  - **文脈フラグ付き 105件**（fire、cap、mid、cooked、ghost、hood、packing、GAT など）。
- 既存と重複した9語は既存を優先した。そのうち意味が違う7語（fire、ghost、GOAT、bars、cap、jet、killa）は、既存の note に「若者言葉では…」「ギャング用語では…」と別の意味を書き足した。
- 除外:
  - 1〜2文字の11語（L、W、G、OG、BG、ts など。DEA と同じ基準）。
  - 絵文字の項目、実在の政治家に関する語、特定の民族を狙う差別語。
  - 普通の動詞すぎる moving。
- 変換スクリプト: scripts/slang/youth_gang_slang.py。slang.json は 2,285→2,472件。
- テスト: 62件中54件成功、失敗0（8件は条件付きでスキップ）。導入済み。アプリは終了中のため、次回起動で有効。

## 2026-12-01 00:14 頃 — ノート 2352 と追補 0000（反映済み・目視待ち）

実地プレイ B60DB04F（11/30 23:44〜23:57）の問題。P0-2 は追補 0000（スマホの訳はスマホ画面の上に載せる）で置き換えた。各項目の変更箇所とテストは以下。最終判定は監督の録画による目視。

- **P0-1 コントロール画面**:
  - 変更: 中身をスクロールビューに入れ、ウィンドウをサイズ変更可にした。高さは表示領域以内。位置とサイズは setFrameAutosaveName で保存し、起動時に画面内へ収める（clampedFrame）。main.swift buildControlWindow、FlippedView。
  - テスト: clampedFrame。
- **P0-2（追補 0000 で差し替え）スマホ**:
  - 判定: 画像判定の閾値を緩めた（輝度 0.6、高さ 35%、縦横比 0.3〜0.8、充填 45%、下端の切れは許す）。加えて、文字からの判定を足した（SEND＋SCROLL／BACK の操作行、New messages／Suggested などの見出し）。その場合は本文の並ぶ列からスマホの範囲を推定する。スマホは最優先で、OCR 結果はスマホの範囲内に絞る。ScreenAnalysis.swift の PhoneCues、applyScreenRules。
  - 翻訳前の整形（phoneBlocks）: 操作行を除く。割れた吹き出しを結合する（P1-6）。一覧の、次の人の名前で始まる行でブロックを分ける（P1-9）。
  - 表示（PhonePlates）: 各メッセージの訳をプレートにして、吹き出しの真下、だめなら吹き出しを覆う位置に置く。スマホの文字の列の内側に収める。左側の吹き出し（相手）には、見出しの連絡先名から「名前：」を付ける。一覧の行は、行の先頭の名前を使う。入らない分だけ右パネルへ回し、同じ訳を二重には出さない。スマホではチップを出さない。録画にもプレートを焼き込む（platesProvider）。reading_layout に kind=phone_plates、plates、overflow、contact を記録。
  - テスト: 文字からの判定と範囲推定、操作行の除去、吹き出しの結合、名前での分割、プレートの真下配置・範囲内・重なりなし・あふれ、話者名。参照画像（docs/ref-misuzu-phone-messages.jpg）の上にプレートを描いて確認した。画像判定は参照画像では成功。今回のセッションは録画がないので、実フレームでの判定は未確認。
- **P0-3 同じ画面の再翻訳・増殖**:
  - 変更: 表示中の内容を80%以上含む画面（ラベルが増えただけ）は同じ画面とみなし、訳し直さない。自動の読み取りが翻訳中に手動の読み取りを押したら、自動の結果に合流させて二重翻訳しない（reading_manual_joined_auto）。マップ・メニュー・スマホは、もともと全部訳してから1回で表示。
  - テスト: containment。
- **P0-4 チップの位置**:
  - 変更: 画面内に押し戻して数pt以上ずれた候補、原文から（画面幅1.5%か8ptより）離れた候補は使わない。置けないチップは出さず、パネルに任せる（ReadingOverlay.swift の isNear と押し戻し量の判定）。
  - テスト: isNear。
- **P0-5 一瞬のチップを訳さない**:
  - 変更: 新しい画面は、0.8秒後の次の読み取りで同じ文字（Jaccard 0.6 以上）が確認できてから訳す（reading_auto_waiting_stable）。指示チップの短い候補は、従来どおり2回見えてから訳す。
- **P0-6 指示チップが出ない**:
  - 原因: 監視範囲が左上と字幕の上の帯だけで、物の横に出る操作表示（トランクの「△ CLOSE／□ STOW BAG」）が候補に入っていなかった。トランクの文字は自動の読み取りが断片として捨てていた。加えて、起動直後は P1-10 で screen OCR が止まっていた。
  - 変更: 画面のどこにある行でも、ボタン記号（△□○×と、その誤読の A/D/O/X）＋大文字の動作語なら指示候補にする（buttonPromptAction）。記号なしは、単独行で3語以内のときだけ。SCROLL／SEND／BACK などの画面操作は対象外。辞書に STASH BAG 系、STORAGE、CAPACITY を追加。
  - テスト: buttonPromptAction。
- **P1-6 吹き出しの分断**: スマホでは、文が終わっておらず、次が小文字で始まる真下のブロックを結合する（phoneBlocks）。テストあり。
- **P1-7 ゴミ・断片**:
  - 読む表示（readableBlocks、isReadingScrap）から外すもの:
    - 画面の左右の端で切れたブロック。
    - 「...」で切れた4語以下の行（スマホ一覧の長いプレビューは残す）。
    - 括弧が対応していない短い行。
    - 辞書にも英語にもない単語1語だけの行。
    - 小文字の誤読語が3割以上の行。
  - 字幕から外すもの: 話者なし・小文字で始まる・4語以下・「...」終わりの行（isCutPreviewLine。"my rum i..." の件）。
  - テストあり。
- **P1-8 操作ラベルの混入**: SCROLL／SEND／BACK／EXIT／SET DESTINATION などだけのブロック（1文字のボタン記号は無視）は、パネルにもチップにも入れない（isControlLabelBlock）。テストあり。
- **P1-9 固定訳・few-shot**:
  - 辞書: lockup→保管庫、Brian's lockup→ブライアンの保管庫、VERY LOW→需要：非常に低い。
  - 価格と項目名の組（"STOW STASH BAG ($1,280)"、"$1,280 VERY LOW"）は、項目名を辞書で引いて価格を残す（splitPrice）。
  - few-shot 2組: ブライアンの保管庫の文、"Hey Jason! Was good?"→「よう、ジェイソン！調子はどうだ？」。
  - 一覧の話者の取り違えは、P0-2 の名前での分割で対応。
  - テストあり。
- **P1-10 起動直後の screen OCR 停止**:
  - 原因: screen ワーカーにはウォームアップがない。起動直後の最初の recognize（Vision のモデル読み込み）が8秒の期限を超えて殺され、入れ替えたワーカーもまた冷えている、という繰り返しで、5回目で予算切れになった。
  - 変更: 起動後最初の recognize は、返答待ちを45秒まで延ばす（送信の期限は元のまま。止まったワーカーはすぐ検出できる）。入力開始時に空のフレームで screen ワーカーをウォームアップする（ocr_worker_prewarmed）。
  - テスト: 既存のワーカーテスト8件が成功。プールのヘッジのテストが1回だけ、負荷の高い時に失敗した。単独では3回とも成功した。
- テスト全体: 65件中56件成功、失敗0（9件は条件付きでスキップ）。
- 導入: 動いているアプリ（PID 49462、録画なし）はそのままで、~/Applications のバンドルだけ差し替えた。次の再起動から有効。
- 辞書の key cloner→キークローナー は、作業前から未コミットで入っていた変更。そのまま含めた。

## 2026-12-01 00:25 頃 — 追補2（0019）メニューは原文の上に被せる（反映済み・目視待ち）

- 変更（ユーザー指示。セッション 2192D496 の写真2枚を受けて）:
  - 本でもスマホでもない画面（ポーズメニュー、設定、マップの UI、ストアなど）は、各ブロックの訳を、そのブロックの矩形そのものに被せる不透明なプレートで表示する。位置と幅は原文と同じ（余白は数px）で、文字は上下中央。
  - 文字は原文の矩形に収まるまで縮める。下限（画面高さの1.2%）でも入らないもの、他のプレートと重なるものは表示しない。横へずらすことはしない。
  - ReadingLayout.swift の CoverPlates。描画と録画への焼き込みは、スマホのプレートと同じ処理を共用する。
- メニューでは右パネルと横のチップをやめた。同じ行を2か所に出さない。パネルが出るのは、本の全画面表示とスマホのはみ出し分だけ。
  - main.swift の presentReading: 本でもスマホでもない画面はすべて menu_cover になる。reading_layout に covered（被せた数）と skipped（表示しなかった数）を記録。
- フッターの操作案内（"PHOTO STUDIO • SELECT X BACK" のように、画面名と SELECT／BACK などが1行に混ざったもの）は訳さない。区切り記号とボタン記号で分けた部分の半分以上（2つ以上）が操作ラベルなら対象外（isMostlyControlRow）。
- テスト:
  - 被せる位置が原文の矩形と一致すること、不透明であること、重なったら後のものを出さないこと、入りきらないものを出さないこと、フッター行の判定。
  - 架空のポーズメニューで試し描きし、英語が完全に隠れて訳に置き換わることを確認した。
  - 写真1で崩れていた項目（「客観的ミニマップ」「爆破 爆発物」）は、訳そのものの問題なので今回は未対応。
  - 全体: 67件中57件成功、失敗0（10件は条件付きでスキップ）。
- 導入済み。アプリは終了中のため、次回起動で有効。

## 2026-12-01 00:41 頃 — 追補3（0022）プレートのずれ・残留・作り直し、追補4（0032）指示プロンプトの取りこぼしと空訳（反映済み・目視待ち）

### 追補3（録画 FreeCapture-2026-12-01-001839.mp4 のフレームと、セッション 2192D496 のログで原因を確かめた）
- **ずれの原因**:
  - スマホはバイクの上で手に持たれていて、翻訳の約2秒の間に数十px動く。OCR したフレームの座標に置いたプレートが吹き出しからずれた。
  - 加えて、吹き出しの「真下」に積む置き方で、2枚目が次の「Casa De Duval」カードに被った。
  - 切り取りによる座標系のずれではない（OCR は全画面のまま行い、スマホの範囲で絞り込んでいるだけ）。
- **変更**:
  - プレートは、各吹き出しの矩形そのものに置く（同じ左端と幅で覆う。CoverPlates）。積み上げはやめた。置けないものはパネルへ回す。
  - PlateTracker を追加: プレートの下の領域を、OCR したフレームと最新フレームの 192x108 グレー縮小画像で 0.15秒ごとに照合し、ずれた分だけプレートを動かす（録画にも反映）。一致しない（平均差 30 超が2回続く）ときは即座に消す（reading_plates_cleared）。スマホをしまった後に道路の上に残っていた件の対策。
  - 照合の実測（録画）: 同じスマホで約14、スマホが消えると140、1回あたり約10ms。
- **結合をやめた**: 文をつなぐ処理（mergeSentenceBlocks）は、画面の種類を判定した後に、スマホ以外にだけ使う。00:21:52 に別々の2吹き出しが1つになった件の対策。同じ吹き出しの折り返し行は、行間が狭い（行の高さの0.7以内）ものだけつなぐ。
- **作り直さない**: 表示中の画面と同じなら作り直さない。プレートのないブロック（新しいメッセージ、訳が空だった行）だけを訳して、既存のプレートに重ならない位置に足す（reading_plates_added）。空だった行は、記憶した失敗を無視して最大2回まで訳し直す。
- **景色の文字**: スマホのホーム画面の見出し（Notifications、Reminders など）もスマホの手がかりに加えた。スマホの列の外にある看板（BLACK HOLES）は読まない。
- 辞書: MOVE→移動、REST→休む、INTERACT→調べる・話す、OBJECTIVE / MINIMAP→目標 / ミニマップ、DETONATE EXPLOSIVES→爆発物を起爆 ほか。
- **実際の録画での確認**:
  - 00:21:48 相当のフレーム（188秒）を本番と同じ OCR と画面の種類の判定にかけた。結果は、別々の吹き出しが別ブロックで、折り返しは結合された7ブロック。
  - 吹き出しを覆うようにプレートを置き、スマホが動いた190秒のフレームへ追従させて描いた。プレートが各吹き出しにぴったり合うことを画像で確認した（訳は仮の文字）。
- ポーズメニューの右パネルが化けた件は、追補2でメニューのパネルをやめたので、もう出ない。

### 追補4
- **TAUNT が出ない原因**:
  - OCR は読めていた（録画 002538 の TALK の場面で確認）。ボタン付きの操作表示の判定が、決まった動作語の一覧にある語しか受け付けず、taunt が一覧になかった。
  - × のボタン記号が Y／8／*／& と誤読される（"TALK Y" など）。
- **変更**:
  - 本物の記号（△□○×）の横なら、一覧にない語でも操作表示として受け付ける。辞書にある語も受け付ける。動作語を追加（taunt、greet、insult など）。
  - 誤読された記号（Y、8、*、&、C、B、•）を除去の対象に加えた。
- **空訳**:
  - 指示チップの操作表示は1行ずつ訳す（translateInstruction）。末尾の記号を取って辞書を引き、空なら1回だけ訳し直す。それでも空の行はチップに入れない（空行は出さない。instruction_line_dropped_empty）。
  - 文の指示（チュートリアル文など）も、空なら1回訳し直す。
- **固定訳**: TAUNT→挑発する、DROP→落とす、LOOT→奪う、PICK UP→拾う、DECLINE→断る、TALK→トーク（維持のため辞書に固定）、EAT→食べる、INSPECT→調べる ほか。
- テスト: 73件中59件成功、失敗0（14件は条件付きでスキップ）。

### 導入時の手違い（報告）
- インストールの前に「アプリが動いていない」と判断したが、誤りだった。確認のパターンが末尾一致で、引数付き（--capture）で起動したアプリを拾えなかった。
- 実際には PID 62465 が 00:40:10 から録画中で、その最中にバンドルの差し替え（改名による入れ替え）をした。
- 動いているプロセスと OCR ワーカーは古いファイルのまま動いていて、録画ファイルが伸び続けていることを確認した。ワーカーが再起動した場合だけ新しいファイルから起動するが、ワーカーとの通信の形式は変えていない。
- 以後、確認には引数を含めた一致を使う。新しい内容は次の再起動から有効。

## 2026-12-01 01:12 頃 — 追補5（01:00）トレーニング画面・プロンプトの速さ、追補6（01:04）携帯（反映済み・目視待ち）

### 追補5
- **被せ表示はゲームが止まる画面だけ**:
  - ボタン付きの操作表示、回数表示（REPS 1/3、+1 rep）、ミニマップの距離（1.41 km）のどれかがある画面は「プレイ中」とみなす（isGameplayScreen）。そこでは被せない。
  - 操作表示と回数表示は指示チップに任せ、それ以外の文字だけを原文の横のチップにする（kind=gameplay_chips）。チップは文字やボタン記号に重ならない従来の配置規則に従う。
  - 録画 004859 のトレーニングのフレーム（437秒、440秒）がプレイ中と判定されることを確認した。
- **固定訳**: LOWER→下ろす（「ロウアー」は廃止）、RELEASE→離す、LIFT→持ち上げる、GET UP→起き上がる、PULL-UPS→懸垂。L2 が "12)" と読まれた分（"LOWER 12) 12)"）も操作表示として扱う（文字を含まない端の語はボタン記号とみなす）。
- **回数表示**: REPS n/n、REPS、+1 rep は訳さず、表示もしない（isCounterLine）。
- **単位**: "1.41 km" の km が落ちていた。原因は、価格の後ろの切れ端を消す規則と、数字＋2文字を雑音とみなす規則の2つ。どちらも単位（km、mi、m、ft、kg、lb）を除外した。
- **右下のプロンプトの速さ**:
  - 辞書に訳のある操作表示は、最初に見えた時点で表示する（2回目の確認とモデル呼び出しを省く）。
  - 操作表示が見えている間は、指示の読み取りを0.5秒ごとにする（それ以外は1秒ごと）。
  - 操作表示が見えてから3秒間は、自動の読み取りを止めて画面の読み取りを譲る。
  - 検出から表示までの実測は次の録画で確認する。

### 追補6
- **7秒ごとの全消しの原因**: 追従（PlateTracker）ではなかった。指示の読み取りの度に走る古いチップの再確認（画面の指紋の比較）が、スマホが揺れて文字の位置や数が変わるたびに不一致と数え、全消し（reading_auto_cleared screen_changed）していた。プレートを追従している間は、この再確認をしない。消すかどうかは追従が決める。
- **携帯の更新方式（reconcilePhone）**:
  - スマホが見えている間は1秒ごとに確認し、安定待ちはしない。
  - メッセージごとの訳を記憶して使い回すので、確認のたびに訳が変わることはない。新しいメッセージだけを訳す。
  - 全部そろってから、現在の位置ですべてのプレートを並べ直し、表示を差し替える（消さない。1枚ずつ後から足すこともしない）。
  - 中身が変わっていなければ何もしない。
- **全件の行き先**: 各メッセージはプレートかパネルのどちらかに出る。出せないものは、理由をつけて phone_message_dropped に記録する。
- **メッセージの割れ方の固定**: 見出し（New message、Messages encrypted、名前）は本文とつなげない。少し離れていても、文の途中で切れた小文字始まりの断片（"my car."）は上のメッセージにつなげる。辞書に new message→新着メッセージ、messages encrypted→メッセージは暗号化されています を追加（"A／& Messages encrypted" も同じ訳になる）。
- テスト: 76件中61件成功、失敗0（15件は条件付きでスキップ）。
- 導入: アプリ（PID 80389）は 00:58:10 から録画中だったので、録画が止まるまで導入を待つ。録画 005810 の携帯の場面（約290秒）での確認も、録画が終わってから行う。

## 2026-12-01 01:20 頃 — 追補6の続き（録画 005810 の携帯の場面で確認、反映済み・目視待ち）
- 録画が 01:16:48 に止まり、検証済みになった後に導入した（録画中でないことを確認してから）。
- 録画 005810 の携帯の場面（291〜313秒の7フレーム）を本番と同じ処理にかけた:
  - 全フレームでスマホと判定された。
  - ただし OCR の揺れ（"cy is andy"、"y jast ask"、区切り位置の変化）で、同じメッセージの文字や割れ方がフレームごとに変わる。文字が完全に一致するときだけ記憶を使う方式では、訳が毎回変わってしまう。
- 対策:
  - 記憶したメッセージとの照合を、語の重なり（Jaccard 0.6 以上、または語の75%以上が記憶側に含まれる）に広げた（matchMemoryKey）。
  - 既知のメッセージと縦位置が半分以上重なる断片は、そのメッセージの一部として扱い、単独では訳さない。プレートも1枚にまとめる。
  - 吹き出しの中の折り返しをつなぐ間隔を、行の高さの 0.7 倍から 0.9 倍に広げた（吹き出し同士の間隔は約1.07）。
- 7フレームで照合すると、最初のフレームで記憶したメッセージに、後のフレームのほぼすべてが対応した（文字の揺れがあっても同じ訳を使う）。
- テスト: 78件中62件成功、失敗0（16件は条件付きでスキップ）。
- 導入済み。アプリ（PID 80389）は動いたまま。新しい内容は次の再起動から有効。

## 2026-12-01 01:51 頃 — 追補7（参考動画と録画3本の全フレーム確認に基づく指示）（反映済み・目視待ち）

1. **字幕プレートを英語字幕の直上・重なりゼロに**:
   - 原因: 録画では、焼き込みのプレートを画面下から5.5%の固定位置に描いていた。そのため英語字幕に必ず被っていた。画面上も、英語が1行から2行に増えると、次の訳が届くまで古い位置のまま被っていた。
   - 変更: 毎回の字幕 OCR で、英語の上端に合わせてプレートの位置を更新する（setSubtitleTop）。焼き込みも同じ計算（plateBottom＝英語の上端＋8px＋画面高さの1.2%）で描く。訳が2行になったら上に伸ばす。最低表示時間は 0.7秒から 2.5秒に上げた（長い訳は文字数に応じて延ばす、最大8秒）。
   - 確認: 録画 004859 の会話フレーム（69秒）に新しい焼き込みを描いた。英語の行（上から約950〜985px）の上に、下端約887pxで離れて載ることを画像で確認した（録画には旧版のプレートが焼き込まれていて OCR できないため、目で確認）。
2. **SDH・音楽・クレジット**:
   - 字幕の入口で落とすもの（isSoundDescription）: ♪や♫を含む行、括弧に囲まれた行（括弧が片方欠けた行も含む）、話者のない効果音の語（urinating、music ends など）。
   - 役職語（Written by／Directed by／Starring／Based on an original idea by など）を含む行は落とす（isCreditLine）。その行があるフレームでは、話者のない行（名前の並び）も落とす。読む表示では、クレジット画面全体を出さない。
3. **誤訳の実例集**:
   - 録画の誤訳18件を例文に追加した（話者名なしで登録）。Poverty Flippers、extraction procedures、high-rise を辞書に追加した。
   - 訳に普通の英単語が残ったら（キー名と固有名詞は除く）、例文なしの別の頼み方でもう1回訳し、残った英単語が少ない方を使う（leftoverEnglish）。
   - 例文の丸写しを防ぐ処理は、入力にその例文の英語が含まれていれば例文の答えを正しいものとして通すようにした（以前は「カル：女の子はみんな夢中なんだよ」が丸写し扱いで「失敗」になっていた）。
   - 実際の字幕17行で確認: 全行が意図どおりの訳になった（例: 食欲がないんだ、また寝小便すんなよ、今日中に決めちゃう？、数日で済むはずだ、出所できるの、ポバティ・フリッパーズ）。
   - 無関係な会話30行での後退の確認:
     - 最初の版（話者名つきの例文）では、ブライアンの行が「ジェイソン：」になった。前の行の返事が混入した例もあった。
     - 例文から話者名を外した。既知の登場人物の話者名は、原文に合わせて出力側で直すようにした（fixKnownSpeakers）。直前の行を文脈として渡すのは、同じ話者が続くときだけにした。
     - 修正後は話者名が安定し、混入も消えた。残る変化は言い回しの違いが中心。悪くなったのは "you almost fucked it" の「ヤる」程度。"Still got ghosted" はどちらの版でも誤訳。
     - 中央値 89ms。
4. **ルールの棚卸し**: docs/rules-inventory-2026-12-01.md にまとめた（矛盾5件、重複3件）。優先順位を data/reading-rules.txt の [優先順位] に書き、読むモードの文脈に入れた: 辞書 > 例文 > 規則、キー名は英語のまま残す、口調は話者に合わせる、固有名詞はカタカナ。
5. 参考の項目は記録のみ。
6. **未訳の表示（検討結果）**:
   - 左上のチュートリアル通知（"You have time ahead of Lucia's release. …"）は画面高さの 0.63〜0.72 にあり、指示チップの左上の監視範囲（上端が0.82以上）より下だったので拾われていなかった（録画 004859 の394秒で確認）。
     - 提案: 監視範囲を上端0.6まで広げる。文の判定（looksLikeInstruction）はすでに通る形なので、変更は小さい。
   - マップのツールチップ（LEROY'S、BARNACLE BEAUTIES など）は、カーソルの移動で内容が次々に変わるので、0.8秒の安定待ちで落ちやすい。
     - 提案: マップ画面ではツールチップの枠を、カーソルが止まったときだけ被せ表示で訳す。店名は辞書に足していく。
   - どちらも未実装で、判断待ち。
- テスト: 80件中63件成功、失敗0（17件は条件付きでスキップ）。
- 導入: アプリ（PID 98395、--capture）が動いていたが録画中ではない（このセッションで録画の開始なし）ことを確かめ、バンドルだけ差し替えた。次の再起動から有効。

## 2026-12-01（火）08:05 — 追補8（今朝の実地失敗。監督が直接実装、d6aea6e＋65c8735）

- P0-1 字幕OCR全死: ワーカープールが例外を投げても完了を刻んでいたためストール検出が発火しなかった。刻印の条件、warm の失敗時リトライ、プールリセット経路を追加。
- P0-2 プレートの他画面漏れ: OverlaySuppression（プレビュー窓の occlusion で抑止）を追加。
- P0-3 キャプチャ切断後の復旧: device を差し替え可能にし、入力の再構築経路を追加。
- P1-1 SELECT/EXIT: navigationLabels の例外（実ボタン記号つきは通す）。
- P1-2 地名の断片化: phoneBlocks の nameJoin。
- P1-3（切れたプレビュー文は訳さない・見出しはプレートにしない）と P1-4（ホーム画面無反応の切り分け）は未実施のまま残った。
- テスト全80件・失敗0。few-shot はアプリが自動同期しないため、repo を編集したら App Support 側へ手動コピーが必要（運用メモ）。

## 2026-12-02（水）20:25 — 追補9（実地失敗5件＋会話選択肢。監督が直接実装、372f6a8）

- TV字幕の大量破棄: 静止画面のメニューゲートがラベルなし文を破棄していた（subtitle_menu_suppressed 18件）。生文判定 looksLikeLiveSentence もゲートを通過させる。
- プレートの他画面漏れ: alignOverlay のフレーム設定を無条件化し、healthTick でも追随。
- ポーズメニューのプレート即消え: menu_cover は画素追跡（MAD）をやめ、フィンガープリント＋TTL 管理に。
- BACK ○ をプロンプト例外に追加。固定訳5件（turn on／watch／feed／game／store）。
- 会話選択肢（HOW YOU BEEN? 等）が候補化されていなかった: dialogueChoiceText と右下選択肢ブロックの経路を新設。
- テスト全80件・失敗0。実地ではスマホ・マップ・バーで不発が続いた（次節の根拠）。

## 2026-12-02（水）21:00 — 追補10（スマホ表示の根本修正＋マップ。監督が直接実装、5b8c448）

- スマホプレートの寿命: 画素MAD追跡（手持ち画面の常時変動で誤消去）を全面廃止し、再検証＋検証時刻＋15秒TTLに統一。消去時は再表示可能にし、手のブレは bounds ドリフト検出で再配置。
- 吹き出し: 大文字で再開する継続も結合（名前行・見出しは結合しない）。名前分割の判定を厳密化。宛名行の分離、区切り行（New message）の除去。訳文末尾の原文残骸を落とす後処理。
- マップ: プロンプト優先の自動読む保留（promptSeenAt）が常時プロンプトで恒常発動し自動読むが starve していた。メニュー画面では保留せず、表示は被せ方式に統一。
- 固定訳9件（ルシアの服2件、take clothes、ピニャ・コラーダ系、マッドスライド系）。テスト全81件・失敗0。実地未検証。

## 2026-12-02（水）21:1x — 追補11（右下プロンプトの取りこぼし。監督が直接実装、fc9e39b）

- KENTON 行: 人物アイコンのOCRノイズ「KF*」が promptCore で落ちず空訳→行ごと消失。端トークン除去に記号含みトークンを追加。
- プロンプト行は訳が空でも原文のままチップを出す（instruction_line_shown_source）。無言の消失をなくす。
- TREASURE HUNTING 行: 会話の話題と語を共有し表示段の字幕照合で除外されていた。字幕除外（候補段・表示段）にプロンプト形状ガード isPromptShaped を追加。固定訳 treasure hunting→宝探し。
- 誤訳修正: Jason "Can't be mad at that." →「怒るわけないだろ」は idiom の取り違え。few-shot に「文句なしだろ。」で1組追加（80組、repo・App Support 両方に同期）。
- テスト全82件・失敗0。実地未検証。

## 監査メモ（2026-12-02（水）、決定事項と実装・記録の突き合わせ）

- 閉じたもの: 受入試験46項目と署名・公証は本人の決定で不要（2026-11-28）。4K（ノート0230）は本人が「忘れてよい」で終了。FEATURES の正訳は「特徴」で確定し固定訳化済み。公開前のコーパス生データ混入確認は完了。
- 残るもの: ①追補7項目6のチュートリアル通知（左上の監視範囲を上端0.6まで広げる小変更。マップのツールチップ側は追補10で対応済み） ②OCRハング箇所の sample 採取による特定は未実施（詰まりはプールリセットで復旧する設計に変わったが、根本原因の同定はしていない） ③話者名のセッションまたぎ揺れ（Stranger 等） ④第4回レビューの P2 群（DiagnosticLogger のキュー上限、コーパス末尾検証、保存MP4の検証など）は受入試験での判定対象が大半で、試験自体が不要になったため棚上げ ⑤録画中の終了時の保存確定（2026-11-28 の終了テスト判定保留）は、その後の運用で録画の保存・検証が繰り返し成功しており実質解消しているが、明示の再試験はしていない。

## 2026-12-02（水）21:20 — 女性話者にマンディとシャーリーを追加（本人の決定）

- 公式資料に裏付けがなく保留していた2人を、本人の決定で女性話者リストに追加。字幕側 PlamoTranslator.femaleSpeakers と、読むモード側 ReadingPrompt.femaleCharacters の両方。話者ラベルの日本語名（マンディ／シャーリー）は名前マップに既にあった。
- 仕組みは従来どおり: ラベルが一致したら、その人物の口調の例文を翻訳直前に差し込む。実地の確認は次のプレイ以降。

## 2026-12-02（水）21:2x — 追補12: OCRワーカーのハング時にスタックサンプルを自動採取（本人の「入念に」指示）

- 直近セッションの実測: 字幕ワーカーと画面ワーカーでタイムアウトが各2回／26分発生しているが、ヘッジ（予備ワーカーが0.35秒で肩代わり）と再起動で吸収され、字幕の欠落は0件だった。詰まりは今も起きるが、画面には出ていない。
- 根本原因は未同定のまま: ハングしたワーカーは毎回サンプルなしで殺されていた。2026-11-28 の手動サンプルで「画面スキャンが Vision の容量枠を保持していた」ことだけが分かっている。
- 対策: タイムアウト時に殺す直前へ /usr/bin/sample でスタックを採取し、診断フォルダに worker-sample-<kind>-<時刻>.txt として保存する（10分に1回まで、最新8件を保持）。ocr_worker_restarted の reason に +sampled が付く。次に詰まったら、そのサンプルで詰まり箇所を同定する。

## 2026-12-02（水）21:3x — 追補13: チュートリアル通知の監視範囲拡大（追補7項目6の残り）

- 左上の監視範囲の上端しきい値を 0.82 から 0.60 へ下げた。チュートリアル通知は上端 0.63〜0.72 にあり、範囲外で一度も拾われていなかった。下端の床（minY 0.58）と文の形の判定は従来どおりガードとして残す。
- 副次効果として、左上に出る目標文（Talk to Andy 等）も同じ範囲で拾われるようになる。実地の確認は次のプレイ以降。

## 2026-12-02（水）21:5x — 追補14: 右下プロンプト帯の拡張（録画 214026 の確認より）

- 録画（6秒、ドニーとのスマホ場面）のフレーム確認: プレートは出るが、長い吹き出しの訳がプレートと右上パネルに割れ、途中で配置と訳文が組み替わる（「Hit em back」が「こっちに戻ってきた……」に化ける再翻訳の揺れ）。「Go get em」と場所カードが1枚に融合（「やっちまえ：釣り小屋」）。右下の SCROLL／BACK ○ には終始チップなし。
- 右下の原因: プロンプト帯（bottomBlocks）の midX 上限 0.85 に対し、スマホ場面の右下クラスタは midX 約0.93 で範囲外。文でもないため looksLikeInstruction も通らず、promptBlocks 経路だけでは着地しなかった。
- 対策: 帯の midX 上限を 0.98 に広げ、buttonPromptAction が通る行を含むブロックも帯で拾う。実地の確認は次のプレイ以降。
- 吹き出しの分割と再翻訳の揺れは未対応のまま残る（次弾）。

### 追補15（2026-12-02（水）夜、録画214221の確認から。私が直接実装）

録画214221（21:42〜21:45、追補13ビルド）の確認所見: マップのツールチップ全文訳・タブ被せ・字幕の直上配置は機能。残件は (1) 右下プロンプト帯の外（追補14で対策済み） (2) 字幕の1行遅れ (3) スマホの短い文（Cool／Package dropped）が無訳 (4) 長い吹き出しの最終行「Kenny.」だけがプレートから漏れて右上パネルへ（「ケニー。」単独表示）。

(4) の原因はコードで確定: phoneBlocks の名前分割が、文末の大文字1語「Kenny.」を名前行と誤認した（isNameFragment はピリオドを許す）。対策: ①名前分割に文末ガードを追加（直前の行が文を終えていないのに行末が終端記号なら、それは前の文の末尾であって名前見出しではない） ②別ブロックで届いた場合の結合側にも同じガード（見出し判定より文末判定を優先）。テスト testAddendum15PhoneTail を追加（1ブロック内・2ブロック跨ぎ・本物の名前見出しの分割維持）。(2)(3) は未対応のまま残る。実地検証は次のプレイまで未検証。「直した」とは言わない。

### 追補16（2026-12-02（水）夜、録画215935の確認から。私が直接実装）

ユーザー報告「ムービー中の携帯のテキストを訳さない」。録画215935（21:59〜22:10、追補15ビルド）とセッションA9117E12のログで切り分け:

- 該当場面はトイレのカットシーン（13:09:29〜13:10:15Z）。手持ちの携帯（ホーム画面＋Reminders通知）は携帯画面として検出されず（reading_screen_rules 自体がこのセッションで一度も発火していない）、通常の自動読む経路に入った。
- その経路の安定ゲート（連続2スキャンのテキスト集合が jaccard 0.6 以上一致するまで読まない）が、カットシーンでは永遠に通らなかった。カメラの揺れと背景文字の変動で集合が毎回ずれ、13:09:29 と 13:09:37 の2回とも waiting_stable で終了。画面OCR自体も混雑で間隔が空き（次のチェックは場面終了後の13:10:15）、携帯のテキストは一度も読まれなかった。バーの場面（13:04:41〜13:06:35）も同じ理由で表示ゼロだった。
- なお同場面の右下プロンプト（SELECT／REMINDERS）とカメラUI（TAKE PHOTO 等）は指示チップ経路で訳されていた。「WASH HANDS」の看板もチップ表示されたが訳が「WASH 手」（HANDS の固定訳のみ）だった。

対策: ①安定ゲートに持続フォールバックを追加。ゲートで待ち始めたテキスト集合と jaccard 0.35 以上で似た画面が6秒以上続いたら、最新のスナップショットを読んでよいことにする（reading_auto_stable_fallback を記録。空画面で待ちはリセット）。②固定訳の同期漏れを解消: wash hands→手を洗う／wash→洗う／coming home→帰宅 の3件は用語集マスタ側に既にあったが Mac 実物と repo data に届いていなかった。両方へ反映（App Support 537→540件、repo 494→497件、書き戻し後の意味一致を検証済み）。③OCRノイズガード: 英字と数字が単語内で混ざる単独断片（DIT1&NOT 等）は読む対象から外す（固定訳ヒット時は除外しない）。ポーズメニュー背後のナンバープレート「DIT1&NOT」が「マジかよ。」と創作訳された件への対策。テスト testAddendum16NoiseBlocks を追加。

字幕の「1行遅れ」に見えた件（録画214221・215935の静止画）: ログの実測では表示遅延は中央値約170ms・最大でも約0.5秒で、静止画は「前の行のプレートが残っている間に次の英語字幕が出た瞬間」を捉えたものだった。設計どおりの挙動（切替中は直前の字幕を残す）で、コードの欠陥ではないと判断し、今回は変更しない。

OCRワーカの詰まり（追補12の自動採取が初めて実地で発火）: 字幕ワーカー（13:04:54Z）と画面ワーカー（13:05:33Z）のサンプルを取得。どちらも Vision のテキスト認識の実行中（VNCRImageReaderDetector 内）で、デッドロックではなく混雑したフレームでの処理遅延だった。字幕はヘッジ（0.35秒で予備が肩代わり、実測476ms）で吸収され欠落ゼロ。画面側は指示スキャンが2回失敗したが自動で復帰した。実地検証は次のプレイまで未検証。「直した」とは言わない。

### 追補17（2026-12-02（水）夜、22:11のクラッシュへの対策。私が直接実装）

追補15ビルド（セッションA9117E12）は 22:11:26 に SIGABRT で落ちていた（GTAOverlay-2026-12-02-221128.ips）。落ちた場所は CaptureSource.restartSessionLocked 内の AVCaptureSession.startRunning で、ObjC 例外（NSException）を投げて終了していた。Swift は NSException を捕捉できないため、例外＝即死になる。直前のログでは 22:11:16 までフレームは正常に流れており、その10秒の間にランタイムエラー通知が再起動を発火させ、セッションの破棄途中の状態で startRunning が例外を投げたと見ている（例外の理由文字列はクラッシュレポートに残っておらず、ここは推定を含む）。

切り分けで確認したこと: セッションの設定変更（beginConfiguration）は全て sessionQueue 上に直列化されており、別キューとの競合の形跡はない。macOS には iOS のようなセッション中断（isInterrupted）の概念自体がない（コンパイルエラーで確認）。残る既知の例外条件は「入力デバイスが既に消えている状態での startRunning」と「入力が無いセッションの startRunning」。

対策: restartSessionLocked の冒頭（入力の組み直しの後）で、映像入力のデバイスが未接続なら開始を見送り（capture_restart_deferred / device_disconnected）、入力が空でも見送る（no_inputs）。見送った場合はデバイス監視と2秒間隔のヘルスチェックが状態の回復後に再試行する。見送り理由が変わらない間はログを繰り返さない。通常状態（デバイス接続済み・入力あり）の経路は従来どおり。テスト全84件・失敗0。

正直な位置づけ: 22:11 の例外がこの2条件のどちらだったかは確定できない。例外で即死する既知の入口を塞ぎ、次に同じ場面が来たら見送りとしてログに残るようにした、という対策である。再現条件が組めないため実地検証は「次にプレイ終了まで含めて落ちないか」で判定する。「直した」とは言わない。

### 追補18（2026-12-02（水）夜、録画の破損対策。私が直接実装）

21:53開始の録画（FreeCapture-2026-12-02-215333.mp4、1.7GB）が再生できない状態だった。本人から「録画が破損していて見せれない」との報告。ffprobe で確認すると moov atom not found — 通常のMP4はインデックス（moov）を録画終了時に書くため、途中でプロセスが死ぬと映像データが残っていても再生できない。この録画の最中に、追補15の反映のための再起動で私がアプリを終了させていた。つまり破損の原因は私の再起動である。この録画には刑務所への迎えのムービーが入っていた（セッションE0572999のログで確認）。映像データ（mdat）自体はファイルに残っているが、復旧ツール（untruc）の入手がこの環境ではできず、今夜の復旧は果たせなかった。ファイルは復旧の可能性を残して保持する。

対策: CaptureRecorder の AVAssetWriter に movieFragmentInterval（5秒）を設定し、フラグメント化MP4で書くようにした。フラグメント化されたファイルは、プロセスがどう終わっても、最後に完了したフラグメントまでが再生可能な形でディスクに残る。22:11のようなクラッシュで録画が丸ごと失われることもなくなる。テスト全84件・失敗0。

運用の変更（私の手順）: アプリの再起動を行う前に、最新のセッションログで録画中（recording_started に対して recording_stopped が無い）でないことを必ず確認する。録画中は再起動しない。

実地検証は次の録画まで未検証。「直した」とは言わない。

追記（同夜）: 破損した録画は復旧できた。復旧ツールは untrunc（anthwlock 版。綴りは untruc ではない）。Mac の Homebrew ffmpeg は 9.0.2 で新しすぎるため、Makefile の untrunc-81 ターゲットで内蔵 ffmpeg 8.1 と一緒にビルドした。参照ファイルに 215935 を使い、215333_fixed.mp4（5分40秒、パケット26,038件）を生成。ffprobe で再生可能を確認した。一部区間（t=148・164・168秒付近）はデコード不可のまま残る。

同じく同夜、復旧した録画とセッションE0572999のログで、本人が指摘した「ムービー中に浮かんでいたルシアのメッセージ」を特定した。帰りの車内でジェイソンが掲げたスマホに出た「So, you still driving that piece of shit car?」で、画面に出た 21:56:24 から訳プレートの表示（21:56:44）まで約20秒かかっていた。安定待ちゲートと、スマホ画面として判定されるまでの遅れが重なったもの。訳自体は最終的に表示されたが、長く無訳のままだったという本人の指摘は正しい。追補16の持続フォールバック（6秒）で短縮される想定だが、この場面での実地再検証はまだ。「直した」とは言わない。

## 追補19（2026-12-02（水）夜、コミット84c60ca）: 浮遊メッセージカード

本人が参考動画のスクリーンショットで示した本当の対象は、車内のスマホではなく、酒場のカットシーンで画面中央に浮かぶメッセージカードだった（ルシア「Hey babe! This my new number – Lucia Caminos.」）。本人の録画215935の t=473 でも同じカードが無訳のまま写っているのを確認した。読む経路は会話中は自動表示しない設計で、このカードは字幕帯でもスマホでもないため、どの経路にも乗らなかった。

対策：instruction スキャン（0.5秒間隔、会話中も動く）にカード検出を追加した。形は厳密に限定する：既知の登場人物名が見出し行、本文は文の形をした1〜3行、末尾の署名行は任意、画面中央帯のコンパクトなブロック。2回連続で見えたら、カードの上にそのまま訳のプレートを被せて表示する（参考ソフトの表示方式と同じ）。寿命はメニューの被せ表示と同じくフィンガープリント再検証＋15秒TTLが持ち、会話字幕では消さない。検出は messageCardBlocks（単一ブロック形と2ブロック形）、表示は handleMessageCard、ログは message_card_detected / message_card_displayed。テストは testAddendum19MessageCard を追加し、全85件・失敗0。ビルド・push・再起動済み（セッション3906F0F1）。実地検証は次のプレイまで未検証。「直した」とは言わない。

## 追補20（2026-12-03、データ修正のみ）: ジョーイの「Y'ello」が「イェロ」になる誤訳

- 発端: 2026-12-03（木）14:0x、本人が「今までの字幕翻訳の中でおかしなところは修正できてる？イェロとか」と指摘。全セッションログを走査して特定した。
- 実測: 2026-12-02のプレイで3回表示されていた。"Joey: Y'ello, Joey's."→「ジョーイ：イェロ、ジョーイのだ。」（F12D97D2）、"Joey: Y'ello. Joey here."→「ジョーイ：イェロ。ジョーイだ。」（894A26F4）、"Joey: Y'ello. This is Joey."→「ジョーイ：イェロ。ジョーイだよ。」（08AB9B32）。Y'ello は電話に出たときの挨拶（hello の崩れた形）で、カタカナ転写は意味を成さない。これまでの誤訳修正バッチには入っておらず未対策だった。
- 対策: few-shot に3組追加。当初「ジョーイ：もしもし、ジョーイだ。」としたが、同日14:07に本人が「対面の時も使っているのでは？だとしたら『よぉ』」と指摘。ログ上の3件はいずれもジェイソンが車の回送を電話で頼む場面で、対面使用はログでは裏付けが取れなかったが、「よぉ」なら電話・対面の両方で成立し、人物の砕けた挨拶という性質にも合うため、本人の案を採用して3組とも「ジョーイ：よぉ、ジョーイだ。」に差し替えた。repo data/fewshot.json と App Support の fewshot.json の両方へ同期済み（80組→83組、書き戻し後の再取得で一致を検証）。few-shot は起動時に読み込まれるため、反映は次回アプリ起動時。git のコミットは Mac 操作チャンネルが mightyCode 作業で使用中のため保留（次にターミナルが空いた時に data/fewshot.json と本節をまとめてコミットする）。
- 実地検証は未実施（次にジョーイの電話場面が出たときに判定）。「直した」とは言わない。

## 追補21（2026-12-03）: 設定画面が「スマホ／本」に誤判定される問題と、今夜の字幕誤訳5件

- 発端: 2026-12-03（木）21:19、本人が設定画面（GAMEPLAY）の写真とともに「メニュー画面酷い」「操作しづらすぎ」「お手本渡したのにこれ？」。同日21:2x「今日の訳も酷い」。
- ログ実測（セッション B3E213B1）: reading_layout は menu_cover 1回に対し phone_plates 5回。book_view_started も繰り返し発火。instruction_displayed は当初の2分で30件。reading_screen_rules は phone=false／system=true／purple=true を記録しており、画面規則側は「システム画面」と正しく判定していたが、別の経路が上書きしていた。
- 原因（コード確定）:
  1. applyScreenRules のテキスト手がかり経路（PhoneCues.isPhone＋estimatedRect）が紫いシステム画面でも有効で、設定項目「Camera」が PhoneCues の見出し集合に単独一致してスマホ確定。左カラムが estimatedRect の形（幅45%以下）に収まり、設定画面が phone_plates で描かれた。phone_message_dropped 19件、DISPLAY／LOADOUT／RUN 3 の空訳もこの経路の産物。
  2. bookMode の条件に (screen.system && analysis.purple) があり、紫い画面はすべて「本」扱いになっていた。2026-12-01の決定（メニュー・設定は原文の上に被せて置き換え表示）とは矛盾する振り分け。
  3. scanForInstruction にメニュー表示中の抑制がなく、メニュー項目が指示チップとして二重に表示された（複数候補を連結したチップがプレートの上に重なった）。
- 対策（main.swift／ScreenAnalysis.swift）:
  1. 紫い画面ではテキスト手がかりでスマホと断定しない（画像判定＝明るい縦長矩形は引き続き有効）。
  2. PhoneCues のホーム画面アプリ名（notifications／reminders／calendar／camera／gallery）は単独では根拠にせず、2種類以上の同時出現を必須にした。メッセージ系の見出しと SEND＋SCROLL／BACK の組は従来どおり。
  3. bookMode から紫条件を削除し、本の判定は isBookScreen のみとした。
  4. menuScreenActive の間は指示チップを出さない（空候補を渡し、既存チップの消去経路は生かす）。背止めとして、連結した候補が6行を超えたら画面とみなして表示しない（instruction_skipped_tall）。
- テスト: ScreenAnalysisTests に testAddendum21SettingsScreenIsNotPhone を追加。既存 testAddendum3TrackingAndAnchors の「5 Notifications」単独アサーションは新仕様（2件同時）に合わせて変更。全86件・失敗0・17件スキップ。あわせて testNote1025DataFiles の few-shot 件数（160→176）と末尾ペアのアサーションを、追補20＋下記5件の追加に合わせて更新した。
- 今夜の字幕誤訳5件（セッション B3E213B1、酒場の場面の字幕72行から特定）: few-shot に追加し、repo と App Support の両方へ同期（83組→88組）。反映は次回アプリ起動時。
  - "Lori: I can see why he got hung up on you, even with all the drama..." → 表示は「あんたに絡まれたのか分かるわ」（hung up on you＝夢中の取り違え）→「ローリ：あれだけ揉めても、あいつがあんたに夢中になるのも分かるわ。」
  - "Lucia: You enjoy yourself. I'm gonna take this outside." → 表示は「これを外に持っていくから」（電話を外で受ける場面）→「ルシア：楽しんできて。私は外で出るから。」
  - "Cal: Oh, you know, just checkin' out the field." → 表示は「畑の様子を見てるだけだ」（出会い系文脈の the field を畑と訳した）→「カル：ああ、ほら、相手を物色してるだけだ。」
  - "Cal: I'll tell you what, rich divorcées," → 表示は「金持ちの離婚屋ってやつさ」（divorcée＝離婚した女性）→「カル：まあ、金持ちのバツイチ女ってやつさ。」
  - "Brian: Hello... You must be the lady of the hour. Lucia, right?" → 表示は「今お呼ばれの女性のようだな」（lady of the hour＝今日の主役）→「ブライアン：やあ……今日の主役は君だな。ルシアだろ？」
- 実地検証は未実施（次のプレイで、設定画面が menu_cover のまま安定するか、チップが出ないか、誤訳5件が再現したときに直っているかで判定）。「直した」とは言わない。

## 追補22（2026-12-03）: メニューが「操作すると消える」問題と設定ラベルの固定訳

- 発端: 追補21の反映直後、本人が「英語のままって言って英語を出し始めたぞ。セリフで」「訳の放棄もあるね」と報告し、続けて最新録画 214218（84秒）の確認を指示。
- 録画の実地所見（フレーム6点を確認）: ①設定 GAMEPLAY／DISPLAY 画面、ポーズメニュー、マップ画面は、大半の時間プレートもチップも一切出ていない（英語のまま）②ブリーフの会話履歴画面はプレートは出るが上部タブにチップが重なって潰れ、訳のある行と英語のままの行（Aviator: Psh. 等）が混在し、字幕プレートと読むプレートが重なっていた ③追補21の誤判定（スマホプレート・本表示）は出ていない。
- ログ裏付け（セッション 6D6DD721）: "GAMEPLAY DISPLAY" は訳が原文そのまま返り英語で表示、"Aim Assist Strength" は3回とも空訳で破棄、"GAMEPLAY"／"DISPLAY" 単独行も破棄。instruction_displayed は設定画面でも14件出ており、instruction_skipped_menu と同じ秒に発火している＝メニューゲート（連続2スキャンのフィンガープリント一致が条件）がスクロールで点滅していた。
- 原因: ①短い設定ラベルを Plamo 0.8B が訳せず、空か原文エコーを返す ②読む表示の安定ゲート（連続2スキャンで jaccard 0.6）が、スクロールで項目が入れ替わるメニューでは永遠に通らない。通過しても翻訳に数秒かかり、次のスクロールで消える ③チップ抑制が点滅する時限ゲートだけに依存していた。
- 対策:
  1. 設定・UIラベル25件を固定訳に追加（gameplay→ゲームプレイ、display→表示、aim assist strength→エイムアシスト強度、hold assist→長押しアシスト、brightness calibration→明るさ調整、dismemberment→四肢切断、targeting→照準、movement speed→移動速度 等）。App Support は 741→766件、repo data は 497→522件。既存キーは上書きなし、書き戻し後の再取得で完全一致を検証。
  2. チップ抑制に画面規則側の system フラグを併用（lastSystemScreenAt／systemScreenRecent、5秒）。時限ゲートが切れている間もシステム画面ではチップを出さない。ログの instruction_skipped_menu に system フィールドを追加。
  3. 安定ゲートのしきい値をシステム画面だけ 0.6→0.35 に下げ、スクロール中でも読みが始まるようにした（stableThreshold）。
- 実地検証は未実施（次のプレイで、設定をスクロールしながらプレートが追随するか、ラベルが固定訳で出るか、チップが漏れないか）。「直した」とは言わない。

## 追補23（2026-12-03）: 携帯の表示が読みづらい問題（チップの二重表示・一覧の結合・話者名の誤付与）と Fleeca の表記統一

- 発端: 本人が新ビルドで録画2本（215930／215949）を撮り「携帯の訳の表示見づらい事この上無い」「最新の録画にある」と報告。続けて「フリーサがフリーカだったり」「会話の訳はぎこちない」。
- 録画とセッション C6C784D5 のログで確定した携帯の問題:
  1. **指示チップが携帯の文面を二重に訳して出す**: 会話画面の文面（Lucia のメッセージ）が instruction 経路でも訳されチップ化し、本人が一覧へ移動した後にチップが一覧の上に残った（録画A t=2.2秒の上部プレート）。ログでも instruction_displayed が携帯の文面で4回発火。
  2. **一覧の行が結合される**: "Suggested\nLucia\nTired af..." と "Messages\nRusty Anchor\nGot it..." が1ブロックのまま訳され、見出しごと訳したプレートが複数行にまたがった（「おすすめ：…」「メッセージ：ラスティ・アンカー 了解。……はないよ……」）。
  3. **話者名の誤付与**: 一覧画面なのに contact が選択行の Donnie に決まり、Andy の行のプレートに「ドニー：」が付いた。
  4. 会話画面自体のプレート（phone_plates）は動作していた（12:59:16、2プレート）。
- 対策:
  1. 携帯画面では指示チップを出さない（lastPhoneScreenAt／phoneScreenRecent、5秒保持。画面規則の phone フラグに連動。新ログ instruction_skipped_phone）。
  2. isPhoneSeparator に一覧の見出し（messages／suggested／recent／conversations／chats／inbox／contacts／favorites 等）を追加し、行ブロックから見出し行を落とす。テスト testAddendum23PhoneListHeadings を追加。
  3. presentReading の携帯分岐で、名前で始まるブロックが3件以上なら一覧画面とみなし contact を付けない（各行の名前は panelLine が自前の名前で付ける）。
- **Fleeca の表記統一**: 用語集（本人のマスタ）では「フリーサ銀行」（"fleeca bank"→フリーサ銀行）だが、単独の Fleeca は辞書に無くモデルが「フリーカ」と出していた（字幕 13:03:53、地図ラベル "Fleeca - Key Lento" 13:04:39）。フリーサに統一: 辞書に "fleeca"→フリーサ を追加（App Support 767件／repo 523件／VM additions 506件）、PlamoTranslator のカタカナ補正表に フリーカ→フリーサ を追加（字幕・読む両経路のモデル出力を矯正）。
- 副次所見: 録画 215930 は記録中に recording_error（-11800／-16341）で失敗したが、フラグメント化のため先頭7秒は再生可能だった。原因は未特定（1回のみ）。
- 実地検証は未実施（次のプレイで、携帯の会話・一覧でチップが混ざらないか、一覧のプレートが行ごとに収まるか、Fleeca がフリーサで統一されるか）。「直した」とは言わない。
- 追補23フォローアップ（同日）: 本人の「会話の訳はぎこちない」を受け、今夜の字幕で実際にぎこちなかった1件を few-shot に追加（88組→89組）。ルシア "There's a Fleeca off the Highway." が「ハイウェイからフリーカが来てるわ」（off の誤読＋表記ゆれ）と出ていたのを「ハイウェイ沿いにフリーサがあるわ」に。テストの件数・末尾ペアのアサーションも追随。会話のぎこちなさ自体は 0.8B の天井が主因で、観測した誤訳を1件ずつ潰す運用は継続する。
- 追補23フォローアップ2（同日）: 本人が「マッティアの発言を途中で訳を放棄してた」と指摘。セッション B3E213B1 のログを全件確認したところ、マッティアのセリフ86行は全て表示されており、行単位の欠落は無かった。一方で "Mattia: Thanks for looking out for my girl when she was in that place."（OCRでは2行に折り返し）の訳が「あの……彼女があの……にいた時、気にかけてくれてありがとな。場所。」と途中で崩れ、末尾に「場所。」が残っていた（折り返し行をモデルが繋げられなかった）。この行を few-shot に正解例として追加（89組→90組、「マッティア：彼女があそこにいた時、面倒を見てくれてありがとな。」）。テストの件数（178→180）と末尾ペアのアサーションも追随。同セッションで translation_shown_untranslated（Plamo が日本語を返せず原文のまま表示）は2件（ルシアの "a nine month government job" の行と OCR ゴミ行）。実地検証は未実施。「直した」とは言わない。

## 追補24（2026-12-07）: 画面OCRワーカーのメモリ肥大（約1.1GB/分）で画面がカクつく問題

- 発端: 本人がプレイ中に「今すごい画面がカクついてる」と報告（10:44、セッション 8CAF7492、録画中）。
- 切り分け: 画面OCRワーカー（PID 6594）の RSS が起動16分で **8.28GB** に達し、スワップ使用 5.53GB が全体を圧迫していた（WindowServer 49%、メイン約100%＝内訳は録画書き込みスレッドが中心）。字幕ワーカーは約1.23GBで安定。ワーカーを終了するとプールが自動で新しいワーカーを起動し、スワップは 2.67GB まで低下したが、新ワーカーも **約1.1GB/分** で増大を再開（1.14GB→5.15GB、約3.5分）したため、肥大は画面OCR経路のリークと確定した。
- 原因: ワーカーの受信ループ（runOCRWorker）が autoreleasepool の外で回り続けていた。Vision／CoreGraphics が返す autorelease 対象は通常 RunLoop が回収するが、このループは RunLoop に戻らないため、リクエストごとに蓄積し続けていた。画面ワーカーは全画面（1080p）の画像を高頻度で処理するため増大が速く、字幕ワーカー（小さな帯・低頻度）は遅かった、という観測とも一致する。ScreenOCR／SubtitleOCR 側にキャッシュ等の保持は無い。
- 対策:
  1. ワーカーの1リクエスト分を serveOCRWorkerRequest に切り出し、ループ側で毎回 autoreleasepool で包むようにした。
  2. 保険として、親側（OCRWorkerClient.send）が成功した recognize のたびにワーカーの実メモリ（proc_pidinfo）を確認し、2.5GB を超えたら計画入れ替えをする（rss_recycle を onRestart に記録。失敗ではないので入れ替え予算は消費しない）。
- 応急措置（同日、修正ビルド前）: Mac の /tmp に番人スクリプト（gta-worker-watchdog.sh、画面ワーカーの RSS が 3GB 超で TERM）を常駐させ、プレイと録画を止めずにしのいだ。修正ビルドの検証後に停止済み。
- 配備時の注意（再発防止）: 署名は SSH／asuser のセキュリティセッションからは行えない（"Local Factory Local Signing" はログインキーチェーンにあるが、どちらのセッションでも codesign が errSecInternalComponent になる）。Terminal.app の実セッションで build-app.sh を実行すると正しく署名できる。ad-hoc 署名のビルドを配ると TCC 許可がリセットされるので絶対に配らない。また、ロックされた "Harness Development" キーチェーン（中身0件）が検索リストにあると find-identity が解錠ダイアログを出す。
- テスト: 全87件・失敗0。
- 実地検証: 修正ビルドを配備して再起動（セッションは新規、画面ワーカー PID 20422）。キャプチャ稼働下で約3.5分間、画面ワーカーの RSS は **1.14GB→1.13GB と横ばい**（修正前は同条件で約1.1GB/分の増大）。rss_recycle の発火なし、ワーカーの入れ替わりなし。カクつき自体の体感改善は本人の確認待ち。

## 追補25（2026-12-07）: UI画面の開き際のチップ漏れ・断片訳プレートの除去・OCRログからの誤訳マイニング

- 発端: 本人が録画3本を確認し「ATMで最悪」と指摘。セッション 8CAF7492／78248716 の診断ログと録画フレームで裏取りした。
  - 銀行アプリ（BuckMe）表示直後の約7秒間、メニューゲートが噛む前に広告文が指示チップとして4回表示され（01:53:33–38）、読む表示のプレートと二重になっていた。ゲートは2回連続の同一フィンガープリントで噛むため、画面が開いた直後は構造的に漏れる。
  - スマホのチャットでも、スマホ判定が立つ1秒前に会話文がチップ化した（78248716、02:07:24）。
  - ATM画面では読む経路が断片的なOCRから「調整 DE」「調整 DO」という訳を生成してプレート表示した（02:08:31／35）。意味を成さない断片訳はプレート自体がノイズ。
- 対応（main.swift）:
  1. 指示ゲートに「現在のフレーム」基準の2ガードを追加。①PhoneCues.isPhone（現在のフレームの手がかり。ラッチの5秒保持より前に効く）②中央クラスタ抑制: 画面中央（midX 0.25–0.75、幅0.5以下）にテキストブロックが6個以上密集している場合はUI／文書画面が開いているとみなし、中央の候補をチップ化しない（隅のプロンプトは従来通り）。抑制は instruction_skipped_phone（current_frame）／instruction_skipped_cluster として記録する。
  2. presentReading の入口で断片訳プレートを落とす（isGarbageTranslation）: 訳が8文字以下で、日本語が4文字以下かつ大文字ラテン文字の2文字以上の連なりを含む場合は失敗訳として表示しない（reading_plate_dropped に記録）。「$7,622 最高」やブランド名（BuckMe 等）は落ちないことを条件式で担保した。
- 誤訳マイニング（本人の提案で恒常化）: 診断セッションログには detected（原文）→ displayed（表示訳）の全ペアが残る。これをプレイ後に回収して通読し、誤訳を few-shot の正解例として追加する運用にした。当日分は2セッション195件を通読し、明確な誤訳24件を few-shot に追加（90組→114組、テストの件数・末尾アサーションも追随）。主なもの: discharged の文脈での set me up with one→「一人に決めようとした」、my girl→「娘」、You served→「接客」、credit→「手柄」、stickups の未訳と取り違え、never really had it to myself の意味反転、talked at my tits→「胸を揉まれてた」、Hit me→「殴れ」、check in→「受付」、I'll get it→「もらうよ」等。ペア一覧は手元の review-2026-12-07/pairs-2026-12-07.txt に保存。
- テスト: 全87件・失敗0。ビルドは VS Code ターミナル（GUIセッション）で署名し配備、セッション F386FD62 で capture_start の video_auth=3 を確認。コミット 85b962e を push 済み。
- 未検証: チップ漏れ2ガードと断片訳フィルタの実地効果は次のプレイでの確認待ち（ゲート抑制のログと録画で裏取りする）。few-shot 24件の効果も同様に次回プレイの字幕で確認する。

## 追補26（2026-12-07）: 返信の2択が1枚のプレートに潰れる問題と「雪代」

- 発端: 本人が追補25ビルドでプレイし「メッセージの2択を選択できない。何書いてるか読めない」「雪代？なにそれ」と報告。録画 114455 とセッション F386FD62 のログで裏取りした。
  - スマホのチャットの返信候補2つ（"On my way" / "Yeah I'll be by"）が、あるスキャンで1ブロックに潰れて読まれ、片方のキーを引き継いで **1枚のプレートが両方の吹き出しを覆い、片方の訳（「ああ、行くよ。」）だけを表示**した。次のスキャンではプレートが消えて英語のままになるなど、選択肢が読めない状態だった。
  - "For the snow. Money's in the mailbox." が「雪代。郵便受けに金が入ってる。」に（02:44:45）。snow は麻薬の隠語（slang.json に "Snow → コカイン" の context 付きエントリがある）だが、読む経路の Plamo はヒントを使い切れず「雪＋代金」の造語にした。訳は phoneMemory に残るため、その後も表示され続けた。
  - ついでに同セッションの誤訳2件: "Package dropped" → 「荷物が落ちた」（届けた、の意味）、"On my way" → 「途中で」（断片訳）。
- 対応:
  1. showPhone のキー引き継ぎ（OCRが吹き出しを分けて読んだ断片を既知メッセージに寄せる処理）にガードを追加: 引き継ぎ先の記憶テキストより **語数が多いブロックは引き継がない**（断片ではなく複合ブロック）。複合ブロックは無訳として落とされ、選択肢はそれぞれの吹き出しのプレートで表示される（潰れたスキャンでは英語のまま＝読んで選べる）。
  2. reading-terms に固定訳4件を追加（リポジトリと App Support の両方）: "for the snow. money's in the mailbox." → 「ブツの代金だ。金は郵便受けに入ってる。」、"package dropped" → 「ブツは届けておいた」、"on my way" → 「今向かってる」、"jason, need you down at the marina." → 「ジェイソン、マリーナまで来てくれ。」
  3. phoneMemory はメモリ内のみのため、アプリ再起動で「雪代」を含む旧訳は消去済み。
- テスト: 全87件・失敗0。ビルドは VS Code ターミナル（GUIセッション）で署名し配備、セッション 05BD4E7A で capture_start の video_auth=3 を確認。コミット f0041f8 を push 済み。
- 配備時の事故と対処: 追補25 のビルド時に root 権限で作られた .build/out の中間ファイルが残り、今回のリリースビルドが "Operation not permitted" で失敗した。sudo で .build/out を削除して再ビルドし解消。**今後、ビルド系スクリプトを root コンテキスト（sudo launchctl asuser 等）で実行しない**（asuser は実質 root で動く場合がある）。
- 未検証: 2択の表示が直ったかは次のプレイ（同じチャット場面）での確認待ち。phoneMemory の再翻訳で固定訳が効くかは、その場面の reading_block_translated ログ（fixed_lines）で裏取りできる。

---

## 追補27（2026-12-07（月）夜）: キャプチャ白画面と字幕全滅の再発防止

### 発生した2件

1. **キャプチャ白画面（21:18:53〜21:36）**: few-shot +27組を入れた再起動（21:17:23）で
   pkill のパターンが旧メインに当たらず、新旧2インスタンスが同時にボードを掴んだ。
   旧を kill した約90秒後に映像が止まり、以後はアプリ・QuickTime とも
   「操作を完了できませんでした」で開始直後に失敗し続けた。デーモン再起動・
   ボードの完全な電源断でも復旧せず、Photo Booth が一度映像を開いた直後から復旧。
   固まった層の特定はできていない（当時の capture_runtime_error は文言のみで
   コードを残していなかった）。引き金が二重起動＋配信中の強制終了であることは
   時系列からほぼ確実。
2. **字幕の全件未訳表示（21:38〜21:47）**: キャプチャ復旧後に字幕をオンへ戻すと
   翻訳が全件 HTTP 400 で失敗し、英語のまま表示された。サーバーのエラー本文を
   直接読んで確定: 字幕プロンプト（few-shot 143組＋テンプレート）が **4,677
   トークン**、Plamo サーバーのコンテキストは起動引数 `-c 4096` で超過していた。
   few-shot が 116 組→143 組に増えた時点で潜在化し、字幕を再び使うまで顕在化
   しなかった。

### 対策（実装・配備・検証済み）

- Plamo サーバーのコンテキストを `-c 4096` → `-c 16384`（PlamoTranslator.start）。
  配備後の実測: プロンプト 4,679 トークンで正常応答、字幕は日本語で表示
  （display_latency 233〜317ms、平常域）。
- `TranslationError.badResponse` がサーバーのエラー本文（error.message）を
  運ぶようにした。今後は「HTTP 400」だけでなく理由が診断ログに残る。
- `capture_runtime_error` の診断に NSError の domain / code を追加。文言だけでは
  層が特定できないという追補27-1 の教訓から。
- テストに番人を追加（testNote1025DataFiles）: few-shot のメッセージ数が 800 を
  超えたら失敗させる。286 件 ≒ 4,677 トークンの実測から、800 件 ≒ 約13,000
  トークンで 16,384 の内側に収まる計算。
- 運用手順の変更（監督側）: 再起動は pkill のパターンに頼らず、対象 PID を
  特定して kill → 全プロセスの消滅を確認 → 起動、の順を厳守する。
  インストールは既存バンドルへの `cp -R` 上書きをやめ、削除してから ditto で
  入れる（21:46 に cp -R のマージで署名ページが壊れ、起動時 SIGKILL
  （Code Signature Invalid）のクラッシュレポートが3件出た。再インストール後は
  codesign --verify --deep --strict 通過を確認してから起動）。
- 残存する既知の癖: サーバー起動直後の最初の1行だけ、応答が日本語にならず
  未訳表示になることがある（21:47:55 の id=1 で観測、試行2回とも失敗し表示は
  英語のまま。以後の行はすべて正常）。コールドスタート時の一過性として記録し、
  実地で再発が続くようなら初回リクエストの扱いを見直す。

## 追補28（2026-12-08（火）、12-07セッションのログ・録画レビューを受けた誤訳修正）

12-07夜のセッションCA23E683（〜23:00 JST）と録画12本のレビュー（誤訳候補約60件、視認性の問題4本）を受け、明確な誤訳をデータで修正した。アプリ本体の変更はなく、反映は次回起動時。

- few-shot に19組追加（143→162組）：意味の反転3件（Stay on him!／Almost outta here!／Better. Not good.）、checks（点検）／plug（売人）／hex key（六角レンチ）／bushwacker（カクテル名）／bag（稼ぎ）等の文脈訳、Patron→「客」の対抗例2組（P.O.→保護観察官の過剰適用で11件発生していた）、Final Chapter（クラブ名）の話者名保持、It's my P.O. の修正など。
- reading-terms に41件追加（repo 530→571、App Support 1014→1055）：REVOLVER→リボルバー等の武器店誤訳（革命／カーマイン／不滅／樽）、ルアー系、ATM の Withdraw→出金、MINOR PARTS→小物パーツ、空訳だったラベル類（RANGE→射程、MODS→改造、DEFUSE→解除 等）、麻薬スラング（perico／yayo→コカイン、mota／mary jane→マリファナ 等）。既存キー「wear」は既存値「着る」を保持（上書きなし）。
- テストのアサーションを324メッセージに更新し、swift test 全87件・失敗0。コミット 75db656、push済み。
- 未対応（コード側の課題として継続）：読む表示の空訳の残り（フッター複合行など）、訳文への文字化け・異言語トークン混入のフィルタ、プレート同士の重なり（12-03録画）、雑誌表示の行重なりとブロック切断、下部中央の操作プロンプト（Talk to Brian）の取りこぼし。いずれも実地の目視確認が取れるまで「直した」とは言わない。

## 追補29（2026-12-08（火）、訳文への異物混入フィルタ）

セッションCA23E683で表示された訳文の文字化け・異言語混入（U+FFFD「ビー���・マシン」、ベトナム語「lại」「Ạ購入済み」）への対策。原因は containsForeignScript がラテン拡張追加ブロック（0x1E00–0x1EFF、ベトナム語の声調付き合字が住む範囲）を明示的に許可していたことと、U+FFFD が非アルファベットのため検査をすり抜けていたこと。Gemma経路は同検査自体が無かった。

- PlamoTranslator.containsForeignScript：U+FFFD を混入として検出、0x1E00–0x1EFF の許可を撤廃、一般ラテン範囲内のベトナム語固有の基底文字（Đ đ Ơ ơ Ư ư）も検出対象に追加。
- PlamoTranslator.requestTranslation の Gemma 分岐：日本語チェックに加えて同検査を通らない出力を採用せず、Plamo 経路へフォールバック（診断 gemma_fallback / reason: foreign_script）。
- main.swift isGarbageTranslation：混入訳は長さによらずプレートを出さない（従来は8文字以下の断片のみ）。
- テスト testForeignScript に実例5件を追加。全87件・失敗0。署名ビルド（DR leaf 一致）→ rm＋ditto で入れ替え、codesign --verify 通過。コミット b32c07e。
- 実地の確認（混入訳が表示されなくなること）は次のプレイでログ確認するまで未検証。

## 追補31（2026-12-08（火）、雑誌ブロックの切断と本ビューアの透け）

セッションEEF80AF6の雑誌記事で、ブロック2件の後半が欠落していた件と、表紙ビューの読みにくさへの対策。録画フレーム（201308、t1552）を再確認して切り分けた。

- 切断の原因は2段重なっていた。①読む経路のトークン上限が「原文の文字数＋32」で、日本語出力には不足し、長いブロックが単語の途中で切れていた（11:39:25のブロック）。上限を「文字数×1.6＋64、上限1024」に引き上げ。②単位訳の行数が原文と合わない場合の行ごと再訳で、1行でも失敗すると残りの行が無言で落ちていた（11:39:19のブロックは5行中2行だけ表示）。失敗した行で打ち切らず、単位訳で穴埋めし、最後まで埋まらない行は原文のまま出すよう変更（省略なしの原則）。
- 表紙ビューの「行の重なり」の主因はレイアウトではなく透けだった。本ボックスの背景 alpha 0.9 では、背後にあるゲーム側のテキストパネル（同じ内容の英語）が読み取れる濃さで透け、日本語と衝突して見えた。alpha を 0.97 に引き上げ。
- 「本文」の二重表示は、ゲーム側パネルが BODY COPY を2回載せているのが元で、訳語の問題だった。辞書の既存エントリ "body copy"→「本文」を「ボディ・コピー」に修正（雑誌名のため。既存値の上書きは誤訳修正として実施し、ここに明記）。あわせて "beast mode"→「ビーストモード」、"america's fittest bodybuilding magazine"→「アメリカ最高のボディビル雑誌」を追加。
- テスト全88件・失敗0（トークン上限の回帰テストを追加）。署名ビルド（DR leaf 一致）→ rm＋ditto で入れ替え、codesign --verify 通過。
- 実地の確認（記事ブロックが最後まで出ること、透けが消えること）は次のプレイの録画・ログで確認するまで未検証。

## 追補32（2026-12-08（火）、下部中央の文脈プロンプト「Talk to Brian」）

2026-12-07（月）21:52の実地報告「Talk to Brian が訳されていない」への対策。録画214806の254秒フレームで切り分けた。

- プロンプトは画面下部中央（Vision座標で minY 0.028・maxY 0.053・midX 0.50）。フレームへのOCRプローブで、Vision自体はこのテキストを読めることを確認した。下部帯の位置条件も通過する。落ちていたのは形状判定で、単語数3のため looksLikeInstruction（4語以上）を通らず、大文字でないため buttonPromptAction を通らず、ボタングリフも隣に無いため、どの候補にもならなかった。
- 新しい判定 contextPromptAction を追加し、下部帯の候補条件に加えた。形は「1行・2〜5語・文頭が既知のプロンプト動詞・センテンスケース（全語大文字始まりの地名型は除外）・コロンなし・末尾ピリオドなし」。字幕行との照合による除外は従来どおり効く。
- テスト全89件・失敗0（形状の回帰テスト9件を追加。あわせて追補31の辞書変更に合わせ testNote0233Terms の BODY COPY 期待値を「ボディ・コピー」に追随）。署名ビルド（DR leaf 一致）→ rm＋ditto で入れ替え、codesign --verify 通過。
- 実地の確認（プロンプトにチップが出ること）は次のプレイでログ確認するまで未検証。
## 追補33（2026-12-08（火）夜）録画が勝手に終わる対策と録画時間の単位

### 録画の途中終了（本人の報告＋今夜の実績2件）
- 今夜のセッションAFC91268で、録画が2回とも同じ形で死んだ。20:12:46開始分は47秒、20:53:43開始分は28秒で recording_error（AVFoundation -11800／OSStatus -16341）→ recording_failed。間の20:17:22開始分は53.8秒で正常終了・検証OK。ディスク残量は21GBあり枯渇ではない。失敗した205343.mp4はフラグメント化のおかげで約22秒分まで再生可能だった。
- -16341は「前のサンプルより進んでいない時刻印のサンプルを書き込むと書き込み全体が失敗する」系のエラー。書き込み側（CaptureRecorder.drainVideo／drainAudio）は時刻印の単調性を検査せずに append していた。キャプチャボードが時刻印の戻ったサンプルを渡すと、1フレームで録画全体が死ぬ作りだった。
- 対策：映像・音声とも、直前に書き込んだ時刻印より進んでいないサンプルは書き込まずに捨てる（映像は1フレーム、音声はそのサンプル分だけの損失で録画は続く）。捨てた場合は初回のみ recording_pts_guard（track／pts／last）で記録し、失敗時の recording_error にも pts_guard_video_drops／pts_guard_audio_drops を同梱する。次に同種の失敗が起きたら、ガードが働いたかどうかがログで分かる。
- 原因の切り分けとして残る点：時刻印の戻りが実際に起きていたかは、次に recording_pts_guard が出た時（または出ずに再び失敗した時）に確定する。現時点では「最も整合する原因への防御」であり、実地の裏取りは未了。

### 録画時間の単位（本人依頼）
- 「期間で停止」は分数を素の数値で入れる欄しかなかった。期間欄の横に単位の切り替え（分／時間）を追加。「2＋時間」で2時間。解釈は recordingDurationSeconds に切り出してテスト可能にした（空欄は従来どおり30分、上限24時間、不正な入力は開始を拒否）。

- テスト全90件パス（期間解釈の回帰テスト追加）。署名ビルド（Local Factory Local Signing）→入れ替え→署名検証まで完了。実地の裏取りは次のプレイ・録画待ち。

## 追補34（2026-12-08（火）夜）翻訳できなかった行を英語のまま出さない

- 本人判断：「英語のまま出たのはそもそもやばい」。ノート2157の「（英語のまま）＋原文」フォールバックは、失敗そのものを画面に出す形になっていたため廃止した。
- 最終失敗時（リトライ尽き）はオーバーレイに触らず、前の字幕が自然に消えるまで残す。失敗した行は translation_not_shown として原文・理由つきで記録し、プレイ後のマイニングで拾う。
- 今夜のセッションで実際に英語のまま出た挨拶2件（"Jason: What's good?"／"Jason: Morning."）は few-shot に例を追加（162→164組、両データ場所とも）。曲名表示（"Run Away With Me - Carly Rae Jepsen"）のような字幕でない行も、今後は英語で出ることはなくなる（検出自体の改善は別件）。
- テスト全90件パス（件数アサーションと末尾ペアのアサーションを追随）。追補33と同一ビルドで配備済み。実地の裏取りは次のプレイ待ち。

## 追補36（2026-12-08（火）夜・コード）OCRワーカー入れ替え判定の物差し違い — 常駐サイズではなく物理フットプリントへ

発端は本人の指摘2件：プレイ中のカクつきと「ocrワーカーの件はどうにかなる？」。今夜のセッションAFC91268ではワーカー再起動28回（うち rss_recycle 9回、すべて画面用、21:00〜21:24に約3分間隔で2500〜2510MB到達）。

### 切り分けの経緯（失敗した仮説も含めて記録する）

- 録画フレームのベンチ（137回）・文字密集の合成フレーム（40回）ではワーカーは肥大しなかった（70〜110MB横ばい）。実況キャプチャで再現実験をすると字幕用・画面用とも約4MB/秒で増え、字幕用は2分で665MBに達した。ファイル経由と実況経路の差が条件。
- 追補35として字幕側の VNSequenceRequestHandler（フレーム状態を保持する設計）と両経路の CIContext（描画キャッシュ）を疑って外したが、増え方は変わらなかった（同じ約4MB/秒）。**追補35は効果なしと判定し、認識経路への根拠のない変更として巻き戻した。**
- vmmap で増大中のワーカーを直接見たのが決定打：物理フットプリントは70.1MB（ピーク86.6MB）しかなく、IOSurface領域が仮想544MB・マッピング281個、そのうち501MBが purgeable（消去可能）。同じプロセスの常駐サイズは665MB→36MBへ再起動なしに自然崩落した（OSがキャッシュを回収したため）。

### 原因

追補24の計画入れ替えは `proc_taskinfo.pti_resident_size`（常駐サイズ）を見て2.5GBで殺していた。常駐サイズはVisionの再利用可能なIOSurfaceキャッシュを実使用と数えるため、実使用約80MBの健全なワーカーが「2.5GB到達」と誤判定され、プレイ中数分ごとに入れ替わっていた。入れ替えのたびに冷えたワーカーの初回45秒猶予・交換予算・unavailable の攪拌が起き、これ自体がカクつきの主因だった。

### 修正（OCRWorker.swift のみ）

- 入れ替え判定を物理フットプリント（`proc_pid_rusage` の `ri_phys_footprint`、ベンチが報告しているのと同じ物差し）に変更し、上限は1.5GBに設定。健全なワーカーの約100MBからは遠く、2026-12-07（月）のような本物の暴走（汚れたメモリの増大）はこの物差しでも捕捉できる。
- 理由文字列は従来どおり `rss_recycle <MB>MB`（数値はフットプリントに変わる）。

### 検証

- テスト全90件パス（負荷の高い時間帯に OCRWorkerClientTests のタイミング系が1件揺れたが、単体再実行で全件パス。変更とは無関係の負荷要因）。
- 署名ビルド（Authority=Local Factory Local Signing）→入れ替え→署名検証。
- 実況キャプチャ3分の再測定：ワーカーの常駐サイズは30〜166MBの範囲で推移（修正前は2分で665MBまで上昇）、**rss_recycle は0件**。字幕用のタイムアウト再起動は6件あったが、この時間帯はMac全体が高負荷（Factory側の測定と競合）で、前回の診断実行でも同数が観測されている。実プレイでの最終確認は次のプレイのログで行う。
