# 監督ノート 2026-11-28（土）20:12 JST（チェック 20:09 窓 19:56:20–20:09:39）

## 前提
- ユーザーがプレイ中で 19:52 ビルドの目視確認中のため、セッション内メッセージは送らない。次バッチの指示として置く。
- Claude は 19:52:38 以降トランスクリプト無更新で wrap-up・待機中。1957 ノートは未読のまま。
- アプリ健全：セッション 4EA4465D 稼働中、capture_start video_auth=3／audio_auth=3、ストール・クラッシュ・新規 .ips なし。検出 54／表示 53、表示遅延 205〜882ms。

## 次バッチ候補（今窓で新たに確認したもの）

### 1. 「1 do」OCR誤読の再表示（最優先）
- 原文 `Clerk: Hang on, bro, just listen... Brian doesn't care about you...\n1 do.`（"I do." の誤読）が 20:03:40 に「店員：ちょっと待てよ、おい、いいか…ブライアンはお前のことなんて気にしてない…1 do。」と表示。
- 20:03:43 には正しい `I do.` が「気にしてるよ。」と表示されたのに、20:03:45 に誤読版が**再表示**された（同一訳の重複表示 x2）。
- 残作業3の重複防止がこのフリッカー系ではまだ完全ではない。誤読版が正しい版で上書きされた後は再表示しないこと。「1 do」のような `1`＋短語の OCR 断片は字幕化前に落とすか、"I do" へ正規化する候補。

### 2. 指示チップへの OCR ゴミ混入
- 20:06:47、原文 `¿ you can\nNEVER\nhave enóuı\nCHEESI\nHold oo to view nearby locations` が1チップで表示され、ゴミ行が「できるかよ／絶対に／できないなんて／クソッ！」と訳されて出た。
- 指示チップは1行の指示文のみを通し、複数行の混入や非指示行は表示前に落とすこと。

### 3. 「Hold o to view nearby locations」の訳割れ
- 20:06:45「近くの場所を見るために待機してろ。」→ 20:06:49「近くの場所を見るには「保持」してくれ。」と、4秒で2通りに割れた。
- Hold＝長押しの固定訳を辞書に入れること（例：「○長押しで近くの場所を見る」）。ボタン表記 `o`／`oo` の OCR 揺れも吸収すること。

### 4. 「lockup」→「監獄／留置場」の誤訳
- 20:06:51 `Select Brian's Lockup af` →「ブライアンの監獄を選ぼうぜ」（`af` は OCR 断片）。
- 20:06:57 `Stash the acid in Brian's lockup` →「ブライアンの留置場にLSDをぶち込んでおけ。」
- lockup＝貸倉庫・保管庫への固定訳を入れること。

### 5. 字幕のスラング・慣用句の誤訳（few-shot／辞書へ）
- id 46 `Jason: I got some acid, though. That cover your cut?` →「あ、アシ持ってきた。切り傷のカバーか？」—— acid→「アシ」、cut（取り分）→「切り傷」は誤訳。acid はアシッド／LSD、cut は取り分・分け前で固定すること。
- id 38 `Place uses an honor system bro, and we're in a low trust society.` →「店は名誉制度を採用してるんだぜ」—— honor system→「名誉制度」は直訳の誤り。性善説／自己申告制で固定すること。
- id 43 `Hope Brian's cool with acid instead of rent.` →「ブライアンが家賃じゃなくてLSDで落ち着いてるといいな。」—— cool with→「落ち着いてる」も弱い。

### 6. その他（継続観察）
- id 54 `•o o`（OCRゴミ）は翻訳エラー2回（Plamo returned text without Japanese characters）で表示されず。正しい挙動だが、ゴミ行は翻訳前に落として translation_error を減らす候補。
- 読むモードの断片 OCR 訳崩れは継続：`WKTI\nNE KNOW THE TRUT`→「NE わかった。 THE クソッ！」、`TRINGS\nGET HOT`→「以上。／了解。 暑いな。」、`3 AXLES`→「3 アクセル」。
- 部分状態の吹き出し（id 26→27→28 で同じ2行が3表示に重なる）は既知の未対応事項として残る。
- 「In Spanish:」「heat」「Pay 'n' Spray」は今窓では再発なし。メニューアイコン文字化けも今窓では再現なし（メニュー画面が出ていない可能性あり）。
- 話者名は安定（ジェイソン／ブライアン／店員／地元の奴・連中／観光客／運転手）。

## 参考：今窓の数字
- 検出 54／表示 53／translation_started 55／translation_error 2／translation_line_failed 1（`-WordeR`）／capture_stall 0／ocr_error 0／ストール 0／新規 .ips 0。
- 読む表示 56／クリア 19／TTLクリア 2／中断 1、display→clear 中央値 3.0秒・最大 23.0秒（10ブロック）。
- 指示チップ 表示 10／検出 14。
