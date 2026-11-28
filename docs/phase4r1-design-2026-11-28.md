# Phase 4R.1 設計メモ（2026-11-28、コード未適用）

第4回レビュー 4R.1（翻訳品質と長時間稼働対策）の実装設計。1R.2〜3R.2 のビルド確認が通ってから適用する。現行コードは 2026-11-28 時点の 4R 適用後ソースで確認済み。

## A. TranslationScheduler（P1-05 残存: 字幕優先ゲートはスケジューラーではない）
- 現状: waitForSubtitlePriority は 100ms ポーリングで「字幕翻訳中でもキュー残でも待つ」だけ。読む翻訳と指示翻訳の同時通過を防げず、translateReadingBlock の単語別翻訳（トークン行の語ごと翻訳）はゲート自体を通っていない（迂回経路）。
- 変更: Plamo への実リクエストを一元管理する TranslationScheduler を新設する。NSLock＋待機列で実装し、acquire(priority:)／release() を提供する。優先順位は 字幕（最優先）＞指示＞手動読む＞自動読む。同一優先度内は FIFO。解放時は最高優先度の待機者を1つだけ起こす（ポーリングではなく continuation で通知）。
- 適用箇所: 字幕は processNextTranslation の translate 前後（取得→翻訳→解放）。読む側は translateReadingBlock の全翻訳呼び出し（一括・行単位・単語別のすべて）を取得→翻訳→解放に変える。呼び出し単位で取得し直すことで、長い読む翻訳の合間に字幕が割り込める。
- 読む側には最大待機時間（30秒）を設け、取れなければ失敗として呼び出し側に戻す。キャンセル時は待機列から外れて false を返す（withTaskCancellationHandler で continuation の破棄漏れを防ぐ）。
- 既存の waitForSubtitlePriority は廃止し、呼び出し側の意味（字幕が終わるまで待つ）はスケジューラーの優先順位に移す。

## B. 字幕有効期限の3箇所検証（P2-01 残存）
- 現状: 20秒の有効期限は投入時（enqueueTranslationJob）だけ。再試行で先頭に戻ったジョブや、キュー内で待たされたジョブが古いまま翻訳・表示されうる。
- 変更: ②取り出し時 — processNextTranslation で removeFirst の直後に経過時間を確認し、超過は translation_dropped_late（reason: expired_at_dequeue）として数えて次へ進む。③表示直前 — 成功側の完了処理で世代確認の後に経過時間を確認し、超過は表示せず reason: expired_at_display で記録する。再試行ジョブは detectedAt を引き継ぐので、再試行込みで20秒が上限になる（現行の意図と一致）。

## C. カラム判定の補修（P2-08 残存）
- 現状（4R）: x 区間の重なり（狭い方の50%以上）でカラム化。横長の見出しが左右カラムの橋渡しになり誤統合しうる。カラム化前の行断片結合（隙間0.05未満）も左右項目を先に繋ぎうる。
- 変更: ①行幅の中央値を出し、その1.6倍を超える幅の行は「見出し」として単独ブロック化し、カラムの x 範囲拡張にもカラム所属判定にも使わない ②カラム所属は x 重なりに加えて左端がカラムの左端中央値から一定以内（例: 画面幅の0.03）であることを要求する ③断片結合は同じカラム内と判定できる場合に限る。実装時に現行 ScreenOCR の Column 実装を確認して差し込む。

## D. 重複排除の IoU 化（P2-09 残存）
- 現状（4R）: 同一テキスト＋中心距離0.05以内で重複扱い。縦に詰んだ同価格・同ラベルを消しうる。
- 変更: 重複条件を「同一テキスト かつ（IoU ≥ 0.3、または中心距離が小さい方の矩形の高さの半分未満）」にする。下流の再検証フィンガープリント（Set<String> のテキストのみ）には位置と個数の導入も併せて行う（P2: 再検証への位置・個数）。具体的にはフィンガープリントを行テキスト＋量子化した中心座標の組にする。

