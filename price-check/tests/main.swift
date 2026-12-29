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
