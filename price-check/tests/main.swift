import Foundation

// Usage: tests <names.json> [--live]
let dictionary = try ItemDictionary(url: URL(fileURLWithPath: CommandLine.arguments[1]))
var failures = 0

func check(_ label: String, _ condition: Bool) {
  print(condition ? "ok   \(label)" : "FAIL \(label)")
  if !condition { failures += 1 }
}

let divine = dictionary.parse("物品種類: 可堆疊通貨\n稀有度: 通貨\n神聖石\n--------\n堆疊數量: 3 / 10\n--------\n隨機重置物品的數值")
check("currency", divine?.base?.en == "Divine Orb")

let goldrim = dictionary.parse("物品種類: 頭部\n稀有度: 傳奇\n金縷帽\n毛氈便帽\n--------\n閃避值: 60\n--------\n+35% 全部元素抗性")
check("unique name", goldrim?.unique?.en == "Goldrim")
check("unique base", goldrim?.base?.en == "Felt Cap")

let japanese = dictionary.parse("アイテムクラス: 兜\nレアリティ: ユニーク\nゴールドリム\nフェルトの帽子\n--------")
check("Japanese unique", japanese?.unique?.en == "Goldrim" && japanese?.itemClass == "Helmets")

let english = dictionary.parse("Item Class: Helmets\r\nRarity: Unique\r\nGoldrim\r\nFelt Cap\r\n--------\r\n")
check("English unique", english?.unique?.en == "Goldrim")

let mixed = dictionary.parse("アイテムクラス: 頭部\nレアリティ: 傳奇\n金縷帽\n毛氈便帽\n--------")
check("Japanese labels with Chinese names", mixed?.unique?.en == "Goldrim" && mixed?.itemClass == "Helmets")

let unidentified = dictionary.parse("物品種類: 頭部\n稀有度: 傳奇\n精良的 毛氈便帽\n--------\n未鑑定")
check("unidentified unique", unidentified?.unique == nil && unidentified?.base?.en == "Felt Cap")

let gem = dictionary.parse("物品種類: 未切割的技能寶石\n稀有度: 通貨\n未切割的技能寶石\n--------\n等級: 19\n--------")
check("uncut gem level", gem?.base?.en == "Uncut Skill Gem (Level 19)")

let rare = dictionary.parse("""
物品種類: 戒指
稀有度: 稀有
末日 之環
藍玉戒指
--------
物品等級: 80
--------
{ 前綴 "健壯的" (階級: 2) — 生命 }
+85(80-99) 最大生命
{ 後綴 "火龍的" (階級: 3) — 元素, 火焰, 抗性 }
+38(36-40)% 火焰抗性
+35% 冰冷抗性
增加 15% 找到的物品稀有度
""")
check("rare modifiers", rare?.stats.count == 4)
check("life id", rare?.stats.first?.ids.contains("explicit.stat_3299347043") == true && rare?.stats.first?.value == 85)

let magic = dictionary.parse("物品種類: 頭部\n稀有度: 魔法\n健壯的 毛氈便帽 之火龍\n--------")
check("magic base", magic?.base?.en == "Felt Cap")
check("ordinary clipboard text", dictionary.parse("https://example.com/some/link") == nil)
check("chat text", dictionary.parse("你好，今天一起打王嗎") == nil)
check("Chinese search", dictionary.search("神聖").contains { $0.en == "Divine Orb" })
check("partial unique search", dictionary.search("獵首").first?.en == "Headhunter")

// Text copied from the game in Japanese-slot mode.
let gloves = dictionary.parse("物品種類: 手套\n稀有度: 稀有\n華麗護手\n--------\n護甲值: 84\n閃避值: 77\n--------\n需求: 42 力量, 42 敏捷\n--------\n物品等級: 79\n--------\n未鑑定（階級 2）\n")
check("unidentified rare", gloves?.unidentified == true && gloves?.unidentifiedTier == 2 && gloves?.base != nil && gloves?.itemClass == "Gloves")

