# 追補11: 右下プロンプトの取りこぼし（2026-12-02（水）21:03 実地報告）

発端: 20:49の動画（ケントンの店）と21:03の報告3件。SELL のチップだけ出て、
TREASURE HUNTING と KENTON にはチップが無い。セッション D89B4D7D のログで確定:

- 11:49:20 "KF* KENTON" — 人物アイコンのOCRノイズ "KF*" が promptCore で
  落ちず、コアが "KF* KENTON" のまま翻訳→空訳→ instruction_line_dropped_empty
  で行ごと消失（2回）。
- 11:49:17 "L TREASURE HUNTING" — ✕アイコンのノイズ "L" 付きの行が、
  会話の話題（treasure hunting）と語を共有したため表示段の字幕照合に
  引っかかり instruction_subtitle_excluded (stage=display) で除外。
  訳せた回（11:48:31）も「お宝 狩りだ」とプロンプトに不向きな訳。
- 誤訳: Jason "Can't be mad at that." →「怒るわけないだろ」は idiom の
  取り違え。正しくは「文句なしだろ」。few-shot に1組追加する。

## 修正

- F1: promptCore の端トークン除去に「記号を含むトークン」を追加（KF* 型）。
- F2: プロンプト行の訳が空でも行を捨てず、原文のままチップを出す
  （人名は訳不要。「翻訳放棄」に見える無言の消失をなくす）。
  ログは instruction_line_shown_source。
- F3: 字幕除外（候補段・表示段の両方）にプロンプト形状ガードを追加。
  短い全大文字のプロンプト行は、会話と語を共有しても字幕として除外しない。
- F4: 固定訳 treasure hunting → 宝探し。
- F5: few-shot に "Can't be mad at that." →「文句なしだろ。」を追加。

実地検証は次のプレイまで未検証。「直した」とは言わない。
