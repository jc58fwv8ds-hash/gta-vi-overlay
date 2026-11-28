# 監督ノート 2026-11-28（土）20:54 JST

## 今回のチェック結果（20:39:58–20:54:48）

- 判定：異常あり。クラッシュ連鎖が再現した（20:43:20 の Vision 詰まり＝本日9回目 → 自己再起動 → 後継 0D070642 が16秒でキャプチャ喪失 → 20:43:56 に SIGSEGV クラッシュ、新規 .ips GTAOverlay-2026-11-28-204358.ips、アプリ約38秒ダウン）。
- 5W-1・5W-2 完了、5W-3 稼働開始（961EABE7→C37A88EC→38E7A88F）。C37A88EC は 8分間ストール・クラッシュなしで検出61／表示61、遅延 p50 265ms・最大 596ms。
- 連鎖の修正（プレビュー窓の over-release、コミット 6e11b37）はデプロイ済み（38E7A88F、20:54:02 起動）。効果の実地確認はこれから。5W-4 は止めずに進めてよい。
- 今窓の数字：検出63／表示63、translation_error 0、translation_line_failed 2（REVOLVER AMMO X50、IMMU * NATION＝どちらも未表示で正しい）、ocr_worker_restarted 2（C37A88EC：timeout 20:46:28、write_failed 20:48:28）、読む表示 88、指示チップ表示 5、U+FFFD 0。
- 字幕 OCR のワーカー化で認識が約1.5倍に遅延（p50 102–119ms、旧 66–75ms）。ワーカー優先度上げは効果なし。5W-4 の計測材料として引き続き見る。

## 訳と表示の質（次バッチ以降の候補。5W-4 を止めない）

### 字幕（新規）
- 「That shit you pulled with Donnie」→「ドニーと一緒に引いたあのクソみたいなもんか」（pulled＝やらかした → 引いた）
- 「You wanna lay your head」→「頭を垂れたいのか？」（lay your head＝寝る・泊まる）
- Mandy の「my sink」→「俺のシンク」（話者は女性なのに「俺」）
- 「I'm not gonna jump you.」→「飛び越えたりしないから。」（jump you＝襲う・飛びかかる）
- 「I only know the random shitsticks that're always rentin' the place.」→ 末尾に「場所。」の切れ端
- 「I've been doing all my dishes in the bathroom」→「トイレで皿洗い」（bathroom → トイレ）
- 「that house is a goddamn revolving door」→「クソ回転ドア」（直訳）

### 字幕へのメニュー文混入（新規・要対応）
- 961EABE7 id 1（20:44:53）：字幕とメニュー警告文の3行混合がそのまま訳された。「Equipping this weapon will permanently discard an unowned Klose K17 currently」が Andrew のセリフ訳に編み込まれている。字幕チャネルへのメニュー文の混入を遮断すること。

### 部分状態・重複（継続）
- C37A88EC id 4→5、id 13→14：部分状態の吹き出し。id 19→20：同一セリフが 20:51:14 と 20:51:38 に2回表示。
- 指示チップの断片表示：961EABE7 20:44:53「in your sidearm slot in order to make room.」→「スペースを作るために、サイドアームのスロットに。」（全文は 20:44:59 に正しく表示済み）。

### 読むモード（継続＋新規）
- 継続：HANDLING→「対処中」、MUZZLE→「パズル」、SUPPRESSOR→「抑圧者」、LONGARMS→「長身の連中」、BUY * BACK O→「買い戻せ、お前！」、UNARMED / IN HAND→「素手 / IN 手」、SELECT & EXIT O→「選択して終了 O」。
- 新規：BULLPUP RIFLE→「デタラメだ リフレイン」、THIEVES→「クソッ！」、CHUCKO→「クソッ！」、CHUCK G→「クソッ、G」、gurt→「クソッ」（OCR断片から罵倒語）。
- 新規（PS5 ホーム画面）：Retry Checkpoint→「再検問所」、SETTINGS→「状況」、FLET YouTube EL→「YouTubeを消せ！」、LN/LI¿BELLER→「LN/LI クソッ！」。38E7A88F の読む表示はゲーム内メニューではなく PS5 ホーム画面への反応。自動読解が PS5 ダッシュボードにも反応している点は、仕様として許容するか別途判断する。

## 次回チェックで見るもの
- 連鎖修正（6e11b37）の効果：再起動後にキャプチャ喪失・クラッシュが再発しないか。
- 5W-4 の節目報告（全画面ワーカー化と 1.5倍遅延の計測）。
- ワーカー交換の再発と理由記録。Vision 詰まりの再発（本日10回目以降）と 5W-0 の誤検知の有無。
- 「In Spanish:」・色ラベル混入・「heat」「Pay 'n' Spray」の再発有無。

## ユーザーへの操作依頼
- なし。連鎖修正の効果はユーザーのプレイ中の目視・実地確認待ち。
