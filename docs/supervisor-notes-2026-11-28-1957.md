# 監督指示（2026-11-28（土）19:57、草の者）— 19:54チェックの次バッチ候補

## 19:52ビルド（読むモード結合）の確認
- 結合は効いている（19:52:36、4行吹き出しが1つの流れる訳に）。ただし同じ吹き出しがOCRで1行ずつの別ブロックに割れると、旧来の行単位訳が残る（19:52:42「I'm good. Thanks for the」→「大丈夫だ。ありがとな。」／「cash.」→「金。」）。部分吹き出し問題（残作業3／5）と合わせて見ること。
- 字幕側でも同じセリフが2回出て訳が割れた（19:52:29「I'm good. Thanks for the cash.」→「いいよ。金を\nありがとな。」、19:52:37→「大丈夫だ。金を\nありがとな。」）。「金をありがとな」は日本語として壊れている（動詞なし）。

## 今窓で再発した誤訳（原文→訳、そのまま）
1. 「In Spanish:」の直訳が再発（2件）
   - 「Locals: In Spanish: Sucker!」→「地元の連中：スペイン語で：カモ野郎！」（19:44:05）
   - 「Stranger: In Spanish: Hey! Stop that.」→「見知らぬ男：スペイン語で：おい！やめろよ。」（19:47:31）
   19:39チェックでも指摘済み。字幕側で「In Spanish:」を落とすか、話者注として扱うこと。
2. 「heat」→「熱／暑い場所」の誤訳が再発（2件）
   - 「Cops will recognize you faster in areas with heat if you haven't changed your appearance and clothing」→「マジで、見た目と服装を変えてないと、暑い場所では警官に見つかりやすくなるぞ。」（19:46:28）
   - 「Use the map where you still have heat.」→「地図を使え\nまだ熱がある場所をな。」（19:52:00、新ビルドでも再発）
   heat＝手配レベル（指名手配の熱さ）の固定訳を辞書に入れること。
3. 「Pay 'n' Spray」の誤訳（字幕側のみ。指示チップ側は正しい）
   - 「Pay 'n' Sprays vehicles so the cops can't recognize them」→「警官に気づかれないように、車に催涙スプレーを撒け。」（19:45:24）
   - 「Brian: Pay and spray, Peyton's Scrapyard in Hamlet.」→「ブライアン：金を払ってスプレーしろ、ハムレットのペイトンズ・スクラップヤードだ。」（19:45:03）
   指示チップは「Take the Phoenix to the Pay 'n" Spray」→「フェニックスをペイ・アンド・スプレーに連れて行け。」と正しく訳せている。字幕側も店名として固定すること。
4. 指示チップ「Hold LI to open your loadout」の訳が3通りに割れた
   - 「LIを持って、弾薬を開けろ。」（19:49:12／19:49:36）
   - 「リーを押さえて、弾薬を撃て。」（19:49:23／19:49:26、OCRの Li を人名「リー」と誤読）
   loadout＝装備画面の固定訳と、L1/LI の表記ゆれ吸収を検討すること。
5. メニュー画面のアイコン文字化けは新ビルドでも残存
   - 19:52:14「m Game」→「mゲーム」、「Ni Settings」→「ニ・セッティングス」（19:31指摘のまま）
   次バッチ候補として残す。
6. その他、辞書・few-shot候補
   - 「Brian: I been divorced enough times to have storage」→「ブライアン：離婚回数は十分だから、もう十分だ。」（19:45:14。storage＝保管場所の話が落ちている）
   - 「TIRE AND RUBBER PRODUCTS」→「トイレ そして 強盗 商品」（19:46:09。TIRE→トイレ、RUBBER→強盗）
   - 「LMK!」→「くそくらえ！」（19:52:36、読むモード結合後の訳文内。let me know の意）

## 健全性（今窓 19:43:18–19:56:19）
- 重複表示（同一訳の再表示）はゼロ。残作業3の修正は今窓でも有効。
- ストール・クラッシュなし（capture_stall 0／ocr_error 0／subtitle_ocr_stalled 0／vision_wedged 0／新規 .ips 0）。translation_error 0。
- 検出34／表示34、表示遅延 200〜443ms。現行セッション 4EA4465D（19:52:11〜稼働中）。
- 話者名は安定（Staff Member→スタッフ、Cops→警官たち、Stranger→見知らぬ男）。
