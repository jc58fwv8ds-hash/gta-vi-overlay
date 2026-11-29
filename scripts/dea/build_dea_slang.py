"""Builds the DEA slang entries for data/slang.json (supervisor note 1025).

Source: DEA Intelligence Report DEA-HOU-DIR-022-18 (July 2018), "Slang Terms
and Code Words: A Reference for Law Enforcement Personnel", dea.gov,
https://www.dea.gov/sites/default/files/2018-07/DIR-022-18.pdf (public
government document).

Input: the classified terms (term, meanings, class) made from the PDF text by
scripts/dea/classify.swift. Output: entries in slang.json's form.
- class "rewrite": a coined word that is not an English or Spanish word or a
  name -> rewritten to plain English before translation (subtitles too).
- everything else -> "context": true (never rewritten; the reading prompt says
  the slang meaning applies only where the context fits), with a note.
- 1-2 character terms and bare numbers are left out (they would match almost
  every line: E, X, Go, Up, 7, 62, 420).
Existing slang.json entries win over DEA entries with the same "from".
"""
import json, re, sys

JA = {
 'Acetaminophen and Oxycodone Combination (Percocet®)': ('パーコセット（鎮痛薬）', 'Percocet pills'),
 'Alprazolam (Xanax®)': ('ザナックス（抗不安薬）', 'Xanax pills'),
 'Amphetamine': ('アンフェタミン', 'amphetamine'),
 'Amphetamine and Dextroamphetamine Combination (Adderall®)': ('アデロール', 'Adderall pills'),
 'Buprenorphine and Naloxone Combination (Suboxone®)': ('サボキソン', 'Suboxone'),
 'Clonazepam (Klonopin®)': ('クロノピン（抗不安薬）', 'Klonopin pills'),
 'Cocaine': ('コカイン', 'cocaine'),
 'Crack Cocaine': ('クラック・コカイン', 'crack cocaine'),
 'Ecstasy/MDMA/Molly': ('エクスタシー（MDMA）', 'ecstasy'),
 'Fentanyl and Fentanyl Derivatives': ('フェンタニル', 'fentanyl'),
 'Flunitrazepam (Rohypnol®)': ('ロヒプノール', 'Rohypnol'),
 'GHB (Gamma-Hydroxybutyric Acid)': ('GHB', 'GHB'),
 'Heroin': ('ヘロイン', 'heroin'),
 'Hydrocodone (Norco®, Vicodin®, Lorcet®)': ('ヒドロコドン（バイコディン）', 'Vicodin pills'),
 'Hydromorphone (Dilaudid®)': ('ヒドロモルフォン', 'Dilaudid pills'),
 'Ketamine (Ketalar®)': ('ケタミン', 'ketamine'),
 'Khat': ('カート（覚醒作用のある葉）', 'khat'),
 'LSD (Lysergic Acid Diethylamide)': ('LSD', 'LSD'),
 'Marijuana': ('マリファナ', 'weed'),
 'Marijuana Concentrates/Hash Oil': ('大麻濃縮物（ハッシュオイル）', 'hash oil'),
 'Mescaline/Peyote': ('メスカリン（ペヨーテ）', 'peyote'),
 'Methamphetamine': ('覚醒剤（メス）', 'meth'),
 'Methylphenidate (Ritalin®, Concerta®, Daytrana®)': ('リタリン', 'Ritalin pills'),
 'Morphine': ('モルヒネ', 'morphine'),
 'Opium': ('アヘン', 'opium'),
 'Oxycodone (Oxycontin®, Roxicodone®, Oxaydo®)': ('オキシコドン', 'oxycodone pills'),
 'PCP (Phencyclidine)': ('PCP（エンジェルダスト）', 'PCP'),
 'Promethazine': ('プロメタジン（咳止めシロップ）', 'cough syrup'),
 'Psilocybin Mushrooms': ('マジックマッシュルーム', 'magic mushrooms'),
 'Synthetic Cannabinoids': ('合成大麻', 'synthetic weed'),
 'Synthetic Cathinones': ('合成カチノン（バスソルト）', 'bath salts'),
 'Steroids': ('ステロイド', 'steroids'),
 'U-47700': ('U-47700（合成オピオイド）', 'synthetic opioid'),
}
EXTRA = {  # additional sections: meaning -> (Japanese, English)
 'AK-47': ('AK-47', 'AK-47'), 'Firearms': ('銃', 'guns'), 'Handgun': ('拳銃', 'handgun'), 'Knife': ('ナイフ', 'knife'),
 'Long Weapon': ('長物（ライフルなど）', 'long gun'), 'Rifles': ('ライフル', 'rifles'), 'Weapon': ('武器', 'weapon'),
 'One-Quarter Gram': ('0.25グラム（薬物の量）', ''), 'One-Half Gram': ('0.5グラム（薬物の量）', ''),
 'One Gram': ('1グラム（薬物の量）', ''), 'Two Grams': ('2グラム（薬物の量）', ''), 'Ten Grams': ('10グラム（薬物の量）', ''),
 'One-Quarter Kilogram': ('250グラム（薬物の量）', ''), 'One Kilogram': ('1キロ（薬物の量）', ''),
 'Five Kilograms': ('5キロ（薬物の量）', ''), 'Twenty Kilograms': ('20キロ（薬物の量）', ''), 'Fifty Kilograms': ('50キロ（薬物の量）', ''),
 'One-Quarter Ounce': ('4分の1オンス（薬物の量）', ''), 'One Ounce': ('1オンス（薬物の量）', ''), 'One Pound': ('1ポンド（薬物の量）', ''),
 'Quantity of Twenty': ('20個（薬物の量）', ''),
 'Bogota, Colombia': ('ボゴタ（コロンビア）', ''), 'Border Between Guatemala And Mexico': ('グアテマラとメキシコの国境', ''),
 'Calexico': ('カレキシコ', ''), 'Cali, Colombia': ('カリ（コロンビア）', ''), 'California': ('カリフォルニア', ''),
 'Chicago': ('シカゴ', ''), 'Costa Rica': ('コスタリカ', ''), 'Dominican Republic': ('ドミニカ共和国', ''),
 'Guadalajara, Mexico': ('グアダラハラ（メキシコ）', ''), 'Guatemala': ('グアテマラ', ''), 'Honduras': ('ホンジュラス', ''),
 'La Tola, Colombia': ('ラ・トラ（コロンビア）', ''), 'Las Vegas': ('ラスベガス', ''), 'Limones, Ecuador': ('リモネス（エクアドル）', ''),
 'Los Angeles': ('ロサンゼルス', ''), 'Medellin, Colombia': ('メデジン（コロンビア）', ''), 'Mexicali': ('メヒカリ', ''),
 'Mexico': ('メキシコ', ''), 'Mexico City': ('メキシコシティ', ''), 'New York': ('ニューヨーク', ''), 'Panama': ('パナマ', ''),
 'Phoenix': ('フェニックス', ''), 'San Diego': ('サンディエゴ', ''), 'Tijuana': ('ティフアナ', ''), 'Tumaco, Colombia': ('トゥマコ（コロンビア）', ''),
 'Border Patrol Police': ('国境警備隊', ''), 'Bulk Money In US Currency': ('大量の米ドル現金', ''), 'Checkpoints': ('検問所', ''),
 'Cocaine About To Be Delivered': ('引き渡し間近のコカイン', ''), 'Cocaine Shipment': ('コカインの積み荷', ''),
 'Contacts To Get Something Done': ('話をつけられるコネ', ''), 'Coordinates Of Maritime Rendezvous Sites And Smuggling Route': ('海上の受け渡し地点と密輸ルートの座標', ''),
 'Crossing': ('国境越え', ''), 'Cutting Agent': ('混ぜ物（かさ増し剤）', ''), 'Dispatch of a Cocaine Shipment': ('コカインの発送', ''),
 'Drug Courier': ('運び屋', ''), 'Drug Dealer': ('売人', ''), 'Drug Loads': ('薬物の積み荷', ''), 'Drug Potency': ('薬物の効き目', ''),
 'Drug Proceeds': ('薬物の売上金', ''), 'Drug Source of Supply': ('仕入れ元', ''), 'Drug Stash': ('薬物の隠し場所', ''),
 'Gang Member': ('ギャングの一員', ''), 'Hidden Compartment': ('隠し収納', ''), 'Hideout for Criminals': ('犯罪者の隠れ家', ''),
 'Impression Marking On a Kilogram Of Cocaine': ('コカイン1キロに押された刻印', ''), 'Informant': ('密告者', ''), 'Jail': ('留置所', ''),
 'Kidnappers': ('誘拐犯', ''), 'Large Truck Used To Transport Drugs': ('薬物運搬用の大型トラック', ''), 'Law Enforcement': ('警察・取締機関', ''),
 'Load Vehicles': ('運搬車両', ''), 'Maritime Voyage Of 100 Miles': ('100マイルの航海', ''), 'Maritime Voyage Of 100 Miles to Return': ('100マイルの帰りの航海', ''),
 'Mexican Soldiers': ('メキシコ兵', ''), 'Mexican State Police': ('メキシコの州警察', ''), 'Mexicans': ('メキシコ人', ''), 'Money': ('金（カネ）', ''),
 'Murder': ('殺し', ''), 'Naval Reconnaissance Aircraft': ('海軍の偵察機', ''), 'One Million Colombian Pesos': ('100万コロンビア・ペソ', ''),
 'Overdose': ('過剰摂取', ''), 'Overdosed on heroin (but was revived by EMS)': ('ヘロインで過剰摂取した（救急で蘇生）', ''),
 'Person Watching Over Stored Cocaine': ('コカインの見張り番', ''), 'Police': ('警察（サツ）', ''), 'Police Car': ('パトカー', ''),
 'Poor Quality Product': ('質の悪いブツ', ''), 'Prison': ('刑務所', ''), 'Refueling Boat': ('給油船', ''),
 'Refueling Cocaine Transporting Boats At Sea': ('コカイン運搬船への海上給油', ''),
 'Sailing A Maritime Vessel Near The Coast Of Central America To Guatemala': ('中米沿岸を通ってグアテマラへ航行', ''),
 'Semi-Truck': ('セミトレーラー', ''), 'Shooting Gallery (where drugs are injected)': ('注射部屋（薬物を打つ場所）', ''),
 'Small Boats': ('小型ボート', ''), 'Speed Boats About To Be Dispatched Or Arrive With A Cocaine Shipment': ('コカインを積んだ高速艇の出航・到着', ''),
 'Speed Boats Used As Lookouts': ('見張り役の高速艇', ''), 'Speed Boats Used To Transport Cocaine': ('コカイン運搬用の高速艇', ''),
 'Staged Transfer of Cocaine Between A Boat Near The Coast And A Vessel At Sea': ('沿岸の船と沖の船とのコカインの積み替え', ''),
 'Structure of a TCO': ('密輸組織の構成', ''), 'Weight Scales': ('はかり', ''), 'Work is coming': ('ブツが届く', ''),
}
# Coined-looking words that are still too risky to rewrite: Spanish words
# without their accents, brands, names, very short words.
TO_CONTEXT = set(map(str.lower, """Azucar Tecate Everclear Biggy Killa Kaya Nickle Jif Klear Lazers Dyno Seni Tish Misk Wazz Wooz
Nal Nyl Nug Goog Dizz Culican Talquito Vaquita Soditas Gringito Murcielago Mafafa Huerfanito Esquinilla Chutazo Cotorritos
Chivones Chicantas Barrato Pelosa Peliroja Moisqueta Zapapote Macoña Grenuda Llesca Frula Hikori Rechard Mureler Toxy Unkie
Rittys Mochie Morpho Hubba Hubbers Mayback Marbol Sasafras Gamot Escorpino Guerillo Tutti Fruitti Kokoma Mandango Crazy Oke
Cri-Cri Tacatosa Pichicata Puritain Shora Zambi Begok Arpon Avandaro Achivia Acelide Citrol Dienton Kaya Droco Errl Enail
Chandoo Catha Cheeba Biggy Budda Crippy Fattie Seni Rophie Roapies Moocah""".replace('\\u0020',' ').split()))
TO_CONTEXT |= {'tutti fruitti', 'crazy oke', 'hundai'}