// Text copied from the game with advanced descriptions on.
let boots = dictionary.parse("""
物品種類: 鞋子
稀有度: 稀有
昏暗 套靴
龍鱗長靴
--------
品質: +20% (augmented)
閃避值: 515 (augmented)
--------
需求: 等級 75, 101 敏捷
--------
插槽: S\u{20}
--------
物品等級: 82
--------
增加5%移動速度 (rune)
--------
{ 前綴 "獵豹的"(階層：2) — 速度 }
增加30%移動速度
{ 前綴 "幻象的"(階層：3) — 閃避 }
增加76(68-79)%閃避值
{ 前綴 "運動員的"(階層：1) — 生命 }
+158(140-159)最大生命
{ 後綴 "繞行之"(階層：2) — 閃避 }
獲得等同20(18-20)%閃避值的偏斜值
{ 後綴 "冰之"(階層：2) — 元素,冰冷,抗性 }
+36(36-40)%冰冷抗性
{ 後綴 "幻影之"(階層：1) — 能力 }
+33(31-33)點敏捷
""")
check("real rare boots", boots?.stats.count == 6 && boots?.base?.en == "Dragonscale Boots" && boots?.fromGame == true)
check("rune does not hide movement speed", boots?.stats.first?.value == 30)
check("typed name is not game text", dictionary.parse("神聖石")?.fromGame == false)

let flask = dictionary.parse("物品種類: 魔力藥劑\n稀有度: 傳奇\n拉維安加之泉\n巨大魔力藥劑\n--------\n品質: +11% (augmented)\n--------\n{ 傳奇詞綴 }\n減少75(80-70)%恢復量\n--------\n“先祖保佑！我的酒杯，滿溢了。”\n")
check("real unique flask", flask?.unique?.en == "Lavianga's Spirits" && flask?.base?.en == "Gargantuan Mana Flask" && flask?.fromGame == true)

let notice = "你無法使用這項裝備，它的數值將被忽略\n--------\n"
let bow = dictionary.parse("物品種類: 弓\n稀有度: 傳奇\n\(notice)希望之火\n部落弓\n--------\n物理傷害: 37 到 55\n--------\n需求: 等級 50, 89 敏捷\n--------\n物品等級: 81\n")
check("real unique the character cannot equip", bow?.unique?.en == "The Flame of Hope" && bow?.base != nil && bow?.itemClass == "Bows")
let unusableRare = dictionary.parse("物品種類: 鞋子\n稀有度: 稀有\n\(notice)蒼穹 足跡\n龍鱗長靴\n--------\n需求: 等級 75, 101 敏捷\n--------\n增加30%移動速度\n")
check("rare the character cannot equip", unusableRare?.title == "蒼穹 足跡" && unusableRare?.stats.count == 1)
let unusableEnglish = dictionary.parse("Item Class: Helmets\nRarity: Unique\nYou cannot use this item. Its stats will be ignored\n--------\nGoldrim\nFelt Cap\n--------\n")
check("English unusable notice", unusableEnglish?.unique?.en == "Goldrim")

// MARK: Rare search

func json(_ search: TradeQuery.Similar?) -> String {
  guard let search, let data = try? JSONSerialization.data(withJSONObject: search.query, options: [.sortedKeys]) else { return "" }
  return String(decoding: data, as: UTF8.self)
}
func gear(_ itemClass: String, _ body: String) -> ParsedItem? {
  dictionary.parse("物品種類: \(itemClass)\n稀有度: 稀有\n測試\n測試\n--------\n\(body)")
}

