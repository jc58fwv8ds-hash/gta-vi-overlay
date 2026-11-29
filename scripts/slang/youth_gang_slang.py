"""Youth (Gen Z / 2020s) and gang slang for data/slang.json (supervisor note 1113).

Sources (term lists; the meanings below are our own Japanese, not copied):
- Wikipedia, "Glossary of 2020s slang" (formerly "List of Generation Z slang"),
  https://en.wikipedia.org/wiki/Glossary_of_2020s_slang, wikitext read 2026-11-29.
- Missouri State Highway Patrol, "Gangs: What You Should Know / The Gang
  Glossary" (SHP-543 C, 8/2021; source cited there: U.S. Department of Justice),
  https://www.machs.mo.gov/MSHPWeb/Publications/Brochures/documents/SHP-543C.pdf

Same rules as the DEA import (note 1025): a coined form that is not an
ordinary English word is rewritten to plain English before translation
(R); a form that is also an ordinary word, or ambiguous, gets
"context": true with a Japanese meaning and a note (C). Existing entries win.
Left out: emoji entries, terms about real politicians, slurs aimed at a
people, and one- or two-character forms (as in the DEA import).
"""
import json, sys

GENZ_NOTE = '若者言葉（2020年代）。この意味で使われているときだけ。普通の意味ならそのまま訳す'
GANG_NOTE = 'ギャング用語（ミズーリ州ハイウェイパトロールの用語集）。この意味で使われているときだけ。普通の意味ならそのまま訳す'

