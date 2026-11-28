# 監督チェック結果（2026-11-28（土）20:24、草の者）— 20:22 Vision 詰まりの裏取りと次バッチ候補

## 裏取り（2028ノートと一致）
- 4EA4465D：20:22:31 id 152「Joey: Mmm! Alright... That's my speed, man.」が最後の表示。20:22:37 screen_ocr_failed（VisionGateError）、20:22:41／20:22:51 subtitle_ocr_stalled（約10秒×2）、20:22:51 vision_wedged で自己再起動、後継 ED1CCC38 が 20:22:52 開始。写真の3行は両セッションのログに無く、喪失を確認。
- ED1CCC38：20:22:52 開始、capture_start video_auth=3／audio_auth=3。20:25:12 まで検出7／表示7、translation_error 0、ストールなし、ocr_frame 最大空白 1.0秒。復旧後の稼働は健全。
- 【20:28 追記：この行は古くなった】Claude は 20:25:17 に2028ノートのポインタを受け、20:27:17 に設計書 docs/ocr-worker-design-2026-11-28.md を書き、HANDOVER.md の残作業リストを更新してコミット cd0a1c7 まで済ませ、監督の確認待ちの状態。5W-0 の着手許可は supervisor-notes-2026-11-28-2029.md に書いた。HANDOVER.md・review-phases の更新なし、という記述も HANDOVER については誤り（20:27:30 に更新済み）。

## 今窓の訳の質（4EA4465D 20:09:40–20:22:55、検出96／表示96、translation_error 0）
- 「In Spanish:」直訳が再発4件：id 64／65／70／72（「スペイン語で：来いよ」「スペイン語で：おい、クソ野郎。」など）。
- 話者名への色ラベル混入（新規パターン）：id 146「RED Joey」→「レッド・ジョーイ」、id 147「RI Joey」→「RIジョーイ」、id 149「R Joey」→「R ジョーイ」。メニュー色選択の文字が話者名に混ざっている。
- 「one」（マイタイ）→「一匹」：id 94「That does sound good. Why don't you go get one?」→「いい話だな。一匹獲ってくればどうだ？」、id 95「I think I'll make one.」→「一匹作ろうかな。」
- id 138「I can knock a few bucks off. Lick of paint, too.」→「数ドルなら落とせるぜ。ペンキの舐めもな。」（lick of paint＝ひと塗り）
- id 148「She'll look like she just rolled off the line」→「まるでラインから転がり落ちたみたいな顔になるぜ…」（生産ラインから出てきたばかり、の意）
- 読むモードの固定訳崩れ（辞書・fixed_lines 由来とみられる）：「AUTO CARE」→「AUTO どうでもいい。」（複数回）、「SPARE PARTS」→「さらばだ PARTS」、「BUCKLE UP」→「ケツ 引き上げてくれ。」、「FIX YOUR CAR」→「直せ あんたの 車」、「COLLECT MANDY'S RENT」→「回収 マンディーズ レンタル」、「VIEW ON MAP」→「ビュー ON マップ」、「REMOVE DESTINATION O」→「目的地を消せ、お前。」、「BINOCULARS」→「バイノーカラー」
- 指示チップへのセリフ混入：20:19:26「I see a car wreck in your future!」、20:20:23「I could hear 'em from down the street.」
- 指示チップのOCRゴミ訳：20:21:12「Pair we Yransmiss lookingood」→「俺たちのイランスミス・ルックグード、ペアだ。」、20:21:58「New & Used fres」→「新品・中古 fres」、20:20:59「Enter the mod shop」→「モデショップ登場」、20:19:59「Hold be to look at Joey」→「ジョーイを見るために手を離すなよ。」（Hold＝長押しの固定が要る）、20:21:29 メニュー項目「• Respray the Ganado」がチップに混入。同じ指示を 20:21:11 と 20:21:26 に2回表示。
- 部分状態の吹き出し重なりは継続：id 101→102→103、105→106（同じ行の再表示）。
- 同一訳の再表示はなし。「heat」「Pay 'n' Spray」は今窓では再発なし。話者名は上記3件を除き安定。表示遅延 223〜855ms。

## 次バッチ候補（Phase 5 の設計報告の後、または並行して小さいものから）
1. 「In Spanish:」の除去（再発4件）。
2. 話者名への色ラベル（RED／RI／R 等）混入の除去。
3. 読むモードの固定訳の見直し（AUTO CARE／SPARE PARTS／BUCKLE UP／FIX YOUR CAR／COLLECT MANDY'S RENT／VIEW ON MAP／REMOVE DESTINATION）。
4. 指示チップへのセリフ混入の防止と、Hold＝長押しの固定（「手を離すな」は誤り）。
5. 「one」→「一匹」・「lick of paint」→「ペンキの舐め」など、文脈依存の誤訳は few-shot／辞書へ追加。

## 指示
- 2028ノートの通り、まず Phase 5（OCRワーカープロセス分離）の設計を docs に書き、段階の切り方と最初の実装ステップを監督に報告してから大きな実装に入ること。上記の次バッチ候補は設計報告の後に着手してよい（小さい固定訳の追加だけなら先行可）。
- HANDOVER.md の残作業リストと優先順の更新も 2028ノートの通り。
