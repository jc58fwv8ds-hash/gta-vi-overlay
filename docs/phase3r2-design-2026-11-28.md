# Phase 3R.2 設計メモ（2026-11-28、コード未適用）

第4回レビュー 3R.2（異常復旧の完成）の実装設計。1R.2／2R.2 のビルド確認が通ってから適用する。現行コードは 2026-11-28 時点の 3R.1 適用後ソースで確認済み。

## A. stampIdentity の Bool 化（P1-08／09 残存）
- 対象: PlamoTranslator.stampIdentity(generation:)（現状は戻り値なし。世代不一致なら黙って刻印しない）。
- 変更: `-> Bool` にし、刻印できたかを返す。verifyIdentityIfStale はモデル一覧の確認が取れても stamp が false（確認中にサーバー世代が変わった）なら翻訳を送らず、server_identity_stale_generation を記録して TranslationError.foreignServer を投げる。呼び出し側が「刻印されなかった」ことを知る手段がない、というレビュー指摘への直接対応。

## B. fail-closed 後の復旧経路（P1: health 正常・models 失敗で恒久的に翻訳不能）
- 現状: ensureServer は health が通れば verifyIdentityIfStale の結果に委ね、失敗すればそのリクエストが落ちるだけ。再起動に進むのは health 失敗時のみ。models 側だけ壊れると永遠に回復しない。
- 変更: 身元確認の失敗を数えるカウンタ（serverLock 保護）を PlamoTranslator に追加し、成功（stamp 成立）でリセットする。ensureServer の health 正常分岐で verify が失敗し、かつ失敗が「一覧取得不能」（server_identity_unverified）側で、カウンタが 3 回以上、claimRestart のスロットル（10 秒）が許すなら、自前プロセスを start() で再起動 → waitUntilReady → verify を一度だけやり直す。
- 境界: 「モデルID不一致」（server_identity_mismatch）は他人のサーバーがポートを握っている状態なので、再起動で取り合わない。従来どおり fail-closed のままにする。verifyIdentityIfStale 内で最後の失敗種別を保持し、ensureServer 側がそれを見て判断する。
- 自前プロセスが死んでいるのに health が通るケース（他プロセスが応答）も mismatch／unverified のどちらかになるため、上記の境界で扱える。

## C. 独立した映像ヘルスチェック（P1: 無通知の映像停止）
- 現状: 映像が止まった場合の復旧は実行時エラー通知と再接続オブザーバ経由のみ。通知なしにフレームだけ止まると、画面 OCR の 90 秒無成功→自己再起動が最終防衛線になっている（第4回レビューはこれを「独立したヘルスチェックではない」と指摘）。
- 変更: CaptureSource に公開メソッド recoverIfFramesStalled() を追加する。再接続経路と同じ判定（!isRunning || !framesFlowing()）と claimRestartBudget を使い、止まっていればセッション再起動を試みる。main.swift の healthTick（2 秒間隔）から毎回呼ぶ（メソッド側が流通中は何もしない）。記録は capture_health_stalled とし、予算切れは既存の capture_restart_exhausted 経路でユーザーへ出る。
- 実装時に再接続経路の再起動手順（sessionQueue 上の処理）を確認し、同じ手順を共用する形にする（手順を複製しない）。

## D. 自己再起動の引き継ぎ順序（NEW-01 残存）
- 対象: main.swift healthTick の再起動ブロック（現状: ガード → クールダウン記録 → stopInput() → executableURL 確認 → process.run() → 失敗時 startCapture フォールバック → 1 秒後に terminate）。
- 問題: ①executableURL が nil の場合、stopInput の後で return するため入力を失ったままになる ②CaptureSource.stop() は非同期で、デバイス解放の完了を確認せずに後継を起動している ③翻訳サーバーは終了処理任せで、ポート解放が順序に入っていない。
- 変更後の順序:
  1. executableURL を stopInput の前に確認する（nil なら再起動自体を中止し、app_self_relaunch_failed を記録）。
  2. stopInput() で新規要求の受付を止める（現行どおり）。
  3. CaptureSource に停止完了を確認できる口（sessionQueue 経由で stopRunning 完了後に completion を返すメソッド）を追加し、完了を待ってから次へ進む。
  4. translator.stop() を呼ぶ（3R.1 の確認済み終了時のみハンドル解放の仕様をそのまま使う。未確認なら server_stop_unconfirmed が記録され、後継側のヘルスチェックが吸収する現行挙動を許容）。
  5. 後継プロセスを起動する。失敗したら startCapture(matching: nil) で自入力を戻す。翻訳サーバーは次回 ensureServer が claimRestart 経由で自動再起動するので、明示的な復旧手順は要らない（停止確認済みなら process ハンドルは nil になっており、再起動条件を満たす）。
  6. 成功したら従来どおり少し待って terminate する。
- translator.stop() は最大で数秒ブロックしうるので、3〜5 はメインスレッドではなく直列のバックグラウンドキューでつなぐ。

## 適用順序と検証
- A・B は PlamoTranslator、C は CaptureSource＋main.swift、D は CaptureSource＋main.swift。ビルド確認は sign-build 手順。自己再起動の実地確認は受入試験側（90 秒無成功の模擬）で未検証のまま残す。