# (term, kind, value[, note])  kind R = rewrite to English, C = context (Japanese meaning)
GENZ = [
 ('and I oop', 'R', 'oops, oh my'), ('aura', 'C', '存在感・カリスマ（の評価）'), ('aura farming', 'R', 'trying to look cool'),
 ('ate', 'C', '完璧にやってのけた'), ('baddie', 'C', 'イケてる自信満々の女（英国では「悪役」）'), ('ball knowledge', 'C', 'マニアックな知識'),
 ('based', 'C', '周りに流されない（いいぞ）'), ('basic', 'C', 'ありきたりで流行に乗るだけの'), ('bars', 'C', '最高のラップの歌詞'),
 ('BDE', 'R', 'confident energy'), ('beige flag', 'C', '良くも悪くもない癖'), ('bet', 'C', 'いいよ・了解'),
 ('bffr', 'R', 'be for real'), ('big back', 'C', '大食いのデブ（悪口）'), ('big yikes', 'R', 'so embarrassing'),
 ('blud', 'R', 'bro'), ('bop', 'C', '尻軽（悪口）'), ('brain rot', 'C', 'ネットに毒された状態'), ('buns', 'C', 'ひどい・ダサい'),
 ("bussin'", 'R', 'really good'), ('bussin', 'R', 'really good'), ('canon event', 'C', '避けられない出来事（通過儀礼）'),
 ('caught in 4K', 'R', 'caught red-handed on camera'), ('chopped', 'C', 'ブサイク・イケてない'), ('chud', 'R', 'creep'),
 ('clanker', 'R', 'robot'), ('clapback', 'R', 'comeback'), ('cook', 'C', 'うまくやる（let him cook＝任せとけ）'),
 ('cooked', 'C', '終わってる・ヤバい状況'), ('cracked', 'C', 'めちゃくちゃうまい'), ('crash out', 'C', 'キレる・ブチ切れる'),
 ('crine', 'R', 'crying laughing'), ('dead', 'C', '笑い死ぬ（ウケる）'), ('delusionship', 'R', 'one-sided imaginary relationship'),
 ('dih', 'R', 'dick'), ('drip', 'C', 'イケてる服・オシャレ'), ('face card', 'C', '顔面偏差値・美貌'),
 ('fanum tax', 'R', 'food stolen by a friend'), ('fine shyt', 'R', 'very hot person'), ('fire', 'C', '最高・イケてる'),
 ('fit', 'C', '服装・コーデ（outfit）'), ('flop era', 'R', 'unpopular phase'), ('flow state', 'C', '集中している状態'),
 ('function', 'C', 'パーティー・集まり'), ('gagged', 'C', '驚いて言葉を失った'), ('gas', 'C', '最高・アツい'),
 ('geeked', 'C', 'ハイになってる・テンション上がってる'), ('ghost', 'C', '連絡を絶つ（音信不通にする）'), ('ghosted', 'C', '連絡を絶たれた'),
 ('glaze', 'C', '褒めちぎる・持ち上げすぎる'), ('glizzy', 'R', 'hot dog'), ('glow-up', 'R', 'big improvement in looks'),
 ('gng', 'R', 'the gang'), ('GOAT', 'C', '史上最高（Greatest Of All Time）'), ('good boy', 'C', '（皮肉で）よくできました'),
 ('goofy ahh', 'R', 'goofy-ass'), ('grape', 'C', '性的暴行の隠語（ネット）'), ('green flag', 'C', '好ましい点'),
 ('gyatt', 'R', 'nice butt'), ('gyat', 'R', 'nice butt'), ('hawk tuah', 'R', 'crude oral-sex joke'),
 ('hb', 'C', '親友（homeboy）'), ('hg', 'C', '親友（homegirl）'), ('hit different', 'R', 'feel especially good'),
 ('ick', 'C', '冷める瞬間・生理的に無理になる感じ'), ('icl', 'R', "I can't lie"), ('iPad kid', 'R', 'screen-addicted kid'),
 ("it's joever", 'R', "it's over"), ('Karen', 'C', '文句ばかり言う迷惑な女（クレーマー）'), ('KMS', 'R', 'kill myself'),
 ('KYS', 'R', 'kill yourself'), ('L', 'C', '負け・ダメ'), ('L+Ratio', 'R', 'you lose and nobody agrees with you'),
 ('L + ratio', 'R', 'you lose and nobody agrees with you'), ('larp', 'C', '〜のふりをする（なりきり）'), ('lit', 'C', '最高に盛り上がってる'),
 ('locked in', 'C', '集中モードに入ってる'), ('lowkenuinely', 'R', 'kind of honestly'), ('main character', 'C', '主人公気取り'),
 ('mid', 'C', '微妙・普通'), ('moots', 'R', 'mutual followers'), ('nepo baby', 'R', 'child of famous parents'),
 ('nothing ever happens', 'C', '（皮肉で）どうせ何も起きない'), ('nugu', 'R', 'unknown group'), ("oh that's not", 'C', 'それはないわ'),
 ('OK boomer', 'R', 'whatever, old man'), ('only in Ohio', 'R', 'only in a weird place like that'), ('oof', 'R', 'ouch'),
 ('oomf', 'R', 'one of my followers'), ('opp', 'C', '敵（敵対する相手）'), ('owned', 'C', 'ボコボコにされた・完敗'),
 ('peak', 'C', '最高（の出来）'), ('pick-me', 'R', 'attention-seeker'), ('pmo', 'R', 'pisses me off'),
 ('polyester', 'C', '安っぽい・本物じゃない'), ('pushing P', 'R', 'keeping it classy'), ('ratio', 'C', '（SNSで）反論の方が支持された'),
 ('rage-bait', 'R', 'post made to make people angry'), ('red flag', 'C', '危険信号（ヤバい兆候）'), ('rizz', 'R', 'charm'),
 ('Roman Empire', 'C', 'つい考えてしまうこと'), ('salty', 'C', 'ムカついてる・すねてる'), ('sheesh', 'R', 'wow'),
 ('shook', 'C', '動揺した・ビビった'), ('sigma', 'C', '一匹狼の成功者（を気取る人）'), ('simp', 'R', 'pathetic suck-up'),
 ('son', 'C', '（呼びかけ）お前・おい'), ('situationship', 'R', 'undefined relationship'), ('skibidi', 'R', 'nonsense'),
 ('skill issue', 'R', "that's on you for being bad"), ('slaps', 'C', '（曲などが）最高'), ('slay', 'C', 'キメる・最高にやる'),
 ('slop', 'C', '低品質なネットのゴミ（AI製など）'), ('snatched', 'C', 'キマってる・最高に美しい'), ('stan', 'C', '熱狂的に推す（ファン）'),
 ('sussy baka', 'R', 'suspicious fool'), ('sus', 'C', '怪しい'), ('sybau', 'R', 'shut up'), ('syfm', 'R', 'shut your fucking mouth'),
 ('tea', 'C', '噂話・ゴシップ'), ('ts', 'C', 'これ（this shit）'), ('ts pmo', 'R', 'this pisses me off'),
 ('ts frying me', 'R', 'this is killing me'), ('tuff', 'R', 'cool'), ('tweaking', 'C', 'おかしくなってる・イカれてる'),
 ('twin', 'C', '親友（双子みたいな仲）'), ('unalive', 'R', 'kill'), ('unc', 'R', 'old man'),
 ('understood the assignment', 'R', 'did exactly what was needed'), ('vaguepost', 'R', 'cryptic post'), ('vibe check', 'R', 'mood check'),
 ('W', 'C', '勝ち・最高'), ('washed', 'C', '落ちぶれた・もう終わってる'), ('who is this diva', 'R', 'who is this fabulous person'),
 ('yap', 'C', 'ペラペラしゃべる'), ('yapping', 'C', 'ペラペラしゃべること'), ('yassify', 'R', 'glam up with filters'),
 ('you good?', 'C', '大丈夫か？'), ('zaza', 'R', 'weed'), ('zesty', 'C', 'オネエっぽい'), ('acoustic', 'C', '（悪口）バカ'),
 ('coworker music', 'R', 'bland music'), ('code rot', 'R', 'broken'), ('edge', 'C', '（性的な意味で）寸止めする'),
 ('fah', 'C', '（叫び声のネタ）'), ('gooning', 'R', 'zoning out'), ('nostalgia-baiting', 'R', 'cashing in on nostalgia'),
 ('six-seven', 'C', '意味のないネタ（6 7）'), ('Bean Soup Theory', 'R', 'people derailing a post'),
 ('bussy', 'R', 'ass'), ('serving cunt', 'R', 'acting boldly fabulous'), ('goated', 'R', 'the best'),
]
GANG = [
 ('banger', 'C', 'ギャングの一員（撃つ人）'), ('banging', 'C', 'ギャングの抗争・暴力'), ('BG', 'C', '若いギャング（baby gangster）'),
 ('blessed in', 'C', '（メンバーの口利きで）ギャングに入った'), ('busted a cap', 'R', 'shot at someone'), ('buster', 'C', 'なりすましのギャング・腰抜け'),
 ('cap', 'C', '弾丸（to cap＝殺す）'), ('CK', 'C', 'クリップス殺し（Crip killer）'), ('BK', 'C', 'ブラッズ殺し（Blood killer）'),
 ('colors', 'C', 'ギャングの色（所属を示す服）'), ('do work', 'C', '（強盗や銃撃などの）犯罪をやる'), ('down for mine', 'C', '自分の身は自分で守れる'),
 ('down with the set', 'C', 'ギャングの縄張りにいる・仲間だ'), ('dressed down', 'C', 'ギャングの色を身につけている'), ('5-0', 'C', '警察（サツ）'),
 ('flying your colors', 'C', 'ギャングの色を見せつける'), ('G', 'C', 'ギャング（gangster）'), ('gangbanger', 'R', 'gang member'),
 ('gangbanging', 'R', 'gang activity'), ('GAT', 'C', '銃'), ('hood', 'C', '地元・縄張り（neighborhood）'), ('hoodsta', 'R', 'gangster'),
 ('jack', 'C', '襲って奪う（強盗）'), ('jet', 'C', '急いで逃げる'), ('jump on', 'C', '脅す・袋叩きにする'),
 ('jumped in', 'C', '（入会儀式で）袋叩きにされて入った'), ('jumped out', 'C', '（脱退の儀式で）袋叩きにされて抜けた'),
 ('killa', 'C', '殺し屋'), ("loc's", 'C', '黒いサングラス'), ('locs', 'C', '黒いサングラス'), ('the man', 'C', '警察・お上'),
 ('new jack', 'C', '新入りの目立ちたがり'), ('OG', 'C', '古参の大物ギャング（original gangster）'), ('packing', 'C', '銃を持っている'),
 ('popped a cap', 'R', 'shot at someone'), ('posse', 'C', '仲間・一味'), ('put in work', 'C', '（銃撃などの）仕事をする'),
 ('queen', 'C', 'ギャングの女性メンバー'), ('rank-out', 'C', '（警察の前で）所属を認めなかった'), ('rock it up', 'C', 'コカインをクラックにする'),
 ("rollin' good", 'R', 'selling drugs'), ('rollin good', 'R', 'selling drugs'), ('saggin', 'C', 'ズボンを下げてはく（刑務所風）'),
 ('set', 'C', 'ギャングの組・縄張り'), ('shotcaller', 'C', '指示を出す幹部'), ('shot caller', 'C', '指示を出す幹部'),
 ('shout', 'C', '挨拶・認める合図'), ('snow white', 'C', 'コカイン'), ('spot', 'C', 'ブツや銃を置く売人の家'),
 ('strapped', 'C', '銃を持っている'), ('sweated', 'C', '警察に問い詰められた'), ('tag', 'C', '通り名・落書き（タグ）'),
 ('TG', 'C', 'ちびギャング（tiny gangster）'), ("wet 'em up", 'R', 'stab or shoot them'), ('wet em up', 'R', 'stab or shoot them'),
]