## E. DiagnosticLogger の上限・同期・寿命（P2-10〜12）
- 現状: record() は無上限に queue.async し、毎レコード synchronize() する。deinit で handle を閉じるため、キュー滞留中に閉じたハンドルへ書く競合が残る。
- 変更（レビューの推奨仕様に沿う）: ①滞留件数の上限 2048 を record() 側で数え、超過時は低優先レコードを落として落ち件数を数える（logger_dropped として定期的に記録）。重要フェーズ（recording_*、*_failed、app_self_relaunch、capture_restart_exhausted 等）は落とさない ②synchronize() は毎回ではなく、キュー側で1秒間隔または64件ごとのバッチ同期に変える（重要レコードは即時同期） ③終了は close() を新設し「新規受付停止→キュー排出→同期→close」の順で行う。AppDelegate は applicationWillTerminate で flush() の代わりに close() を呼ぶ。deinit は close 済みなら何もしない。
- ファイルローテーションは現行のセッション掃除（新20本・7日）で足りるため変更しない。

## F. コーパスの末尾検証と永続化（P2-13／14）
- 現状: appendCorpus は seekToEndOfFile で追記開始するだけ。異常終了で末尾に不完全な JSON 行が残ると、次の正常な行まで巻き込んで壊れる。成功件数と永続化完了の区別もない。
- 変更: ①日次ファイルを開く際、末尾（最大 64KB）を読んで最後の改行位置を確認し、改行後に残った断片が JSON として壊れていればその断片を corpus-quarantine-<日付>.log へ退避してから末尾を切り詰める ②追記は 32 件ごと、または 5 秒ごとに synchronize() する ③書き込みエラー時はハンドルを閉じて一度だけ開き直し、それでも失敗したら corpus_error を記録して収集を止める（無限リトライしない）。

## G. 単調増加時計への移行（P2-03／04）
- 対象: CaptureRecorder.drainUntilEmpty の停止デッドライン（現状 Date()）、PlamoTranslator.waitUntilReady の起動デッドライン（現状 Date()）。どちらも経過時間の測定なので CACurrentMediaTime() ベースに変える。
- 変えないもの: ログの記録日時、コーパスの日付切替、ユーザーが指定した録画終了時刻（暦の時刻が意味を持つものは Date() のまま。レビューの用途別表どおり）。

## H. キャプチャ実寸の4値照合と保存 MP4 の検証（P2-18 ほか）
- 照合: 録画開始時に「選択したフォーマットの寸法（期待）」「AVAssetWriter の設定寸法」を recording_configured に含め、録画中の実バッファ寸法（CaptureSource.captureOutput で既知）が期待と違えば capture_dimension_mismatch を一度だけ記録する。OCR 用寸法は ocr_frame が既に持つ。
- MP4 検証: AppDelegate が .saved を受けた後、クリティカルパス外の Task で AVURLAsset からトラック構成（映像・音声の有無）と両トラックの尺を読み、recording_verified（または recording_verify_failed）を記録する。検証失敗は保存成功の表示を取り消さない（診断として残す）。実装時にデプロイメントターゲットの非同期ロード API 可否を確認する。

## I. 焼き込みカウンターの排他と録画ID管理（R4-05）
- 現状: CaptureSource.burnedSubtitleFrames はフレームキューで加算され、開始時リセットと停止時報告は別経路。同じカウンターを複数経路が触る。
- 変更: 専用 NSLock で加算・読み取り・リセットを保護し、recording_subtitles_burned の fields に recording_id（lastRecordingID）を含める。R4-06（焼き込み有効時のドロップ率・メモリの実測）は受入試験側の項目として残す。

## 適用順序と検証
- B（小さい・独立）→ I → G → E → F → C → D → A（最大）→ H の順を推奨。A は 2R.2 の要求管理と干渉しないよう、2R.2 適用後のコードで最終確認する。ビルド確認は sign-build 手順。2カラムメニューの実地確認は未検証のまま残っている点に注意。