let rareBow = dictionary.parse("""
物品種類: 弓
稀有度: 稀有
顱祭 雷鳴
毀滅者之弓
--------
品質: +20% (augmented)
物理傷害: 240 到 468 (augmented)
暴擊率: 7.85% (augmented)
每秒攻擊次數: 1.15
--------
需求: 等級 78, 122 (augmented) 敏捷
--------
插槽: S S 
--------
物品等級: 80
--------
弓的攻擊額外發射1支箭矢 (rune)
弓攻擊擁有+50%滿溢機率發射一個額外投射物 (rune)
--------
{ 固定詞綴 }
弓雨技能發射的投射物數量增加50%
--------
{ 前綴 "征服者的"(階層：3) — 傷害,物理,攻擊 }
增加61(55-64)%物理傷害
+129(124-149)命中值
{ 已褻瀆 前綴 "殘酷的"(階層：3) — 傷害,物理,攻擊 }
增加137(135-154)%物理傷害
{ 已工藝 前綴 "鋒利的"(階層：3) — 傷害,物理,攻擊 }
附加18(16-24)至40(28-42)物理傷害
{ 已破裂 後綴 "奪位之"(階層：1) — 攻擊,暴擊 }
增加57(57-66)%暴擊率
{ 已破裂 後綴 "絕望之"(階層：1) — 魔力,物理,攻擊 }
以8.31(8-8.9)%物理傷害偷取魔力
{ 已破裂 後綴 "長才之"(階層：3) }
減少25%能力值需求
--------
破裂之物
""")
check("same stat from two modifiers is added", rareBow?.stats.first { $0.stat == "1509134228" }?.value == 198)
check("reduced wording becomes a negative value", rareBow?.stats.first { $0.stat == "3639275092" }?.value == -25)
check("local crit on weapons", rareBow?.stats.contains { $0.ids == ["explicit.stat_2375316951"] } == true)
check("global crit on gloves", gear("手套", "增加15%暴擊率")?.stats.first?.ids == ["explicit.stat_587431675"])
check("local evasion on boots", boots?.stats[1].ids == ["explicit.stat_124859000"])
check("global evasion on rings", gear("戒指", "增加20%閃避值")?.stats.first?.ids == ["explicit.stat_2106365538"])
check("fixed numbers are not averaged in", gear("胸甲", "每10點力量，增加4%武器傷害")?.stats.first?.value == 4)
check("unscalable suffix", gear("戒指", "增加30%移動速度 — 無法變動的值")?.stats.count == 1)

let bowSearch = json(rareBow.flatMap { TradeQuery.similar($0) })
check("weapon searched by DPS", bowSearch.contains("\"pdps\":{\"min\":366}") && !bowSearch.contains("1509134228"))
check("implicit and filler left out", !bowSearch.contains("implicit.") && !bowSearch.contains("669069897"))
let bootSearch = json(boots.flatMap { TradeQuery.similar($0) })
check("boots keep movement speed and defence", bootSearch.contains("pseudo_increased_movement_speed") && bootSearch.contains("\"ev\""))
check("best modifier required", bootSearch.range(of: "pseudo_total_life[^\\]]*\\],\"type\":\"and\"", options: .regularExpression) != nil)
check("defences compared at 20% quality", gear("鞋子", "閃避值: 100\n--------\n物品等級: 80\n--------\n增加50%閃避值")?.properties.defences["ev"] == 120)

let ring = dictionary.parse("""
物品種類: 戒指
稀有度: 稀有
怒火 寶戒
鍛鐵戒指
--------
需求: 等級 52
--------
物品等級: 77
--------
{ 固定詞綴 — 傷害,物理,攻擊 }
攻擊附加1至4物理傷害
--------
{ 前綴 "陽剛的"(階層：1) — 生命 }
+124(120-139)最大生命
{ 前綴 "冰河的"(階層：3) — 傷害,元素,冰冷,攻擊 }
攻擊附加15(14-15)至22(22-24)冰冷傷害
{ 前綴 "鍛煉的"(階層：2) — 傷害,物理,攻擊 }
攻擊附加15(10-15)至26(18-26)物理傷害
{ 已破裂 後綴 "鮮血之"(階層：1) }
位於你風暴中的敵人會-23(-25--15)%全元素抗性
{ 後綴 "積雨雲之"(階層：5) — 元素,閃電,抗性 }
+24(21-25)%閃電抗性
{ 後綴 "多彩之"(階層：2) — 元素,火焰,冰冷,閃電,抗性 }
+12(12-14)%全元素抗性
--------
破裂之物
""")
check("implicit does not replace the explicit stat", ring?.stats.first { $0.ids == ["explicit.stat_3032590688"] }?.value == 20.5)
check("resistances merged", json(ring.flatMap { TradeQuery.similar($0) }).contains("\"id\":\"pseudo.pseudo_total_elemental_resistance\",\"value\":{\"min\":54}"))
let plain = gear("戒指", "物品等級: 80\n--------\n攻擊附加1至4物理傷害\n--------\n+80最大生命\n+30%火焰抗性")
check("implicit section without advanced text", plain?.stats.map(\.implicit) == [true, false, false])
let enchanted = gear("項鍊", "物品等級: 80\n--------\n{ 附魔 }\n+20最大生命\n--------\n{ 前綴 \"x\"(階層：3) }\n+80最大生命")
check("enchantment header skipped", enchanted?.stats.map(\.value) == [80])
check("skill level kept exact", json(gear("十字弓", "+5全部投射物技能等級\n增加90%攻擊元素傷害").flatMap { TradeQuery.similar($0) }).contains("\"min\":5}"))
check("looser searches exist", (0...TradeQuery.loosest).allSatisfy { level in boots.flatMap { TradeQuery.similar($0, looseness: level) } != nil })