def main(slang_path):
    slang = json.load(open(slang_path))
    existing = {e['from'].lower() for e in slang}
    added, stats = [], {'genz_rewrite': 0, 'genz_context': 0, 'gang_rewrite': 0, 'gang_context': 0, 'skipped_existing': 0}
    for source, rows, note, label in [('Wikipedia: Glossary of 2020s slang', GENZ, GENZ_NOTE, 'genz'),
                                      ('Missouri State Highway Patrol SHP-543C', GANG, GANG_NOTE, 'gang')]:
        for term, kind, value in rows:
            key = term.lower()
            if len(term) <= 2:
                # As in the DEA import: one- and two-character forms (L, W,
                # G, OG, ts) would match far too many lines.
                stats['skipped_short'] = stats.get('skipped_short', 0) + 1; continue
            if key in existing:
                # The existing entry wins; a second meaning is added to its
                # note so the model still hears of it ("fire": DEA drug term
                # and youth "great").
                stats['skipped_existing'] += 1
                for entry in slang:
                    if entry['from'].lower() == key and entry.get('context') and kind == 'C' \
                            and value not in entry.get('note', '') and value != entry['to']:
                        tag = '若者言葉' if label == 'genz' else 'ギャング用語'
                        entry['note'] = entry.get('note', '') + f'。{tag}では「{value}」'
                        stats['merged_meaning'] = stats.get('merged_meaning', 0) + 1
                continue
            existing.add(key)
            if kind == 'R':
                added.append({'from': term, 'to': value, 'source': source}); stats[label + '_rewrite'] += 1
            else:
                added.append({'from': term, 'to': value, 'context': True, 'note': note, 'source': source})
                stats[label + '_context'] += 1
    rewrites = sorted([e for e in added if not e.get('context')], key=lambda e: -len(e['from']))
    contexts = [e for e in added if e.get('context')]
    # New rewrites go before the old list so longer phrases win; contexts at the end.
    base_rewrites = [e for e in slang if not e.get('context')]
    base_contexts = [e for e in slang if e.get('context')]
    json.dump(rewrites + base_rewrites + base_contexts + contexts, open(slang_path, 'w'), ensure_ascii=False, indent=2)
    print(json.dumps(stats, ensure_ascii=False))

if __name__ == '__main__':
    main(sys.argv[1])
