# Phase 2R.2 設計メモ（2026-11-28、コード未適用）

第4回レビュー 2R.2（非同期要求管理の最終補修）の実装設計。1R.2 のビルド確認が通ってから適用する。前提となる現行コードは 2026-11-28 14:2x 時点の main.swift（1R.2 適用後）で確認済み。

## A. 字幕 Task の世代不一致経路（P1 優先1）
- 対象: main.swift processNextTranslation の do/catch 両方の完了側 MainActor ブロック冒頭。
- 現状: `guard job.generation == self.inputGeneration else { self.translating = false; self.processNextTranslation(); return }`。世代が変わった後に旧 Task の完了が来ると、新入力側が立てた translating フラグを倒し、processNextTranslation を余分に起動して翻訳が並行実行になりうる（第4回レビューの指摘どおり）。
- 変更: 不一致時は何も変更せず return する。根拠: 世代を変えた stopInput が translating=false を既に担っており、新入力側のフローがフラグの所有者。成功側の 0.4 秒遅延キックもガード内なので影響なし。

## B. 自動読むの要求世代の検証位置（P1-03 残存）
- 対象: maybeAutoRead の autoReadTask 完了側（DispatchQueue.main.async）。
- 現状の順序: inputGeneration ガード → autoReadBusy 解除 → abandoned 処理（フィンガープリント消去を含む）→ autoReadGeneration ガード → 表示。
- 変更: autoReadGeneration ガードを inputGeneration ガードの直後へ移す。不一致時は何も触らず return（busy は世代を進めた watchdog／stopInput が解除済み。フィンガープリントも新しい所有者のものなので触らない）。
- 補足: autoReadGeneration を進めるのは watchdog（25 秒）と stopInput のみ。OCR 側完了（成功・失敗とも）は既に世代確認が先行していて問題なし。

## C. 指示の要求ID（P1-07 残存: ABA 競合と空結果）
- フィールド追加: `private var instructionRequestID: UInt64 = 0`。
- 加算タイミング: ①handleInstructionCandidate で新しい翻訳を開始する直前 ②候補消失の miss クリアで instructionTask をキャンセルする箇所 ③stopInput の指示フィールド初期化箇所 ④healthTick の TTL 消去で指示状態をクリアする箇所（実装時に該当箇所を確認）。
- 完了側: 開始時に requestID を捕捉し、ガードを `inputGeneration 一致 && requestID == instructionRequestID` にする。promptMatches は同一性の判定から外し、「候補がまだ画面にあるか」の表示可否チェックとしてのみ残す。
- 空結果の修正: results の中に空白でない翻訳が1つも無い場合は instructionShownText を設定せず、オーバーレイも出さない。instructionTranslatingText は（requestID が現行なら）クリアし、instruction_translation_empty を記録する。実装時に translateReadingBlock の失敗時戻り値（空文字か原文か）を確認して判定条件を合わせる。

## D. OCR ゲートの縮退状態と保留復旧（R4-01）
- 現状: healthTick の自己再起動は「録画中・未完了録画あり・収集モード」では抑止され、その間は復旧が失われる（読むモードは録画終了まで死んだまま）。
- 変更: `private var screenOCRRecoveryPending = false` を追加。healthTick で 90 秒無成功の条件を満たすが再起動が抑止される場合は pending を立てて screen_ocr_recovery_pending を一度だけ記録し、readingStatus に「録画終了後に復旧します」旨を出す。抑止理由が消えた tick で pending が立っていれば（10 分クールダウンを尊重しつつ）再起動を実行し、pending を下ろす。
- 状態の明示: idle／running／stalled／recoveryPending は (screenOCRInFlight, screenOCRStalled, screenOCRRecoveryPending) からの導出として扱い、遷移は上記ログで追えるようにする。既存フィールドの enum 化は行わない（呼び出し箇所が多く、効果は同じ）。
- ゲートの強制解除は復活させない（従来どおり）。

## E. 身元確認のキャンセル伝播（P1-04 残存）
- 対象: PlamoTranslator.verifyIdentityIfStale の `try? await URLSession.shared.data(for:)`。
- 現状: キャンセルが握り潰され、server_identity_unverified の記録と foreignServer 送出に化ける。
- 変更: 冒頭で Task.isCancelled を確認し、通信は do/catch で受けて CancellationError と URLError.cancelled を CancellationError として再送出する。それ以外の失敗は従来どおり fail-closed（記録＋foreignServer）。
- ついでに waitUntilReady のループ先頭にも Task.isCancelled 確認を追加する（Task.sleep は伝播するが health チェック側の try? が一周分飲むため）。

## 適用順序と検証
- A → B → C → D → E の順に files.edit（同一ファイル内は直列）。ビルド確認は 1R.2 と同じ sign-build 手順。競合条件の実機受入は受入試験側で未検証のまま残す。
