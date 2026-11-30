# 監督ノート 0154（2026-11-29（日）01:54、新ビルドのセッション A245175A の 01:48:49-01:57:43 の増分より）

0124・0140・0143・0139 は適用・push 済み（main 7ce9f00）。以下は新ビルドで新たに見つかった誤訳。0124・0139 と同じ辞書・スラングでの対応でよい。

## 新たな誤訳（原文 → 現在の訳）

- "I'm good. Thanks for the cash." → 「うまいよ。ありがとう。」（01:56:20。"I'm good" は「大丈夫」「いいよ」。slang_normalized で cash→money に正規化済みだが "I'm good" の訳が誤り）
- "$ in your mailbox. You bailed me out again bro! You got away right? Tell me you got away. LMK!" → 「郵便受けに。また俺を逃がしやがったな、お前！逃げ切ったんだろ？逃げ切ったって言ってくれよ。くそくらえ！」（01:56:20。"bailed me out" は「助けてくれた」「保釈金を払ってくれた」、"LMK!" は「教えてくれ！」）
- "TIREDNESS KILLS DAINK" → 「疲れ果てた KILLS デインク」（01:53:14。OCRゴミ "DAINK" は "DRINK" の誤読と思われる。"KILLS" も未訳）
- "MEET BRIAN" → 「ミート ブライアン」（01:50:24。ミッション目標。「ブライアンに会え」「ブライアンと会う」）
- "TO GET" → 「TO ゲット」（01:51:46）、"- VIEW ON MAP" → 「VIEW ON マップ」（01:50:20。英語のまま残る部分）
- "1.40 km" → 「1.40」（01:50:20。単位 km が落ちる）
- "You can manage your loadout in your trunk For any Ammu- Nation • ahead of a job." が行ごとに分割されて訳され、"or any Ammu-" → 「あるいはどんなアムー――」、"Nation • ahead of a job." → 「ネイション • 仕事に先んじる。」（01:53:52。折り返し文の分割訳。"You can manage your loadout in your trunk" 単独では「トランクに荷物を詰め込めるぞ。」と正しく出る）

## 要確認（表示への影響がログだけでは断定できないもの）

- 空訳のブロック: "CAMERA 1/2/3 O"、"J26 4B7"、"COOP"、"STYLE"、"SOUVENIR"、"PER 5."、"PaL!" が reading_block_translated で訳 ''（01:50-01:51）。reading_overlay_displayed はブロック数しか持たないため、パネルに空白行として出ているかはログから断定できない。パネル表示で空白行が出ていないか確認すること。
- 字幕の断片化: id=9「ブライアン：この15年、ずっとこの…… テーブル、」、id=35「あの下劣なクソ野郎が、勝手に栓を抜けると思ってんならな。俺に、」など、OCR の行区切りで訳が途中で切れる例あり。

## 健全性のメモ（対応不要・様子見）

- 01:48:50 セッション開始直後に ocr_worker_unavailable（subtitle, noIdleWorker）1件。その後字幕 62/62 表示されており、起動時の単発とみる。
- 01:56:31 subtitle ワーカーがタイムアウトで再起動（slot 0）。その後も字幕表示は継続（id 42-62）。
- 録画 FreeCapture-2026-11-29-015201.mp4 は 01:52:01 開始、字幕オン。01:57:43 時点で停止イベントなし。0140 の実録画確認は録画終了後に監督が行う。
