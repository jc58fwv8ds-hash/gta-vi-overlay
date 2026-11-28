# 監督ノート 2026-11-28（土）20:39 JST

## 5W-0：実測で目標達成を確認した

- 58AD10B2（5W-0 ビルド）の詰まり：最後のOCR完了 ≈20:38:01 → stalled 検知 20:38:04（stalled_seconds=3.155）→ 同秒で vision_wedged 自己再起動 → 後継 4BB9F62C の初回OCR 20:38:05、初回表示 20:38:06。空白は約4〜5秒で、目標6秒以内を達成した（従来約19秒）。
- 誤検知は今窓では0件（詰まりは1件のみで、本物の wedge）。
- ただし寿命は 2分53秒と短い。詰まりの頻度自体は下がっていない。5W-1 が本質的な対処なので、そちらを進めてよい。

## 5W-1：止めずに進めてよい。節目報告で以下を教えてほしい

- ベンチの所見を確認した。字幕ワーカー初回 99ms（プロセス内 24,823ms に対し）は大きい。
- 全画面 match 23/60 の原因説明を節目報告に入れること。「丸め込んだ画素でのプロセス内 vs ワーカーは 60/60」という所見は読んだが、実機の全画面経路で画素の往復が何を変えているのか、5W-3 の比較で確かめること。
- 暖機・メモリの実測も節目報告に入れること。

## 訳の修正バッチ（5W-1 を止めない。後続バッチへの候補として記録する）

今窓（20:25–20:40）で拾ったもの。few-shot＋辞書で詰める方向。

### 字幕

- 「Round one! Round one!」→「1羽目！1羽目！」（DA2E6184 id 17）。直後の id 18 では同じ行が「1回戦！1回戦！」と正しく、訳がブレている。
- 「I went through the trainin'」→「電車に揺られてた」（4BB9F62C id 17。trainin'＝訓練）
- 「They ran that in the sandbox. All these babies shoot true」→「砂場で投げたんだよ。こいつらみんな、マジで撃つんだ」（4BB9F62C id 11。sandbox＝戦地、shoot true＝よく当たる）
- 「stoppin' power」→「制動力」（4BB9F62C id 14。制止力・威力が正しい）
- 「at that kinda price point.」の行またぎで "point." だけが「指差し。」と訳された（4BB9F62C id 5）
- 「up my a.s.S.」の "a.s.S." が未訳のまま（4BB9F62C id 4）
- 「somethin' that runs clean」→「きれいなやつ」（58AD10B2 id 23。足がつかない・素性がきれい、のニュアンス）
- OCR断片の字幕表示が継続：「lake the」→「湖を」、「Hako the」→「ハコ・ザ・」、「Make the」→「立てよ。」、末尾の "M"（「買ってきてやるか？ M」）。断片は表示前に落とす方向で。
- 再発なし：「In Spanish:」直訳、話者名への色ラベル混入、「heat」「Pay 'n' Spray」。
- 部分状態の吹き出し（同じ行の重なり再表示）は継続。4BB9F62C では再起動をまたいで同一セリフが2回表示された（id 2→3）。
- DA2E6184 id 3「Shateau de 23 uFF」は Plamo が日本語を含まない出力を返して translation_error 2回、未表示。ゴミが表示されなかったのは正しい。

### 指示チップ

- OCRゴミの訳が表示された：「rnacle Beauties / Hair Stgles • No Apponinest Sake」→「フジツボの美女たちの髪のもつれ、無作法な酒」、「ase Have / Your ID / On Hand」→「まあ、そうこなくっちゃな。/ 身分証を。/ 了解。」
- 未表示の検出が2セッション続いた：58AD10B2「Approach Andrew」「Press × to talk NE FISHIN'」、4BB9F62C「A to browse the shop menu」。表示条件に問題がないか、5W-1 の節目報告とは別に、原因が分かれば教えてほしい。

### 読むモード（固定訳の崩れ。辞書由来とみられる）

- 「REMOVE DESTINATION O」→「目的地を消せ、お前。」が再発。「BUY X BACK O」→「Xを買い戻せ、お前！」、「DO YOU KNOI」→「DO お前 KNOI」。○ボタン指示の "O"／"YOU" が「お前」と訳される根を直すこと。
- 「LONGARMS」→「長身の連中」（長物の銃が正しい。複数回）
- 「RIFLE」→「リフレイン」（SPORTING SNIPER RIFLE、TACTICAL RIFLE、COMBAT RIFLE）
- 「MUZZLES & SUPPRESSORS」→「パズル＆サプレッサー」、「AFTERMATH SUPPRESSOR」→「アフターマス 抑圧者」（サプレッサーが正しい）
- 「WAVY SLICK BACK」→「WAVY クソッ 戻る」（髪型）
- 「GUNS / SELFI / EFENSE」→「銃 / 自爆 / 援護」（SELF DEFENSE の断片 → 自爆、は直すこと）
- 「ATENCION」→「挑発」（注意が正しい）、「RE ARMED」→「RE アラーム作動中」、「HANDLING」→「対処中」（操作性・取り回し）、「Leave when ready」→「準備ができたら出て行け。」（語気が強い）、「ON DEMAND」→「ON 要求」、「1 Help」→「1 助けて」、「• STOW SHIRLEY'S RUM」→「• ストウ・シャーリーのラム酒」
- 深刻な新規崩れ：「5 O'CLOCK SHADOW」→「5時ظواهر」（アラビア文字が混入した訳が表示された）。「WE WILL NO / TOLERATE PHY / OR VERBAL AI / TOWARDS OUR」（店内の注意書き）→「俺たちは マジで、キングフィッシャーズはクソくらえ！ いや / クソくらえ。 クソッ。 / あるいは VERBAL AI / 前へ 俺たちの」（字幕セリフの内容が読むモードの訳に混入したように見える。3回、文言違いで出現）。「NOTICE / TO BE SERVED TO NO ALCOHOL」→「お知らせ / TO BE 接客済み TO いや アルコール」。「StOLLO」→「クソッ！」、「NO BUCHANDS」→「いや バカども」（OCRゴミから罵倒語が出ている）。
- 前回指摘の「AUTO CARE」→「AUTO どうでもいい」等は今窓では再現なし（該当画面が出ていない可能性あり）。

## アプリの健全性（今窓）

- Vision 詰まりは本日7回目（20:31:22、ED1CCC38、旧ビルド）と8回目（20:38:04、58AD10B2、5W-0 ビルド）。
- 後継 4BB9F62C は 20:42:40 時点で稼働継続、video_auth=3。検出113／表示111、translation_error 2（上記 id 3 のみ）。新規 .ips なし。capture_stall・ocr_error・screen_ocr_stalled なし。表示遅延は概ね 200〜500ms（起動直後の 4BB9F62C id 2 のみ 1,377ms）。
- 19:52ビルドの読むモード結合のユーザー目視確認はまだ取れていない。

## 次回チェック（20:54）で見るもの

- 5W-1 の節目報告（全画面 match 23/60 の原因、暖機・メモリの実測）。
- Vision 詰まりの再発と 5W-0 の誤検知の有無。
- 指示チップの未表示（Approach Andrew 等）の原因。
- 4BB9F62C の 20:39:57 以降の増分。
