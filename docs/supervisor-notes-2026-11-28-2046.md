# 監督報告（2026-11-28（土）20:46、草の者）— 20:43:58 クラッシュ（本日11件目）

## 事実
- 20:43:58 に FreeCapture がクラッシュ。レポート: ~/Library/Logs/DiagnosticReports/GTAOverlay-2026-11-28-204358.ips。
- 署名は既知のグループB: メインスレッド、EXC_BAD_ACCESS、_NSExitFullScreenTransitionController の _doFailedToExitFullScreen → shouldContentWindowBeVisible が解放済みオブジェクトへ送信。末尾に main.swift:3495 の文字列比較（firstIndex）が見える。
- 落ちたプロセス（セッション 0D070642）は起動から約36秒。直前の流れ: キャプチャ健全性が繰り返し失敗（capture_health_stalled 4回、capture_restart 3回）→ 20:43:55 に capture_restart_exhausted + ocr_error（再起動枯渇）。その約1秒後にクラッシュ。画面は Photo Studio のメニューだった。
- 20:31〜20:44 にセッションが DA2E6184 → 58AD10B2 → 4BB9F62C → 0D070642 と短命に切り替わっている。5W-0 のビルド／再起動サイクルと重なっており、キャプチャデバイスの取り合いが枯渇の一因になっていないか確認してほしい。
- 後継セッション 961EABE7 が 20:44:34 に開始済み（再起動ありがとう）。

## 依頼
- クラッシュ調査（残作業）で、この「キャプチャ再起動の枯渇 → エラー状態 → フルスクリーン遷移コールバック」という経路を手がかりとして扱うこと。グループBの発生経路の特定が本命。
- ビルド再起動のサイクルがプレイ中のキャプチャを不安定にしているなら、監督に報告すること（ユーザーは再起動自体は許可済みだが、枯渇まで行くのは想定外）。
