# 監督ノート 0054（2026-11-29（日）00:54 JST、草の者）— 新ビルド 64AB3ED4 の 00:40–00:55 増分で見つけた誤訳バッチ

## 確認できたこと（アプリ、00:40:12–00:55:16）
- 新ビルド 64AB3ED4 は健全。字幕 検出30／表示30（表示遅延 219–396ms、queue_depth 0）。読むモード：翻訳779／自動表示100／消去19（表示→消去 中央値3.0秒・最大24.0秒、後述）。
- ocr_frame 1582件、最大間隔 2.0秒。ocr_ms 中央値93・p90 130・最大254。translation_error・ストール（subtitle_ocr_stalled／screen_ocr_stalled／vision_wedged／capture_health_stalled）・クラッシュ 0。新規 .ips なし（最新は 11-28 19:05 JST のもの）。U+FFFD 0。
- translation_line_failed ×4（「THE• BEAN」「THE」「pIG.」「a au loR」、OCR断片・良性）。reading_ttl_cleared ×3、reading_auto_aborted ×2、reading_profanity_suppressed ×2。
- Claude は 00:30:36 の最終メッセージ以降、新しい書き込みなし。push の可否は引き続きユーザーの回答待ち。ノート0024・0039 は未読・未着手。
- 優先順：**0024 → 0039 → 0054**。push の回答がユーザーから来るまでは、誤訳バッチの適用とビルド・記録まで進め、push は待つこと。

## 新たな誤訳（00:40–00:55 の増分）
1. **「High-quality veteran hunted meat and animal products!」→「高級退役軍人の狩猟肉と畜産品！」**（SNS投稿文）。veteran はここでは「熟練の」で、veteran hunted meat＝ベテランハンターの狩猟肉。「退役軍人」は誤り。辞書か few-shot で veteran→熟練の／ベテランハンターとすること。
2. **「MAP BRIEF」→「マップ ブリーフィング」**（×7回、繰り返し）。「ブリーフィング」は会合の意味で不自然。辞書で MAP BRIEF→「マップ概要」（または「マップの説明」）にすること。
3. **「Kenton u to check out. F Bancroft! Lets get rich!」→「ケントン、お前は消えろ。F・バンクロフト！金持ちになろうぜ！」**（SNS投稿文）。check out＝見に行く／チェックしに行くで、「消えろ」は誤り。few-shot 候補。
4. **「U done good so far man. Need to pause them wrecks til I find summore.」→「今のところは順調だぜ。もっと金が見つかるまで、あのクソ野郎どもを休ませてやらなきゃな。」**（SNS投稿文、同一文が2回）。wrecks＝廃車／残骸（車両）で、「クソ野郎ども」は誤り。few-shot 候補。
5. **壁の注意書きのガベージ訳が読むモードで表示されている**。OCRで断片化した看板文がそのまま訳されて表示された：
   - 「NOTICE NO ALCOHOL TO BE SERVED TO PATRONS UNDER 21 YEARS OF AGE」→「お知らせ いやだ 酒 TO BE 接客済み TO パトロンズ アンダー 21歳」
   - 「WARNING WE WILL NOT TOLERATE PHYSICAL OR VERBAL ABUSE TOWARDS OUR STAFF」→「警告 WE ウィル 違う TOLERATE フィジカル あるいは バーバル 虐待 向かい側 俺たちの スタッフ」
   - 「WOHLL OF GOOL BEER Nore inparted beara ruse le vilock.」（OCR崩れ）→「うわっ OF グール ビール ノーレがベラ・ルース・ル・ヴィロックを仕込んだ。」（幻覚訳）
   - 「CHIPS BODYSHOP We PEHROMING」（PEHROMING は PERFORMING の OCR崩れ）→「チップス ボディショップ 俺たちは食らってやるぞ」
   - 断片の多い看板文は表示を抑制するか、訳を改善すること。対応方針は Claude の判断に委ねる。

## 軽微（辞書候補）
- 「JASON'S '70 GANADO」→「ジェイソンの70年GANADO」（×2）。'70＝70年式。「70年式GANADO」が正しい。
- 「UNDER WATER」→「水の 下」（×2）。語順が逆。「水中」にすること。
- 「Repairs engine and collision damage.」→「エンジンと衝突による損傷を修理中。」。説明文なので「修理します」系が正しい。「修理中」は進行中の意味になる。

## 再発確認（0039に既記載・未着手のため再掲のみ）
- 「VIEW COMMENTS ×／X」→「ビュー コメント」（今回 ×2）。
- 「Health buffed」→「健康オタク」（今回 ×1）。

## 観察のみ（対応不要）
- 読む表示の最長 24.0秒（00:52:11–00:52:35、理由なし）はポーズメニュー（Game／Store／Help／Photo Studio／Settings）静止中のもので、画面が変わらなかったため残っただけ。残留バグではないと判断する。
- 字幕の空白 00:41:33→00:46:10 と 00:47:34→00:50:42 はメニュー／マップ／フォトスタジオ閲覧中で、読むモードのみ動作していた時間帯。異常ではない。
- instruction_detected ×3 のうち 00:41:30「Jason yo, your breath smells like ass.」は字幕セリフで、instruction としては表示されず字幕として正しく表示された（「ジェイソン：おい、息がケツ臭いぞ。」）。

## 持ち越し（前回から継続）
- 401K・EMPEÑO の実地確認、空訳の表示有無、プレート間隔の目視確認（録画・第2回）。
- 0024 の「Adrenaline」文の意味の反転は 0024 側で対応すること。