def main(classified_path, slang_path):
    rows = []
    for r in json.load(open(classified_path)):
        # A few PDF lists use a comma where a semicolon belongs ("Boxes, Bupes").
        for part in r['term'].split(','):
            if part.strip():
                rows.append(dict(r, term=part.strip()))
    slang = json.load(open(slang_path))
    existing = {e['from'].lower() for e in slang}
    out, seen = [], set()
    stats = dict(rewrite=0, context=0, skipped_short=0, skipped_numeric=0, skipped_existing=0)
    for r in rows:
        term = r['term'].strip()
        key = term.lower()
        if key in seen: continue
        seen.add(key)
        if r['class'] == 'numeric' or not re.search(r'[A-Za-z]', term):
            stats['skipped_numeric'] += 1; continue
        if r['class'] == 'short' or len(term) <= 2:
            stats['skipped_short'] += 1; continue
        if key in existing:
            stats['skipped_existing'] += 1; continue
        if r['section'] == 'drug':
            cats = [re.sub(r' \[.*\]$', '', c) for c in r['meaning'].split('; ')]
            cats = list(dict.fromkeys(cats))
            ja = '／'.join(JA[c][0] for c in cats)
            en = JA[cats[0]][1] if len(cats) == 1 else 'drugs'
            note = '麻薬の隠語（DEA）。薬物の話のときだけこの意味。それ以外は普通の意味・名前のまま訳す'
        else:
            ja, en = EXTRA[r['meaning']]
            if r['section'] == 'Measurements':
                note = '薬物の量の隠語（DEA）。取引の話のときだけこの意味'
            else:
                note = '麻薬取引の隠語（DEA）。その話のときだけこの意味。それ以外は普通の意味・名前のまま訳す'
        if key == 'brick':
            ja = '麻薬のブロック（1kg分）'
            note = 'コカインやヘロインの1kgブロック。建材のレンガならそのまま「レンガ」'
        rewrite = r['class'] == 'rewrite' and r['section'] == 'drug' and key not in TO_CONTEXT and en
        if rewrite:
            out.append({'from': term, 'to': en, 'source': 'DEA-HOU-DIR-022-18'})
            stats['rewrite'] += 1
        else:
            out.append({'from': term, 'to': ja, 'context': True, 'note': note, 'source': 'DEA-HOU-DIR-022-18'})
            stats['context'] += 1
    # Longest first, so a phrase is rewritten before a word inside it.
    rewrites = sorted([e for e in out if not e.get('context')], key=lambda e: -len(e['from']))
    contexts = [e for e in out if e.get('context')]
    json.dump(slang + rewrites + contexts, open(slang_path, 'w'), ensure_ascii=False, indent=2)
    print(json.dumps(stats, ensure_ascii=False))

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