// MARK: Chosen conditions

let choices = boots.flatMap { TradeQuery.similar($0) }?.conditions ?? []
check("automatic conditions pre-checked", choices.filter(\.selected).count == 6 && choices.first?.property == "ev")
check("skipped modifier offered unchecked", choices.filter { !$0.selected }.map(\.label) == ["增加76%閃避值", "+36%冰冷抗性"])
check("condition ids unique", [rareBow, ring, boots].allSatisfy { item in
  let ids = item.flatMap { TradeQuery.similar($0) }?.conditions.map(\.id) ?? []
  return !ids.isEmpty && Set(ids).count == ids.count
})
check("combined total labelled", ring.flatMap { TradeQuery.similar($0) }?.conditions.contains { $0.label == "元素抗性總和 60" && $0.selected } == true)
check("merged modifier labelled", rareBow.flatMap { TradeQuery.similar($0) }?.conditions.contains { $0.label == "增加61%物理傷害（合計 198）" } == true)
check("unused DPS offered", gear("十字弓", "物理傷害: 29 到 101\n每秒攻擊次數: 1.65\n--------\n物品等級: 80\n--------\n+5全部投射物技能等級")
  .flatMap { TradeQuery.similar($0) }?.conditions.first.map { $0.property == "pdps" && !$0.selected } == true)
let picked = choices.map { choice -> TradeQuery.Condition in
  var choice = choice
  choice.selected = choice.property == "ev" || choice.stat?.stat == "3261801346"
  return choice
}
let custom = boots.flatMap { TradeQuery.custom($0, conditions: picked, looseness: 0) }
check("custom search uses only chosen conditions", json(custom).contains("\"ev\"") && json(custom).contains("3261801346")
  && !json(custom).contains("pseudo") && json(custom).contains("armour.boots") && json(custom).contains("\"and\""))
let unchanged = boots.flatMap { TradeQuery.similar($0) }.flatMap { auto in
  TradeQuery.custom(boots!, conditions: auto.conditions, looseness: auto.looseness, slack: auto.slack).map { json($0) == json(auto) }
}
check("unchanged selection repeats the automatic search", unchanged == true)
check("custom search needs a condition", boots.flatMap { TradeQuery.custom($0, conditions: [], looseness: 0) } == nil)

// MARK: Long press

let t0 = Date(timeIntervalSince1970: 0)
var hold = CopyHold()
let hidden = KeySample(control: true, c: false, presses: 5, releases: 4)
check("first copy is new", !hold.isRepeat("a", keys: hidden, now: t0))
check("short hold does nothing", !hold.update(hidden, now: t0 + 0.5))
check("repeat ignored during hold", hold.isRepeat("a", keys: hidden, now: t0 + 0.6))
check("long press without seeing C", hold.update(KeySample(control: true, c: false, presses: 9, releases: 4), now: t0 + 1))
check("long press fires once", !hold.update(hidden, now: t0 + 2) && hold.isRepeat("a", keys: hidden, now: t0 + 2))
let released = KeySample(control: true, c: false, presses: 5, releases: 5)
check("releasing C ends the hold", !hold.update(released, now: t0 + 3) && !hold.isActive && hold.report?.contains("repeats 2") == true)
check("copy without Control starts nothing", !hold.isRepeat("a", keys: KeySample(control: false, c: false), now: t0 + 3) && !hold.isActive)
let seen = KeySample(control: true, c: true)
_ = hold.isRepeat("a", keys: seen, now: t0 + 4)
check("other key release ignored when C is seen", hold.update(KeySample(control: true, c: true, releases: 1), now: t0 + 5))
check("visible C release ends the hold", !hold.update(KeySample(control: true, c: false), now: t0 + 6) && !hold.isActive)
_ = hold.isRepeat("a", keys: hidden, now: t0 + 7)
check("releasing Control ends the hold", !hold.update(KeySample(control: false, c: false, releases: 4), now: t0 + 9) && !hold.isActive)

