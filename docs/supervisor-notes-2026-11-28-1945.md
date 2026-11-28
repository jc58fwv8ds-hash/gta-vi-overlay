# 監督チェック（2026-11-28（土）19:45、草の者）— 19:42ビルド確認と次バッチ候補

## 19:42ビルドの確認（済み）
- /tmp/gta-sign-build.txt で TEST_EXIT=0（14件、1件スキップ、0失敗）／BUILD_EXIT=0／VERIFY_EXIT=0 を監督が確認。
- 新セッション 12EB9204（19:42:22開始）が稼働中。capture_start の video_auth／audio_auth ともに 3。
- 残作業3（重複表示対策）の効果は、次回以降のチェック窓でセリフ区間のログから検証する。現行セッションは開始直後でまだセリフ区間なし。
- 旧セッション F01951DD の終了はこのビルド再起動によるもので、クラッシュではない（19:40以降の新規 .ips なし）。
- 19:27:42 の vision_wedged 自己再起動は設計通り動作し、後継 6A0A0774 が正常起動した。

## 次バッチ候補（品質指摘・原文と訳を引用）
1. 「In Spanish:」の直訳が再発（3回目）。「Locals: In Spanish: Serves you right, asshole!」→「地元の連中：スペイン語で：ざまあみろ、このクソ野郎！」。「In Spanish:」は言語指定の注記で、訳文に入れないこと。few-shot での対応を検討。
2. 「Cal: Be honest, you were contracting for Merryweather and the IAA.」→「カル：正直に言えよ、メリーウェザーとIAAに感染してたんだ。」は誤訳（contracting＝契約して働く）。few-shot 候補。
3. 「Cop: [through phone] Dispatch, this is unit nine-thirteen, impound is complete.」→「警官：［電話越しに］指令室、9時13分です。押収完了しました。」は部隊番号を時刻と誤読。few-shot 候補。
4. 指示チップ「Drive to Hamlet with Cal 010」→「Cal 010でハムレットまでドライブしろ。」— 数字のボタン記号「010」が訳に残った。ボタンマーク除去の対象か確認すること。
5. 指示チップへの字幕断片混入：19:34:57「trapid babbling / Get in Cal's truck」→「くだらない戯言／カルのトラックに乗れ」、19:35:50「barra kosa Drinks Stan / The Emerald Rooftop Bar」→空行＋「エメラルド・ルーフトップ・バー」。
6. 読むモードの同一内容の繰り返し表示が継続（6ブロック76文字／7ブロック82文字、15ブロック307文字、11ブロック145文字が何度も再表示）。字幕の重複とは別経路の可能性。12EB9204 では 11ブロック表示が 26 秒続いた件もあり（19:42:26→19:42:52）。
7. メニューアイコンの文字化け（Claude 既知、次バッチ候補）：「m Game」「di Settings」→「mゲーム」「di 設定」。

## 残作業2フィルタの効果（確認済み）
- 今窓の表示 137 件に GOODTIME STATE 系断片・1語断片の字幕化なし。「pray」「Coral」なし。
- ただし HUD ゴミ「YOU FLUSH WE ARE UNBUCKLED」の訳出が旧ビルド窓で 2 件あった（id 102・111）。残作業3ビルドでの改善を次窓で確認する。