// MARK: Currency

let rates = Rates(divine: ["exalted": 1 / 372.8, "chaos": 1 / 16.4])
func listing(_ amount: Double, _ currency: String) -> Listing { Listing(id: "\(Int(amount))\(currency)", amount: amount, currency: currency, indexed: nil) }
let mixedPrices = [listing(1, "unknown"), listing(11, "chaos"), listing(200, "exalted"), listing(1, "divine"), listing(10, "exalted")]
check("listings sorted by value", rates.sorted(mixedPrices).map(\.id) == ["10exalted", "200exalted", "11chaos", "1divine", "1unknown"])
check("conversion", abs(rates.amount(rates.value(listing(1, "chaos"))!, in: "exalted") - 22.73) < 0.01)
check("default units", rates.unit(for: 10 / 372.8) == "exalted" && rates.unit(for: 5 / 16.4) == "chaos" && rates.unit(for: 2) == "divine")
check("market currency preferred", rates.unit(for: 1.2 / 16.4, market: "chaos") == "chaos" && rates.unit(for: 0.4 / 16.4, market: "chaos") == "exalted")
let cheap = [listing(1, "exalted"), listing(5, "chaos"), listing(6, "chaos"), listing(6, "chaos"), listing(7, "chaos")]
check("market majority", rates.market(cheap) == "chaos")
check("estimate ignores one cheap listing", rates.estimate(cheap) == rates.value(listing(6, "chaos")))
check("without rates", Rates().unit(for: 0.5) == "divine" && Rates().estimate([listing(3, "exalted")]) == nil)


if CommandLine.arguments.contains("--live") {
  let client = PriceClient()
  let leagues = try await client.leagues()
  print("leagues", leagues)
  await client.setLeague(leagues[0])
  let start = Date()
  try await client.loadPrices()
  print("reference prices loaded in", Date().timeIntervalSince(start))
  let orb = await client.quote(currency: "Divine Orb")
  check("divine reference price", orb?.divine == 1)
  let gemPrice = await client.quote(currency: "Uncut Skill Gem (Level 19)")
  print("gem", gemPrice as Any)
  let hunter = await client.quote(unique: "Headhunter", base: "Heavy Belt", corrupted: false)
  check("Headhunter reference price", (hunter?.divine ?? 0) > 0)
  print("Headhunter", hunter as Any)
  let flame = await client.quote(unique: "The Flame of Hope", base: bow?.base?.en, corrupted: false)
  print("The Flame of Hope", bow?.base?.en ?? "-", flame as Any)
  let flameLive = try await client.trade(TradeQuery.named("The Flame of Hope", base: bow?.base?.en))
  print("listings", flameLive.total, flameLive.listings.prefix(5).map { "\($0.amount) \($0.currency)" })
  let live = try await client.trade(TradeQuery.named("Goldrim", base: "Felt Cap"))
  check("Goldrim listings", !live.listings.isEmpty)
  if let similar = rare.flatMap({ TradeQuery.similar($0) }) {
    let result = try await client.trade(similar.query)
    print("similar rings", result.total, result.listings.prefix(3).map { "\($0.amount) \($0.currency)" }, result.page)
    check("rare search accepted", result.total > 0)
  }
  if let query = gloves.flatMap(TradeQuery.unidentified) {
    let result = try await client.trade(query)
    print("unidentified", gloves?.base?.en ?? "-", result.total, result.listings.prefix(4).map { "\($0.amount) \($0.currency)" })
    check("unidentified search accepted", result.total > 0)
  }
  var priced = 0, all = 0
  for name in dictionary.names where !name.isUnique {
    all += 1
    if await client.quote(currency: name.en) != nil { priced += 1 }
  }
  print("bases with a reference price", priced, "of", all)
}
print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
