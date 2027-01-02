import CoreGraphics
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
check("skipped modifier offered unchecked", choices.filter { !$0.selected }.map(\.label) == ["增加76%閃避值", "+36%冰冷抗性", "增加5%移動速度（符文）"])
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

// MARK: Unique conditions

func uniqueChoices(_ text: String) -> (item: ParsedItem?, choices: [TradeQuery.Condition]) {
  let item = dictionary.parse(text)
  return (item, item.map(TradeQuery.uniqueConditions) ?? [])
}
func searchAll(_ entry: (item: ParsedItem?, choices: [TradeQuery.Condition])) -> String {
  let all = entry.choices.map { choice -> TradeQuery.Condition in var choice = choice; choice.selected = true; return choice }
  return json(entry.item.flatMap { TradeQuery.custom($0, conditions: all, looseness: 0) })
}
let flame = uniqueChoices("""
物品種類: 弓
稀有度: 傳奇
你無法使用這項裝備，它的數值將被忽略
--------
希望之火
部落弓
--------
物理傷害: 37 到 55
火焰傷害: 189 到 462 (fire)
暴擊率: 5.00%
每秒攻擊次數: 1.32 (augmented)
--------
需求: 等級 50, 89 敏捷
--------
物品等級: 81
--------
{ 固定詞綴 }
目標可同時受到你的+1個中毒影響
--------
賦予技能: 等級 18 燃焰漩渦
--------
{ 傳奇詞綴 — 傷害,元素,火焰,攻擊 }
附加189(152-195)至462(449-517)火焰傷害
{ 傳奇詞綴 — 攻擊,速度 }
增加15(13-18)%攻擊速度
{ 傳奇詞綴 — 元素,火焰,異常狀態 }
由此武器施加的點燃會擴散至在2 公尺內停留
0.5 秒的其他敵人
{ 傳奇詞綴 }
使點燃更快造成傷害的詞綴同時會影響其擴散的速度 — 無法變動的值
{ 傳奇詞綴 — 傷害,元素,火焰,異常狀態 }
加快60(50-100)%你造成的點燃造成傷害的速度
{ 傳奇詞綴 — 傷害,元素,火焰 }
火之化身 — 無法變動的值
--------
"只要還有一簇火焰在閃爍，我們的血脈就會延續。
而當再也沒有任何東西能投入火中時，
我們就焚燒敵人來取暖！"
- 冬之絲克瑪．瓦拉什塔
""")
check("unique keeps default lookup", flame.item?.stats.isEmpty == true && flame.item.flatMap { TradeQuery.similar($0) } == nil)
check("unique conditions start unchecked", !flame.choices.isEmpty && !flame.choices.contains(where: \.selected))
check("unique variable mods, skill and DPS", flame.choices.map(\.id) == ["dps", "skill.blazing_vortex", "explicit.stat_709508406", "explicit.stat_210067635", "explicit.stat_2443492284", "corrupted"])
check("unique search stays on that unique", searchAll(flame).contains("\"name\":\"The Flame of Hope\"") && searchAll(flame).contains("\"corrupted\":{\"option\":\"false\"}"))
let tusk = uniqueChoices("""
物品種類: 單手劍
稀有度: 傳奇
綠獠牙
聖域之劍
--------
物理傷害: 18 到 35 (augmented)
暴擊率: 5.00%
每秒攻擊次數: 1.62 (augmented)
--------
需求: 等級 10, 11 力量, 15 敏捷
--------
物品等級: 81
--------
{ 固定詞綴 }
受招架持續額外+2(1-2)秒
--------
{ 傳奇詞綴 — 傷害,物理,攻擊 }
附加8(8-12)至18(14-20)物理傷害
{ 傳奇詞綴 — 攻擊,速度 }
增加12(10-15)%攻擊速度
{ 傳奇詞綴 — 能力 }
+15(10-20)點敏捷
{ 傳奇詞綴 }
在副手時，無畏突刺在擊中時會施加受招架
在主手時，擊中不會移除受招架減益效果
在主手時，所有擊中皆視為消耗受招架減益效果 — 無法變動的值
--------
"戈爾瑟的綠獠牙擊退了不朽帝國的走狗，
讓牠們夾著尾巴狼狽逃回薩恩……
其餘則化為養分，滋養那片牠們膽敢以征伐玷汙的土地。"
- 瑞佛領主
""")
check("fixed multi-line mod skipped", tusk.choices.map(\.id) == ["pdps", "implicit.stat_2427429583", "explicit.stat_1940865751", "explicit.stat_210067635", "explicit.stat_3261801346", "corrupted"])
check("smaller penalty is better", searchAll(uniqueChoices("""
物品種類: 魔力藥劑
稀有度: 傳奇
拉維安加之泉
巨大魔力藥劑
--------
品質: +11% (augmented)
每 2 秒恢復 51 (augmented) 魔力
每次使用會從 75 充能次數中消耗 10 次
目前有 75 充能次數
--------
需求: 等級 49
--------
物品等級: 81
--------
{ 傳奇詞綴 }
此藥劑無法使用，但會持續套用其效果 — 無法變動的值
{ 傳奇詞綴 }
減少75(80-70)%恢復量
--------
“我該如何面對我在瓦爾克拉斯所目睹的一切？
先祖保佑！我的酒杯，滿溢了。”
——拉維安加，岡姆的前任顧問
--------
右鍵點擊以喝下藥劑。只有裝備於腰帶上時才會充能。在水井或殺死怪物可回復充能次數。
""")).contains("\"id\":\"explicit.stat_700317374\",\"value\":{\"min\":-75}"))
check("lower cost is better", searchAll(uniqueChoices("""
物品種類: 護符
稀有度: 傳奇
山地之息
藍玉護符
--------
持續 4 秒
每次使用會從 40 充能次數中消耗 17 (augmented) 次
目前有 40 充能次數
+25%冰冷抗性
--------
需求: 等級 5
--------
物品等級: 79
--------
{ 固定詞綴 }
當你被冰冷傷害擊中時使用
--------
{ 傳奇詞綴 }
每次使用減少15(15-10)%充能
{ 傳奇詞綴 — 護符 }
使用時賦予一顆暴擊球 — 無法變動的值
--------
"擁抱蒼穹、
駕馭驅使雲霧雷電的勁風，
方能體認自由的感動。"
- 啞風之言
--------
達成特定條件時會自動使用。只有裝備於腰帶上時才會充能。可在水井，或是透過擊殺怪物補充。
""")).contains("\"id\":\"explicit.stat_388617051\",\"value\":{\"max\":-15}"))
check("quiver implicit", uniqueChoices("""
物品種類: 箭袋
稀有度: 傳奇
卡迪羅的詭計
灌注箭袋
--------
需求: 等級 66
--------
物品等級: 80
--------
{ 固定詞綴 — 攻擊,速度 }
增加8(7-10)%攻擊速度
--------
{ 傳奇詞綴 — 攻擊 }
每支射出的箭矢為逐漸增強、碎片、倒轉、鑽石、貪婪，或重擊箭矢 — 無法變動的值
--------
"人無法克服機運，但只要操縱得當，
所有結果都能有其裨益……"
- 卡迪羅．普蘭德斯
--------
持弓時才可裝備。
""").choices.map(\.id) == ["implicit.stat_681332047", "corrupted"])
let extra = uniqueChoices("""
物品種類: 頭部
稀有度: 傳奇
血之代價
兇猛巨盔
--------
護甲值: 507
--------
插槽: S
--------
物品等級: 82
--------
{ 汙染附魔 }
增加5%移動速度
--------
{ 傳奇詞綴 }
你存在範圍內的隊員施放法術時，
你獻祭10(5-15)%的魔力，而隊伍成員會偷取該魔力
{ 傳奇詞綴 }
+100(100-100)最大生命
--------
已汙染
""")
check("multi-line, enchant, sockets and corrupted", extra.choices.map(\.id) == ["enchant.stat_2250533757", "explicit.stat_603021645", "sockets", "corrupted"]
  && searchAll(extra).contains("\"rune_sockets\":{\"min\":1}") && searchAll(extra).contains("\"corrupted\":{\"option\":\"true\"}"))
check("no conditions for unidentified or typed uniques", unidentified.map(TradeQuery.uniqueConditions)?.isEmpty == true
  && dictionary.parse("金縷帽").map(TradeQuery.uniqueConditions)?.isEmpty == true)
let paleAdvanced = uniqueChoices("""
物品種類: 珠寶
稀有度: 傳奇
蒼白君主的號令
鑽石
--------
僅限: 1
--------
物品等級: 82
--------
{ 傳奇詞綴 }
賦予低階凋零親和(...) — 無法變動的值
{ 傳奇詞綴 }
賦予中階制服親和(...) — 無法變動的值
--------
她為了阻止甦醒衰敗所做的努力需要鮮血，
而各國爭先恐後地響應她的號召。
每一份貢品都是一縷新絲，助她解開血肉之瑕，
不過，開拓未知領域，難免會有些失敗……
--------
放置到一個天賦樹的珠寶插槽中以產生效果。右鍵點擊以移出插槽。
""")
check("pale sovereign advanced option mods",
  paleAdvanced.choices.map(\.id) == ["explicit.stat_1867001943|18", "explicit.stat_3850797892|13", "corrupted"]
  && paleAdvanced.choices.prefix(2).map(\.label) == ["賦予低階凋零親和", "賦予中階制服親和"]
  && paleAdvanced.choices.prefix(2).allSatisfy { !$0.isEditable && $0.bound == nil })
let paleSearch = searchAll(paleAdvanced)
check("pale sovereign custom search sends option ids without value",
  paleSearch.contains("\"name\":\"Pale Sovereign's Demand\"")
  && paleSearch.contains("{\"id\":\"explicit.stat_1867001943|18\"}")
  && paleSearch.contains("{\"id\":\"explicit.stat_3850797892|13\"}"))
let palePlain = uniqueChoices("""
物品種類: 珠寶
稀有度: 傳奇
蒼白君主的號令
鑽石
--------
僅限: 1
--------
物品等級: 82
--------
賦予低階凋零親和(...)
賦予中階制服親和(...)
--------
放置到一個天賦樹的珠寶插槽中以產生效果。右鍵點擊以移出插槽。
""")
check("pale sovereign plain option mods",
  palePlain.choices.map(\.id) == ["explicit.stat_1867001943|18", "explicit.stat_3850797892|13", "corrupted"]
  && palePlain.choices.prefix(2).map(\.label) == ["賦予低階凋零親和", "賦予中階制服親和"]
  && palePlain.choices.prefix(2).allSatisfy { !$0.isEditable && $0.bound == nil })
let prism = uniqueChoices("""
物品種類: 珠寶
稀有度: 傳奇
信仰棱鏡
鑽石
--------
物品等級: 82
--------
{ 傳奇詞綴 }
全部憤怒狂靈技能+2(1-3)等級
""")
check("variable option mod keeps editable bound",
  prism.choices.first.map { $0.id.hasPrefix("explicit.stat_448592698|") && $0.isEditable && $0.bound == 2 } == true)
let fleshCrucible = uniqueChoices("""
物品種類: 珠寶
稀有度: 傳奇
血肉坩堝
鑽石
--------
物品等級: 82
--------
{ 傳奇詞綴 }
火之化身(...) — 無法變動的值
""")
check("jewel keystone option disambiguated from fixed keystone",
  fleshCrucible.choices.map(\.id) == ["explicit.stat_3831171903|4", "corrupted"]
  && fleshCrucible.choices.first.map { $0.label == "火之化身" && !$0.isEditable } == true)
let fromNothing = uniqueChoices("""
物品種類: 珠寶
稀有度: 傳奇
從無到有
鑽石
--------
物品等級: 82
--------
{ 傳奇詞綴 }
範圍凋零衰解(...)內的天賦可以在沒有連結你的天賦樹下被配置 — 無法變動的值
""")
check("mid-line tooltip ellipsis stripped",
  fromNothing.choices.map(\.id) == ["explicit.stat_2422708892|59451", "corrupted"]
  && fromNothing.choices.first?.label == "範圍凋零衰解內的天賦可以在沒有連結你的天賦樹下被配置")

// MARK: Runes

let bowRunes = rareBow.flatMap { TradeQuery.similar($0) }?.conditions.filter { $0.id.hasPrefix("rune.") } ?? []
check("weapon runes offered unchecked", bowRunes.map(\.id) == ["rune.stat_3885405204", "rune.stat_2463230181"]
  && bowRunes.allSatisfy { !$0.selected } && bowRunes.first?.label == "弓的攻擊額外發射1支箭矢（符文）" && !bowSearch.contains("rune."))
let runePicked = (rareBow.flatMap { TradeQuery.similar($0) }?.conditions ?? []).map { choice -> TradeQuery.Condition in
  var choice = choice
  if choice.id.hasPrefix("rune.") { choice.selected = true }
  return choice
}
let runeSearch = json(rareBow.flatMap { TradeQuery.custom($0, conditions: runePicked, looseness: 0, slack: 1) })
check("chosen rune required even with slack", runeSearch.range(of: "rune.stat_2463230181[^\\]]*\\],\"type\":\"and\"", options: .regularExpression) != nil
  && runeSearch.contains("\"id\":\"rune.stat_3885405204\",\"value\":{\"min\":1}"))
let damageRune = gear("弓", "物理傷害: 100 到 200\n每秒攻擊次數: 1.2\n--------\n物品等級: 80\n--------\n增加20%物理傷害 (rune)\n--------\n增加100%物理傷害\n+100命中值")
let damageSearch = damageRune.flatMap { TradeQuery.similar($0) }
check("rune damage counted only in DPS", json(damageSearch).contains("pdps") && !json(damageSearch).contains("rune.")
  && damageSearch?.conditions.contains { $0.id == "rune.stat_1509134228" && !$0.selected } == true
  && damageRune?.stats.first?.value == 100)
let resistRune = gear("胸甲", "物品等級: 80\n--------\n+18%冰冷抗性 (rune)\n--------\n+30%火焰抗性\n+80最大生命")
check("rune resistance stays out of the total", json(resistRune.flatMap { TradeQuery.similar($0) }).contains("\"pseudo.pseudo_total_elemental_resistance\",\"value\":{\"min\":27}"))
let boundRune = gear("頭部", "物品等級: 80\n--------\n渡鴉所觸 (rune)\n--------\n+100命中值\n增加20%暴擊率")
check("valuable bound rune pre-selected", (0...TradeQuery.loosest).allSatisfy { level in
  let search = boundRune.flatMap { TradeQuery.similar($0, looseness: level) }
  return json(search).contains("rune.stat_3198163869") && search?.conditions.first { $0.id == "rune.stat_3198163869" }?.selected == true
})
let magicRune = dictionary.parse("物品種類: 弓\n稀有度: 魔法\n毀滅者之弓\n--------\n物品等級: 80\n--------\n弓的攻擊額外發射1支箭矢 (rune)\n--------\n+100命中值")
check("magic item runes", magicRune.flatMap { TradeQuery.similar($0) }?.conditions.contains { $0.id == "rune.stat_3885405204" } == true)
let uniqueRune = uniqueChoices("物品種類: 頭部\n稀有度: 傳奇\n血之代價\n兇猛巨盔\n--------\n物品等級: 80\n--------\n渡鴉所觸 (rune)\n")
check("unique runes offered unchecked", uniqueRune.choices.first.map { $0.id == "rune.stat_3198163869" && !$0.selected } == true
  && searchAll(uniqueRune).contains("rune.stat_3198163869"))
check("multi-line rune", gear("手套", "物品等級: 80\n--------\n移動速度的增減同時套用到 (rune)\n能量護盾充能率 (rune)")?.runes.first?.stat == "4282982513")
check("fixed rune numbers are no limit", gear("手套", "物品等級: 80\n--------\n每1力量+1護甲值 (rune)")?.runes.map(\.value) == [nil])

// MARK: Remembered slack

for level in 0...TradeQuery.loosest {
  let strict = boots.flatMap { TradeQuery.similar($0, looseness: level, allowSlack: false) }
  let loose = boots.flatMap { TradeQuery.similar($0, looseness: level) }
  check("strict search requires everything at level \(level)", !json(strict).contains("\"count\"") && json(strict).contains("\"and\"")
    && strict?.summary.contains("全部符合") == true && (strict?.slack ?? 0) > 0
    && strict?.conditions.filter(\.selected).map(\.id) == loose?.conditions.filter(\.selected).map(\.id))
  check("strict search matches the custom search at level \(level)",
        strict.flatMap { TradeQuery.custom(boots!, conditions: $0.conditions, looseness: level) }.map { json($0) == json(strict) } == true)
}
let suite = "poe2-price-check-tests-\(UUID().uuidString)"
let store = UserDefaults(suiteName: suite)!
check("slack allowed by default", SlackPreference(defaults: store).allowed)
SlackPreference(defaults: store).allowed = false
check("slack off remembered", !SlackPreference(defaults: UserDefaults(suiteName: suite)!).allowed)
SlackPreference(defaults: store).allowed = true
check("slack on remembered", SlackPreference(defaults: UserDefaults(suiteName: suite)!).allowed)
store.removePersistentDomain(forName: suite)

// MARK: Edited limits

func edited(_ entry: (item: ParsedItem?, choices: [TradeQuery.Condition]), _ id: String, _ text: String) -> (TradeQuery.Condition, String) {
  var choice = entry.choices.first { $0.id == id }!
  choice.selected = false
  choice.edit(text)
  return (choice, json(entry.item.flatMap { TradeQuery.custom($0, conditions: [choice], looseness: 0) }))
}
let bootEntry = (item: boots, choices: choices)
let life = edited(bootEntry, "pseudo.pseudo_total_life", "120")
check("editing checks the condition and sets the limit", life.0.selected && life.1.contains("\"min\":120") && !life.1.contains("142"))
check("edited DPS or defence", edited(bootEntry, "ev", "４００").1.contains("\"ev\":{\"min\":400}"))
check("empty limit means any value", edited(bootEntry, "explicit.stat_3261801346", " ").1.contains("[{\"id\":\"explicit.stat_3261801346\"}]"))
check("invalid limit blocks the search", ["abc", "1e5", "12-3", "nan"].allSatisfy { edited(bootEntry, "ev", $0).0.isInvalid && edited(bootEntry, "ev", $0).1.isEmpty })
let penalty = edited(uniqueChoices("""
物品種類: 魔力藥劑
稀有度: 傳奇
拉維安加之泉
巨大魔力藥劑
--------
物品等級: 81
--------
{ 傳奇詞綴 }
減少75(80-70)%恢復量
"""), "explicit.stat_700317374", "72.5")
check("reduced wording is edited as shown", penalty.0.shownAsMaximum && penalty.1.contains("\"min\":-72.5"))
check("untouched limit keeps selection", { var c = choices.last!; c.edit(c.shownBound); return !c.selected }())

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

// MARK: Gamepad L3 long press

var pad = GamepadHold()
check("gamepad default hold duration is 0.35s", pad.duration == 0.35)
check("gamepad initial press does not fire immediately", !pad.update(pressed: true, active: true, now: t0) && pad.isHolding)
check("gamepad hold below 0.35s does not fire", !pad.update(pressed: true, active: true, now: t0 + 0.34))
check("gamepad short release cancels hold", !pad.update(pressed: false, active: true, now: t0 + 0.345) && !pad.isHolding)
check("gamepad short taps do not accumulate", !pad.update(pressed: true, active: true, now: t0 + 0.40)
  && !pad.update(pressed: true, active: true, now: t0 + 0.60))
check("gamepad fires once at 0.35s", pad.update(pressed: true, active: true, now: t0 + 0.75) && pad.hasFired)
check("gamepad does not repeat while still held", !pad.update(pressed: true, active: true, now: t0 + 0.80)
  && !pad.update(pressed: true, active: true, now: t0 + 1.50)
  && !pad.update(pressed: true, active: true, now: t0 + 3.00))
check("gamepad release resets after firing", !pad.update(pressed: false, active: true, now: t0 + 3.10) && !pad.hasFired && !pad.isHolding)
check("gamepad re-arms and fires again on next hold", !pad.update(pressed: true, active: true, now: t0 + 3.20)
  && !pad.update(pressed: true, active: true, now: t0 + 3.54)
  && pad.update(pressed: true, active: true, now: t0 + 3.55))

// Inactive / focus switching edge cases
var padInactive = GamepadHold()
check("gamepad press while game inactive never fires", !padInactive.update(pressed: true, active: false, now: t0)
  && !padInactive.update(pressed: true, active: false, now: t0 + 1.0))
check("gamepad held across app activation requires release first", !padInactive.update(pressed: true, active: true, now: t0 + 1.1)
  && !padInactive.update(pressed: true, active: true, now: t0 + 2.0))
check("gamepad works after releasing held button", !padInactive.update(pressed: false, active: true, now: t0 + 2.1)
  && !padInactive.update(pressed: true, active: true, now: t0 + 2.2)
  && padInactive.update(pressed: true, active: true, now: t0 + 2.55))

// Losing focus mid-hold or after firing
var padBlur = GamepadHold()
_ = padBlur.update(pressed: true, active: true, now: t0)
_ = padBlur.update(pressed: true, active: true, now: t0 + 0.20)
check("losing game focus mid-hold cancels and blocks until release", !padBlur.update(pressed: true, active: false, now: t0 + 0.25)
  && !padBlur.update(pressed: true, active: true, now: t0 + 0.30)
  && !padBlur.update(pressed: true, active: true, now: t0 + 1.00))
_ = padBlur.update(pressed: false, active: true, now: t0 + 1.10)
_ = padBlur.update(pressed: true, active: true, now: t0 + 1.20)
check("focus flap after firing does not re-trigger while held", padBlur.update(pressed: true, active: true, now: t0 + 1.55)
  && !padBlur.update(pressed: true, active: false, now: t0 + 1.60)
  && !padBlur.update(pressed: true, active: true, now: t0 + 1.70)
  && !padBlur.update(pressed: true, active: true, now: t0 + 2.50))

// Reset and clock skew edge cases
var padReset = GamepadHold()
padReset.reset(currentlyPressed: true)
check("reset while pressed waits for release", !padReset.update(pressed: true, active: true, now: t0)
  && !padReset.update(pressed: true, active: true, now: t0 + 1.0))
padReset.reset(currentlyPressed: false)
check("reset while released arms immediately", !padReset.update(pressed: true, active: true, now: t0 + 2.0)
  && padReset.update(pressed: true, active: true, now: t0 + 2.35))

var padClock = GamepadHold()
_ = padClock.update(pressed: true, active: true, now: t0 + 10.0)
check("backward clock adjustment re-anchors cleanly", !padClock.update(pressed: true, active: true, now: t0 + 5.0)
  && !padClock.update(pressed: true, active: true, now: t0 + 5.34)
  && padClock.update(pressed: true, active: true, now: t0 + 5.35))

// Two-stage L3 hold: 0.35s triggers price check, continuing to 0.95s opens advanced mode
var padStage = GamepadHold()
check("gamepad default advanced hold duration is 0.95s", padStage.advancedDuration == 0.95)
check("two-stage hold emits triggerPriceCheck at 0.35s",
  padStage.updateEvent(pressed: true, active: true, now: t0) == .none
  && padStage.updateEvent(pressed: true, active: true, now: t0 + 0.35) == .triggerPriceCheck
  && padStage.hasFired && !padStage.hasFiredAdvanced)
check("two-stage hold does not open advanced before 0.95s",
  padStage.updateEvent(pressed: true, active: true, now: t0 + 0.94) == .none
  && !padStage.hasFiredAdvanced)
check("two-stage hold emits openAdvanced once at 0.95s",
  padStage.updateEvent(pressed: true, active: true, now: t0 + 0.95) == .openAdvanced
  && padStage.hasFiredAdvanced)
check("two-stage hold does not repeat either stage while still held",
  padStage.updateEvent(pressed: true, active: true, now: t0 + 1.00) == .none
  && padStage.updateEvent(pressed: true, active: true, now: t0 + 2.50) == .none)
check("two-stage hold resets cleanly on release and re-arms both stages",
  padStage.updateEvent(pressed: false, active: true, now: t0 + 2.60) == .none
  && !padStage.hasFired && !padStage.hasFiredAdvanced
  && padStage.updateEvent(pressed: true, active: true, now: t0 + 3.00) == .none
  && padStage.updateEvent(pressed: true, active: true, now: t0 + 3.35) == .triggerPriceCheck
  && padStage.updateEvent(pressed: true, active: true, now: t0 + 3.95) == .openAdvanced)

// Releasing between stage 1 and stage 2 cancels stage 2
var padMidRelease = GamepadHold()
_ = padMidRelease.updateEvent(pressed: true, active: true, now: t0)
check("releasing between 0.35s and 0.95s never triggers openAdvanced",
  padMidRelease.updateEvent(pressed: true, active: true, now: t0 + 0.35) == .triggerPriceCheck
  && padMidRelease.updateEvent(pressed: false, active: true, now: t0 + 0.60) == .none
  && !padMidRelease.hasFiredAdvanced)

// Losing focus between stage 1 and stage 2 cancels stage 2 until release
var padMidBlur = GamepadHold()
_ = padMidBlur.updateEvent(pressed: true, active: true, now: t0)
check("losing focus between stage 1 and stage 2 cancels advanced until release",
  padMidBlur.updateEvent(pressed: true, active: true, now: t0 + 0.35) == .triggerPriceCheck
  && padMidBlur.updateEvent(pressed: true, active: false, now: t0 + 0.50) == .none
  && padMidBlur.updateEvent(pressed: true, active: true, now: t0 + 1.20) == .none
  && !padMidBlur.hasFiredAdvanced)

// Delayed tick jumping past both thresholds still emits stage 1 then stage 2 in order
var padJump = GamepadHold()
_ = padJump.updateEvent(pressed: true, active: true, now: t0)
check("delayed tick past 0.95s emits triggerPriceCheck then openAdvanced on next tick",
  padJump.updateEvent(pressed: true, active: true, now: t0 + 1.10) == .triggerPriceCheck
  && padJump.updateEvent(pressed: true, active: true, now: t0 + 1.13) == .openAdvanced
  && padJump.updateEvent(pressed: true, active: true, now: t0 + 1.20) == .none)

// Immediate focus-grab: stage 2 completes while panel owns focus, but new stage 1 never starts while panel owns focus
var padPanelFocus = GamepadHold()
check("stage 2 L3 hold completes cleanly after gamepad panel grabs focus at ~0.40s",
  padPanelFocus.updateEvent(pressed: true, active: true, canCompleteStage2: true, now: t0) == .none
  && padPanelFocus.updateEvent(pressed: true, active: true, canCompleteStage2: true, now: t0 + 0.35) == .triggerPriceCheck
  && padPanelFocus.updateEvent(pressed: true, active: false, canCompleteStage2: true, now: t0 + 0.45) == .none
  && padPanelFocus.updateEvent(pressed: true, active: false, canCompleteStage2: true, now: t0 + 0.95) == .openAdvanced
  && padPanelFocus.hasFiredAdvanced)
check("releasing and re-pressing L3 while panel (not PoE 2) is frontmost never fires stage 1",
  padPanelFocus.updateEvent(pressed: false, active: false, canCompleteStage2: true, now: t0 + 1.10) == .none
  && padPanelFocus.updateEvent(pressed: true, active: false, canCompleteStage2: true, now: t0 + 1.20) == .none
  && padPanelFocus.updateEvent(pressed: true, active: false, canCompleteStage2: true, now: t0 + 1.60) == .none
  && padPanelFocus.updateEvent(pressed: true, active: false, canCompleteStage2: true, now: t0 + 2.30) == .none
  && !padPanelFocus.hasFired)

var padPanelSwitchAway = GamepadHold()
_ = padPanelSwitchAway.updateEvent(pressed: true, active: true, canCompleteStage2: true, now: t0)
check("switching to an unrelated app cancels stage 2 even with canCompleteStage2 support",
  padPanelSwitchAway.updateEvent(pressed: true, active: true, canCompleteStage2: true, now: t0 + 0.35) == .triggerPriceCheck
  && padPanelSwitchAway.updateEvent(pressed: true, active: false, canCompleteStage2: false, now: t0 + 0.50) == .none
  && padPanelSwitchAway.updateEvent(pressed: true, active: false, canCompleteStage2: true, now: t0 + 1.10) == .none
  && !padPanelSwitchAway.hasFiredAdvanced)

// CLI flag parsing & immediate focus-grab policy
check("launch options default gamepad mode ON when launched directly without flags",
  PriceCheckLaunchOptions.parse(arguments: ["PoE2PriceCheck"])
  == PriceCheckLaunchOptions(fromLauncher: false, gamepadModeEnabled: true))
check("launch options keep gamepad mode ON for --from-launcher without explicit override",
  PriceCheckLaunchOptions.parse(arguments: ["PoE2PriceCheck", "--from-launcher"])
  == PriceCheckLaunchOptions(fromLauncher: true, gamepadModeEnabled: true))
check("launch options enable gamepad mode with --gamepad-mode",
  PriceCheckLaunchOptions.parse(arguments: ["PoE2PriceCheck", "--from-launcher", "--gamepad-mode"])
  == PriceCheckLaunchOptions(fromLauncher: true, gamepadModeEnabled: true))
check("launch options disable gamepad mode with --no-gamepad",
  PriceCheckLaunchOptions.parse(arguments: ["PoE2PriceCheck", "--from-launcher", "--no-gamepad"])
  == PriceCheckLaunchOptions(fromLauncher: true, gamepadModeEnabled: false))
check("launch options honor last explicit gamepad flag when both appear",
  PriceCheckLaunchOptions.parse(arguments: ["PoE2PriceCheck", "--no-gamepad", "--gamepad-mode"]).gamepadModeEnabled
  && !PriceCheckLaunchOptions.parse(arguments: ["PoE2PriceCheck", "--gamepad-mode", "--no-gamepad"]).gamepadModeEnabled)
check("focus policy grabs focus immediately for gamepad opens only when gamepad mode is enabled",
  GamepadPanelFocusPolicy.shouldGrabFocusOnPresent(fromGamepad: true, gamepadModeEnabled: true)
  && !GamepadPanelFocusPolicy.shouldGrabFocusOnPresent(fromGamepad: false, gamepadModeEnabled: true)
  && !GamepadPanelFocusPolicy.shouldGrabFocusOnPresent(fromGamepad: true, gamepadModeEnabled: false))

// Focus return & L3 hold timer recovery policies (Left Stick -> B -> next L3 regression)
check("focus return policy skips redundant activation when PoE 2 is already active frontmost",
  !GamepadFocusReturnPolicy.shouldActivateGame(appIsActive: false, panelIsKey: false, gameIsFrontmost: true)
  && GamepadFocusReturnPolicy.shouldActivateGame(appIsActive: true, panelIsKey: false, gameIsFrontmost: false)
  && GamepadFocusReturnPolicy.shouldActivateGame(appIsActive: false, panelIsKey: true, gameIsFrontmost: true)
  && GamepadFocusReturnPolicy.shouldActivateGame(appIsActive: false, panelIsKey: false, gameIsFrontmost: false))
check("hold timer policy polls L3 whenever panel owns focus OR in-game clipboard timer is absent",
  GamepadHoldTimerPolicy.needsHoldTimer(
    gamepadModeEnabled: true, inGame: false, hasGamepadPanelFocus: true,
    clipboardTimerActive: false, isHolding: true, hasFiredAdvanced: false)
  && GamepadHoldTimerPolicy.needsHoldTimer(
    gamepadModeEnabled: true, inGame: true, hasGamepadPanelFocus: false,
    clipboardTimerActive: false, isHolding: true, hasFiredAdvanced: false)
  && !GamepadHoldTimerPolicy.needsHoldTimer(
    gamepadModeEnabled: true, inGame: true, hasGamepadPanelFocus: false,
    clipboardTimerActive: true, isHolding: true, hasFiredAdvanced: false)
  && !GamepadHoldTimerPolicy.needsHoldTimer(
    gamepadModeEnabled: true, inGame: true, hasGamepadPanelFocus: false,
    clipboardTimerActive: false, isHolding: false, hasFiredAdvanced: false)
  && !GamepadHoldTimerPolicy.needsHoldTimer(
    gamepadModeEnabled: false, inGame: true, hasGamepadPanelFocus: false,
    clipboardTimerActive: false, isHolding: true, hasFiredAdvanced: false))

// Gamepad fixed panel placement
let mainScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
let padFrame = GamepadPanelLayout.frame(for: CGSize(width: 350, height: 240), in: mainScreen)
check("gamepad panel sits in fixed upper-right area inside screen",
  mainScreen.contains(padFrame)
  && padFrame.minX > mainScreen.midX
  && padFrame.maxY > mainScreen.midY
  && padFrame.maxX < mainScreen.maxX - 20)
let offsetScreen = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
let offsetFrame = GamepadPanelLayout.frame(for: CGSize(width: 350, height: 300), in: offsetScreen)
check("gamepad panel respects secondary monitor bounds",
  offsetScreen.contains(offsetFrame) && offsetFrame.minX > offsetScreen.midX && offsetFrame.maxY > offsetScreen.midY)
let tinyScreen = CGRect(x: 0, y: 0, width: 380, height: 260)
let tinyFrame = GamepadPanelLayout.frame(for: CGSize(width: 350, height: 240), in: tinyScreen)
check("gamepad panel clamps cleanly on small screens", tinyScreen.contains(tinyFrame))

// Gamepad event posting permission evaluation
check("permission allows posting on legacy macOS only when both AX and PostEvent are granted",
  GamepadEventPermission(axTrusted: true, postEventAllowed: true).canPostEvents
  && !GamepadEventPermission(axTrusted: true, postEventAllowed: true).likelyStaleEntry)
check("permission flags stale Accessibility entry on legacy macOS when AX is true but PostEvent is denied",
  !GamepadEventPermission(axTrusted: true, postEventAllowed: false).canPostEvents
  && GamepadEventPermission(axTrusted: true, postEventAllowed: false).likelyStaleEntry)
check("permission blocks when neither AX nor PostEvent is granted",
  !GamepadEventPermission(axTrusted: false, postEventAllowed: false).canPostEvents
  && !GamepadEventPermission(axTrusted: false, postEventAllowed: false).likelyStaleEntry)
check("permission blocks on legacy macOS when AX is false even if PostEvent reports true",
  !GamepadEventPermission(axTrusted: false, postEventAllowed: true).canPostEvents
  && !GamepadEventPermission(axTrusted: false, postEventAllowed: true).likelyStaleEntry)
check("permission allows macOS 27.3 per-target grant to PoE2 even when global PostEvent is false",
  GamepadEventPermission(axTrusted: true, postEventAllowed: false, targetTrusted: true).canPostEvents
  && !GamepadEventPermission(axTrusted: true, postEventAllowed: false, targetTrusted: true).likelyStaleEntry)
check("permission flags stale entry on macOS 27.3 when AX is true but both targetTrusted and PostEvent are false",
  !GamepadEventPermission(axTrusted: true, postEventAllowed: false, targetTrusted: false).canPostEvents
  && GamepadEventPermission(axTrusted: true, postEventAllowed: false, targetTrusted: false).likelyStaleEntry)
check("permission allows macOS 27.3 when global PostEvent is granted",
  GamepadEventPermission(axTrusted: true, postEventAllowed: true, targetTrusted: true).canPostEvents)
check("permission blocks macOS 27.3 when targetTrusted, AX and PostEvent are all false",
  !GamepadEventPermission(axTrusted: false, postEventAllowed: false, targetTrusted: false).canPostEvents
  && !GamepadEventPermission(axTrusted: false, postEventAllowed: false, targetTrusted: false).likelyStaleEntry)
check("delivery plan skips hidTap under per-target Accessibility so EventQuarantine does not drop it",
  GamepadEventDelivery.plan(for: GamepadEventPermission(axTrusted: true, postEventAllowed: false, targetTrusted: true))
  == [.sessionTap, .processPid])
check("delivery plan prefers sessionTap then processPid then hidTap under global PostEvent access",
  GamepadEventDelivery.plan(for: GamepadEventPermission(axTrusted: true, postEventAllowed: true, targetTrusted: true))
  == [.sessionTap, .processPid, .hidTap])

// MARK: Gamepad Advanced Edit Mode (Option 1)

// 1. R-side activation: Right Thumbstick & R3
var editorR3 = GamepadAdvancedEditor()
check("R3 ignored when not eligible or conditions empty",
  editorR3.pressR3(eligible: false, conditionCount: 5) == .none
  && editorR3.pressR3(eligible: true, conditionCount: 0) == .none
  && !editorR3.isEditing)
check("R3 enters edit mode at row 0 without stepping",
  editorR3.pressR3(eligible: true, conditionCount: 5) == .entered(index: 0)
  && editorR3.isEditing && editorR3.focusedIndex == 0)
check("R3 while already editing is a no-op",
  editorR3.pressR3(eligible: true, conditionCount: 5) == .none && editorR3.isEditing)

var editorStick = GamepadAdvancedEditor()
check("right stick within deadzone (< 0.45) does not enter edit mode",
  editorStick.updateRightStick(y: 0.44, eligible: true, conditionCount: 5, now: t0) == .none
  && editorStick.updateRightStick(y: -0.44, eligible: true, conditionCount: 5, now: t0 + 0.05) == .none
  && !editorStick.isEditing)
check("right stick down past deadzone enters edit mode and applies initial step 0 -> 1",
  editorStick.updateRightStick(y: -0.45, eligible: true, conditionCount: 5, now: t0 + 0.10) == .entered(index: 1)
  && editorStick.isEditing && editorStick.focusedIndex == 1)

var editorStickUp = GamepadAdvancedEditor()
check("right stick up from row 0 enters edit mode and clamps at 0",
  editorStickUp.updateRightStick(y: 0.50, eligible: true, conditionCount: 5, now: t0) == .entered(index: 0)
  && editorStickUp.isEditing && editorStickUp.focusedIndex == 0)

// 1b. Non-advanced (compact panel) activation & loading queue
check("canActivate allows R-side focus grab from non-advanced panel when conditions exist",
  GamepadAdvancedEditor.canActivate(panelVisible: true, needsAccessibility: false, conditionCount: 3, appOrGameFocused: true)
  && !GamepadAdvancedEditor.canActivate(panelVisible: true, needsAccessibility: false, conditionCount: 0, appOrGameFocused: true)
  && !GamepadAdvancedEditor.canActivate(panelVisible: false, needsAccessibility: false, conditionCount: 3, appOrGameFocused: true)
  && !GamepadAdvancedEditor.canActivate(panelVisible: true, needsAccessibility: true, conditionCount: 3, appOrGameFocused: true)
  && !GamepadAdvancedEditor.canActivate(panelVisible: true, needsAccessibility: false, conditionCount: 3, appOrGameFocused: false))

var compactStick = GamepadAdvancedEditor()
let compactRareEligible = GamepadAdvancedEditor.canActivate(panelVisible: true, needsAccessibility: false, conditionCount: 4, appOrGameFocused: true)
check("right stick activates edit mode directly from non-advanced compact panel when conditions exist",
  compactStick.updateRightStick(y: -0.75, eligible: compactRareEligible, conditionCount: 4, now: t0) == .entered(index: 1)
  && compactStick.isEditing && compactStick.focusedIndex == 1)

var compactR3 = GamepadAdvancedEditor()
check("R3 activates edit mode directly from non-advanced compact panel when conditions exist",
  compactR3.pressR3(eligible: compactRareEligible, conditionCount: 4) == .entered(index: 0)
  && compactR3.isEditing && compactR3.focusedIndex == 0)

var currencyPanel = GamepadAdvancedEditor()
let currencyEligible = GamepadAdvancedEditor.canActivate(panelVisible: true, needsAccessibility: false, conditionCount: 0, appOrGameFocused: true)
check("R-side stays inactive on non-loading item with empty conditions (e.g. currency)",
  !currencyEligible
  && currencyPanel.updateRightStick(y: -0.90, eligible: true, conditionCount: 0, loading: false, now: t0) == .none
  && currencyPanel.pressR3(eligible: true, conditionCount: 0, loading: false) == .none
  && !currencyPanel.isEditing && !currencyPanel.wantsEditAfterLoad)

var queuedStick = GamepadAdvancedEditor()
check("right stick during loading queues edit mode without stealing focus prematurely",
  queuedStick.updateRightStick(y: -0.80, eligible: true, conditionCount: 0, loading: true, now: t0) == .queueEnterOnLoad
  && !queuedStick.isEditing && queuedStick.wantsEditAfterLoad
  && queuedStick.updateRightStick(y: -0.80, eligible: true, conditionCount: 0, loading: true, now: t0 + 0.05) == .none)
check("queued edit enters at row 0 once lookup finishes with conditions",
  queuedStick.completePendingEnter(eligible: true, conditionCount: 5) == .entered(index: 0)
  && queuedStick.isEditing && !queuedStick.wantsEditAfterLoad && queuedStick.focusedIndex == 0)

var queuedCurrency = GamepadAdvancedEditor()
check("R3 during loading queues edit, then cleanly ignores if item finishes with no conditions",
  queuedCurrency.pressR3(eligible: true, conditionCount: 0, loading: true) == .queueEnterOnLoad
  && queuedCurrency.wantsEditAfterLoad
  && queuedCurrency.completePendingEnter(eligible: false, conditionCount: 0) == .none
  && !queuedCurrency.isEditing && !queuedCurrency.wantsEditAfterLoad)

var queuedReset = GamepadAdvancedEditor()
_ = queuedReset.pressR3(eligible: true, conditionCount: 0, loading: true)
queuedReset.reset()
check("reset clears pending edit-after-load queue",
  !queuedReset.wantsEditAfterLoad
  && queuedReset.completePendingEnter(eligible: true, conditionCount: 5) == .none
  && !queuedReset.isEditing)

// 2. Navigation bounds, deadzone filtering, repeat throttle (0.18s), and re-center
var nav = GamepadAdvancedEditor()
_ = nav.pressR3(eligible: true, conditionCount: 4)
check("initial down deflection moves immediately 0 -> 1",
  nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0) == .moved(index: 1)
  && nav.focusedIndex == 1)
check("repeat throttled before 0.18s",
  nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0 + 0.10) == .none
  && nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0 + 0.17) == .none
  && nav.focusedIndex == 1)
check("repeat fires at 0.18s -> index 2 and again at 0.36s -> index 3",
  nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0 + 0.18) == .moved(index: 2)
  && nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0 + 0.36) == .moved(index: 3)
  && nav.focusedIndex == 3
  && !nav.isSearchButtonFocused(conditionCount: 4))
check("moving down past last condition focuses bottom search button (index == conditionCount) and clamps there",
  nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0 + 0.54) == .moved(index: 4)
  && nav.focusedIndex == 4
  && nav.isSearchButtonFocused(conditionCount: 4)
  && nav.updateRightStick(y: -0.80, eligible: true, conditionCount: 4, now: t0 + 0.72) == .none
  && nav.focusedIndex == 4)
check("A while focused on bottom search button triggers search",
  nav.pressA(conditionCount: 4) == .search)
check("reversing direction moves up from bottom search button back to last condition (conditionCount - 1)",
  nav.updateRightStick(y: 0.70, eligible: true, conditionCount: 4, now: t0 + 0.73) == .moved(index: 3)
  && nav.focusedIndex == 3
  && !nav.isSearchButtonFocused(conditionCount: 4))
check("re-centering resets repeat timer so next deflection steps immediately",
  nav.updateRightStick(y: 0.10, eligible: true, conditionCount: 4, now: t0 + 0.74) == .none
  && nav.heldDirection == .neutral
  && nav.updateRightStick(y: 0.70, eligible: true, conditionCount: 4, now: t0 + 0.75) == .moved(index: 2)
  && nav.updateRightStick(y: 0.0, eligible: true, conditionCount: 4, now: t0 + 0.76) == .none
  && nav.updateRightStick(y: 0.70, eligible: true, conditionCount: 4, now: t0 + 0.77) == .moved(index: 1)
  && nav.updateRightStick(y: 0.0, eligible: true, conditionCount: 4, now: t0 + 0.78) == .none
  && nav.updateRightStick(y: 0.70, eligible: true, conditionCount: 4, now: t0 + 0.79) == .moved(index: 0)
  && nav.focusedIndex == 0)
check("navigation clamps at upper bound (0)",
  nav.updateRightStick(y: 0.70, eligible: true, conditionCount: 4, now: t0 + 1.00) == .none
  && nav.focusedIndex == 0)

// 3. Actions in edit mode: A, RB, RT (edge detection), Y, X, B
check("A toggles currently focused condition row when not on search button",
  nav.pressA(conditionCount: 4) == .toggleSelected(index: 0))
check("RB triggers custom search immediately anywhere in edit mode",
  nav.pressRB() == .search)
check("Y tightens slack by -1",
  nav.pressY() == .adjustSlack(-1))
check("RT cycles slack once per trigger pull with edge detection",
  nav.updateRightTrigger(value: 0.49, pressed: false) == .none
  && nav.updateRightTrigger(value: 0.50, pressed: false) == .cycleSlack
  && nav.updateRightTrigger(value: 0.90, pressed: true) == .none
  && nav.updateRightTrigger(value: 0.40, pressed: false) == .none
  && nav.updateRightTrigger(value: 0.20, pressed: false) == .none
  && nav.updateRightTrigger(value: 0.60, pressed: true) == .cycleSlack)
check("nextCycledSlack wraps cleanly 0 -> 1 -> ... -> maxSlack -> 0",
  GamepadAdvancedEditor.nextCycledSlack(0, maxSlack: 2) == 1
  && GamepadAdvancedEditor.nextCycledSlack(1, maxSlack: 2) == 2
  && GamepadAdvancedEditor.nextCycledSlack(2, maxSlack: 2) == 0
  && GamepadAdvancedEditor.nextCycledSlack(0, maxSlack: 0) == 0)
check("X triggers custom search in edit mode", nav.pressX() == .search)
check("B in edit mode exits and requests panel close",
  nav.pressB() == .closePanel && !nav.isEditing && nav.focusedIndex == 0)
check("editing buttons are no-ops when not in edit mode",
  nav.pressA(conditionCount: 4) == .none
  && nav.pressRB() == .none
  && nav.pressY() == .none
  && nav.updateRightTrigger(value: 1.0, pressed: true) == .none
  && nav.pressX() == .none
  && nav.pressB() == .none)

// 4. L-side instant return to game (Left Thumbstick & D-Pad)
var lReturn = GamepadAdvancedEditor()
_ = lReturn.pressR3(eligible: true, conditionCount: 5)
_ = lReturn.updateRightStick(y: -0.8, eligible: true, conditionCount: 5, now: t0)
check("left stick within deadzone (hypot < 0.45) stays in edit mode",
  lReturn.updateLeftStick(x: 0.30, y: 0.30) == .none && lReturn.isEditing)
check("left stick past deadzone (hypot >= 0.45) exits edit mode and returns to game",
  lReturn.updateLeftStick(x: 0.35, y: 0.35) == .returnToGame && !lReturn.isEditing)
check("re-entering edit mode via R3 preserves valid focused index on same item",
  lReturn.pressR3(eligible: true, conditionCount: 5) == .entered(index: 1) && lReturn.focusedIndex == 1)
check("D-Pad direction exits edit mode and returns to game",
  lReturn.pressDPad(up: false, down: false, left: false, right: false) == .none
  && lReturn.isEditing
  && lReturn.pressDPad(right: true) == .returnToGame
  && !lReturn.isEditing)
check("L-side inputs do nothing when not in edit mode and panel is not gamepad-focused",
  lReturn.updateLeftStick(x: 1.0, y: 0.0) == .none
  && lReturn.pressDPad(up: true) == .none)

// 4b. L-side instant return from compact mode (including empty-condition items) when panel owns gamepad focus
var compactFocus = GamepadAdvancedEditor()
check("left stick within deadzone stays focused on compact gamepad panel",
  compactFocus.updateLeftStick(x: 0.25, y: 0.25, panelFocused: true) == .none && !compactFocus.isEditing)
check("left stick past deadzone immediately returns to game from compact gamepad panel (even with 0 conditions)",
  compactFocus.updateLeftStick(x: -0.60, y: 0.0, panelFocused: true) == .returnToGame && !compactFocus.isEditing)
check("D-Pad direction immediately returns to game from compact gamepad panel",
  compactFocus.pressDPad(panelFocused: true) == .none
  && compactFocus.pressDPad(down: true, panelFocused: true) == .returnToGame
  && !compactFocus.isEditing)
check("enterImmediate enters edit mode at row 0 when L3 hold opens Advanced",
  compactFocus.enterImmediate(conditionCount: 0) == .none
  && compactFocus.enterImmediate(conditionCount: 4) == .entered(index: 0)
  && compactFocus.isEditing && compactFocus.focusedIndex == 0
  && compactFocus.enterImmediate(conditionCount: 4) == .none)

// 5. Slack count clamping (0...maxSlack, tighten/loosen, recalculating on condition toggle)
var bootSlackConds = boots.flatMap { TradeQuery.similar($0) }?.conditions ?? []
// On boots: ev (property), movement (pinned), life (pinned), evasion/deflection/cold-res/dex (loose stats).
let initialMaxSlack = GamepadAdvancedEditor.maxSlack(for: bootSlackConds)
let looseSelectedCount = bootSlackConds.filter { $0.selected && !$0.pinned && $0.stat != nil }.count
check("maxSlack matches max(0, looseSelectedCount - 1)",
  initialMaxSlack == max(0, looseSelectedCount - 1) && looseSelectedCount >= 2 && initialMaxSlack >= 1)
check("clampSlack bounds values into 0...maxSlack",
  GamepadAdvancedEditor.clampSlack(-1, for: bootSlackConds) == 0
  && GamepadAdvancedEditor.clampSlack(0, for: bootSlackConds) == 0
  && GamepadAdvancedEditor.clampSlack(initialMaxSlack, for: bootSlackConds) == initialMaxSlack
  && GamepadAdvancedEditor.clampSlack(initialMaxSlack + 5, for: bootSlackConds) == initialMaxSlack)
check("unique items always have maxSlack == 0",
  GamepadAdvancedEditor.maxSlack(for: flame.choices.map { var c = $0; c.selected = true; return c }, isUnique: true) == 0)

// Item with automatic.slack == 0 but 2 loose selected stats can still loosen to slack = 1
let twoModRing = gear("戒指", "+80最大生命\n+30%火焰抗性")
let twoModAuto = twoModRing.flatMap { TradeQuery.similar($0) }
let twoModConds = twoModAuto?.conditions ?? []
check("item starting at automatic.slack == 0 still allows customSlack up to maxSlack == 1",
  twoModAuto?.slack == 0
  && GamepadAdvancedEditor.maxSlack(for: twoModConds) == 1
  && twoModRing.flatMap { TradeQuery.custom($0, conditions: twoModConds, looseness: 0, slack: 1) }?.slack == 1)

// Toggling loose conditions recalculates maxSlack and clamps customSlack cleanly
var toggledConds = bootSlackConds
var simulatedSlack = GamepadAdvancedEditor.maxSlack(for: toggledConds)
for idx in toggledConds.indices where toggledConds[idx].selected && !toggledConds[idx].pinned && toggledConds[idx].stat != nil {
  toggledConds[idx].selected = false
  simulatedSlack = GamepadAdvancedEditor.clampSlack(simulatedSlack, for: toggledConds)
  break
}
check("toggling off a loose condition reduces maxSlack and clamps customSlack",
  GamepadAdvancedEditor.maxSlack(for: toggledConds) == max(0, initialMaxSlack - 1)
  && simulatedSlack == GamepadAdvancedEditor.maxSlack(for: toggledConds))
for idx in toggledConds.indices where toggledConds[idx].selected && !toggledConds[idx].pinned && toggledConds[idx].stat != nil {
  toggledConds[idx].selected = false
}
check("deselecting all loose conditions clamps slack to 0",
  GamepadAdvancedEditor.maxSlack(for: toggledConds) == 0
  && GamepadAdvancedEditor.clampSlack(2, for: toggledConds) == 0)

// 6. Reset / hide / eligibility loss cleanup
var cleanup = GamepadAdvancedEditor()
_ = cleanup.pressR3(eligible: true, conditionCount: 5)
_ = cleanup.updateRightStick(y: -0.9, eligible: true, conditionCount: 5, now: t0)
cleanup.syncConditionCount(2)
check("syncConditionCount keeps valid focused index safely", cleanup.focusedIndex == 1 && cleanup.isEditing)
_ = cleanup.updateRightStick(y: -0.9, eligible: true, conditionCount: 2, now: t0 + 0.20)
check("syncConditionCount clamps search button index to new count",
  cleanup.focusedIndex == 2 && { cleanup.syncConditionCount(1); return cleanup.focusedIndex == 1 && cleanup.isSearchButtonFocused(conditionCount: 1) }())
cleanup.syncConditionCount(0)
check("syncConditionCount(0) resets edit mode cleanly", !cleanup.isEditing && cleanup.focusedIndex == 0)
_ = cleanup.pressR3(eligible: true, conditionCount: 5)
_ = cleanup.updateRightStick(y: -0.9, eligible: true, conditionCount: 5, now: t0 + 1)
check("losing eligibility exits edit mode",
  cleanup.updateRightStick(y: -0.9, eligible: false, conditionCount: 5, now: t0 + 2) == .none
  && !cleanup.isEditing)
_ = cleanup.pressR3(eligible: true, conditionCount: 5)
cleanup.reset()
check("reset clears editing state, index, direction, and trigger latch",
  !cleanup.isEditing && cleanup.focusedIndex == 0 && cleanup.heldDirection == .neutral)

// MARK: Waystones

let zhWaystone = dictionary.parse("""
物品種類: 換界石
稀有度: 稀有
忘卻羅盤
換界石（階級 15）
--------
怪物等級: 79
可用的復活數: 0 (augmented)
物品稀有度: +37% (augmented)
怪群大小: +16% (augmented)
怪物稀有度: +25% (augmented)
怪物效能: +26% (augmented)
換界石掉落機率: +120% (augmented)
--------
物品等級: 82
--------
{ 前綴 "穿孔的"(階層：1) }
怪物有18(15-20)%機率在擊中時引起流血
{ 前綴 "短暫的"(階層：1) }
怪物增加14(10-15)%攻擊、施放、移動速度
{ 前綴 "痛苦的"(階層：1) }
增加17(15-19)%怪物傷害
{ 前綴 "凍傷的"(階層：1) }
怪物造成等同於傷害17(15-19)%的額外冰冷傷害
{ 後綴 "禦魔之"(階層：1) }
怪物身上的詛咒具有43(50-40)%更少效果
{ 後綴 "乾旱之"(階層：1) }
減少32(35-30)%玩家獲得的藥劑充能
{ 後綴 "緩衝之"(階層：1) }
怪物獲得等同於17(12-25)%最大生命的額外最大能量護盾
{ 後綴 "堅定不移之"(階層：1) }
增加74(70-79)%怪物異常狀態門檻
增加61(60-69)%怪物的暈眩門檻
--------
可用於地圖裝置以進入地圖。每個換界石只能被使用一次。
--------
已汙染
""")
check("zh waystone parsed", zhWaystone?.isWaystone == true && zhWaystone?.corrupted == true && zhWaystone?.stats.count == 9
  && zhWaystone?.waystone == WaystoneProperties(tier: 15, bonus: 120, itemRarity: 37, packSize: 16, monsterRarity: 25, effectiveness: 26, revives: 0, areaLevel: 79))

let wsAuto0 = zhWaystone.flatMap { TradeQuery.similar($0, looseness: 0) }
let wsAuto0Json = json(wsAuto0)
check("zh waystone default query uses map_filters and exact tier", wsAuto0Json.contains("\"category\":{\"option\":\"map.waystone\"}")
  && wsAuto0Json.contains("\"rarity\":{\"option\":\"rare\"}")
  && wsAuto0Json.contains("\"map_tier\":{\"max\":15,\"min\":15}")
  && wsAuto0Json.contains("\"map_bonus\":{\"min\":108}")
  && wsAuto0Json.contains("\"map_iir\":{\"min\":33}")
  && wsAuto0Json.contains("\"map_packsize\":{\"min\":14}")
  && wsAuto0Json.contains("\"map_rare_monsters\":{\"min\":22}")
  && wsAuto0Json.contains("\"map_magic_monsters\":{\"min\":23}")
  && !wsAuto0Json.contains("explicit.") && !wsAuto0Json.contains("misc_filters"))
let wsConds = wsAuto0?.conditions ?? []
check("zh waystone conditions order, selection, unique ids and no zero revives",
  wsAuto0?.slack == 0
  && Set(wsConds.map(\.id)).count == wsConds.count
  && wsConds.filter(\.selected).map(\.id) == ["map_tier", "map_bonus", "map_iir", "map_packsize", "map_rare_monsters", "map_magic_monsters"]
  && !wsConds.contains { $0.id == "map_revives" }
  && wsConds.contains { $0.id == "area_level" && !$0.selected }
  && wsConds.contains { $0.id == "corrupted" && !$0.selected }
  && wsConds.filter { $0.id.hasPrefix("explicit.") }.count == 9
  && wsConds.filter { $0.id.hasPrefix("explicit.") }.allSatisfy { !$0.selected }
  && (wsConds.firstIndex { $0.id == "corrupted" } ?? 99) < (wsConds.firstIndex { $0.id.hasPrefix("explicit.") } ?? 0))
check("zh waystone unchanged custom search matches automatic",
  wsAuto0.flatMap { auto in TradeQuery.custom(zhWaystone!, conditions: auto.conditions, looseness: auto.looseness, slack: auto.slack).map { json($0) == wsAuto0Json } } == true)

let wsAuto1 = zhWaystone.flatMap { TradeQuery.similar($0, looseness: 1) }
let wsAuto2 = zhWaystone.flatMap { TradeQuery.similar($0, looseness: 2) }
check("waystone looseness 1 keeps all core filters at 85%",
  json(wsAuto1).contains("\"map_tier\":{\"max\":15,\"min\":15}")
  && json(wsAuto1).contains("\"map_bonus\":{\"min\":102}")
  && json(wsAuto1).contains("\"map_packsize\":{\"min\":13}")
  && wsAuto1?.conditions.filter(\.selected).count == 6)
check("waystone looseness 2 keeps tier plus bonus and iir at 80%",
  json(wsAuto2).contains("\"map_tier\":{\"max\":15,\"min\":15}")
  && json(wsAuto2).contains("\"map_bonus\":{\"min\":96}")
  && json(wsAuto2).contains("\"map_iir\":{\"min\":29}")
  && !json(wsAuto2).contains("map_packsize")
  && wsAuto2?.conditions.filter(\.selected).map(\.id) == ["map_tier", "map_bonus", "map_iir"]
  && wsAuto2?.conditions.contains { $0.id == "map_packsize" && !$0.selected } == true)

let enWaystone = dictionary.parse("""
Item Class: Waystones
Rarity: Rare
Evil Resolve
Waystone (Tier 15)
--------
Monster Level: 79
Revives Available: 2 (augmented)
Item Rarity: +30% (augmented)
Pack Size: +15% (augmented)
Monster Rarity: +23% (augmented)
Monster Effectiveness: +28% (augmented)
Waystone Drop Chance: +100% (augmented)
--------
Item Level: 82
--------
Players in Area are 24% Delirious (enchant)
--------
24% more Monster Life
Monsters deal 18% of Damage as Extra Lightning
--------
Corrupted
""")
check("en waystone parsed with empty stats and delirium enchant",
  enWaystone?.isWaystone == true && enWaystone?.stats.isEmpty == true
  && enWaystone?.waystone == WaystoneProperties(tier: 15, bonus: 100, itemRarity: 30, packSize: 15, monsterRarity: 23, effectiveness: 28, revives: 2, areaLevel: 79)
  && enWaystone?.enchants.first?.ids == ["enchant.stat_1715784068"]
  && enWaystone?.enchants.first?.value == 24)
let enWsAuto = enWaystone.flatMap { TradeQuery.similar($0) }
check("en waystone searches without explicit stats and offers revives and enchant unchecked",
  json(enWsAuto).contains("\"map_tier\":{\"max\":15,\"min\":15}")
  && json(enWsAuto).contains("\"map_bonus\":{\"min\":90}")
  && enWsAuto?.conditions.contains { $0.id == "map_revives" && !$0.selected } == true
  && enWsAuto?.conditions.contains { $0.id == "enchant.stat_1715784068" && !$0.selected && $0.label.contains("（附魔）") } == true)

let customEnConds = (enWsAuto?.conditions ?? []).map { cond -> TradeQuery.Condition in
  var c = cond
  if c.id == "map_tier" { c.edit("16") }
  if c.id == "map_bonus" { c.edit("110") }
  if c.id == "map_revives" || c.id == "area_level" || c.id == "corrupted" || c.id == "enchant.stat_1715784068" { c.selected = true }
  return c
}
let customEnJson = json(enWaystone.flatMap { TradeQuery.custom($0, conditions: customEnConds, looseness: 0) })
check("waystone custom search includes map_filters, misc_filters, and enchant",
  customEnJson.contains("\"map_tier\":{\"max\":16,\"min\":16}")
  && customEnJson.contains("\"map_bonus\":{\"min\":110}")
  && customEnJson.contains("\"map_revives\":{\"min\":2}")
  && customEnJson.contains("\"area_level\":{\"min\":79}")
  && customEnJson.contains("\"corrupted\":{\"option\":\"true\"}")
  && customEnJson.contains("\"id\":\"enchant.stat_1715784068\""))

let customZhWithMod = (wsAuto0?.conditions ?? []).map { cond -> TradeQuery.Condition in
  var c = cond
  if c.id == "explicit.stat_2481048894" || c.id.hasPrefix("explicit.") && c.label.contains("流血") { c.selected = true }
  return c
}
let customZhJson = json(zhWaystone.flatMap { TradeQuery.custom($0, conditions: customZhWithMod, looseness: 0) })
check("waystone custom search can opt into explicit monster mod",
  customZhJson.contains("\"map_tier\":{\"max\":15,\"min\":15}") && customZhJson.contains("explicit."))

let zhDelirious = dictionary.parse("""
物品種類: 換界石
稀有度: 稀有
迷霧羅盤
換界石（階級 15）
--------
怪物等級: 79
換界石掉落機率: +80% (augmented)
--------
物品等級: 81
--------
{ 附魔 }
區域中玩家的譫妄為30%
--------
{ 前綴 "痛苦的"(階層：1) }
增加17(15-19)%怪物傷害
""")
check("zh waystone advanced enchant header separated from explicit stats",
  zhDelirious?.enchants.map(\.ids) == [["enchant.stat_1715784068"]]
  && zhDelirious?.enchants.first?.value == 30
  && zhDelirious?.stats.count == 1)

let magicPackOnly = dictionary.parse("""
Item Class: Waystones
Rarity: Magic
Teeming Waystone (Tier 14)
--------
Monster Level: 78
Monster Pack Size: +12% (augmented)
""")
check("magic waystone without bonus/iir keeps packsize at loosest",
  json(magicPackOnly.flatMap { TradeQuery.similar($0, looseness: TradeQuery.loosest) }).contains("\"rarity\":{\"option\":\"magic\"}")
  && json(magicPackOnly.flatMap { TradeQuery.similar($0, looseness: TradeQuery.loosest) }).contains("\"map_packsize\":{\"min\":9}"))

let normalWs = dictionary.parse("""
物品種類: 換界石
稀有度: 普通
換界石（階級 15）
--------
怪物等級: 79
可用的復活數: 6
""")
check("normal waystone uses normal rarity and exact tier",
  json(normalWs.flatMap { TradeQuery.similar($0) }).contains("\"rarity\":{\"option\":\"normal\"}")
  && json(normalWs.flatMap { TradeQuery.similar($0) }).contains("\"map_tier\":{\"max\":15,\"min\":15}"))

let tierFallbackWs = dictionary.parse("""
Item Class: Waystones
Rarity: Rare
Future Map
Unknown Waystone
--------
Waystone Tier: 17
Waystone Drop Chance: +50%
""")
check("waystone tier falls back to property line",
  tierFallbackWs?.waystone.tier == 17 && json(tierFallbackWs.flatMap { TradeQuery.similar($0) }).contains("\"map_tier\":{\"max\":17,\"min\":17}"))

// MARK: Non-unique category search

func queryJSON(_ query: [String: Any]?) -> String {
  guard let query, let data = try? JSONSerialization.data(withJSONObject: query, options: [.sortedKeys]) else { return "" }
  return String(decoding: data, as: UTF8.self)
}
func planResult(_ item: ParsedItem?, allowSlack: Bool = true) -> (kind: String, json: String, hasNameOrType: Bool) {
  guard let item else { return ("nil", "", false) }
  let checkTop = { (q: [String: Any]) in q["name"] != nil || q["type"] != nil }
  switch TradeQuery.plan(item, uniqueBases: dictionary.uniqueBases, allowSlack: allowSlack) {
  case .unique(let name, let base):
    let q = TradeQuery.named(name, base: base)
    return ("unique", queryJSON(q), checkTop(q))
  case .unidentifiedUnique(let base): return ("unidentifiedUnique", base, false)
  case .unidentified(let q, _): return ("unidentified", queryJSON(q), checkTop(q))
  case .similar(let s, _): return ("similar", queryJSON(s.query), checkTop(s.query))
  case .category(let q, _): return ("category", queryJSON(q), checkTop(q))
  case .currencyOrNamed(let base, let gem): return (gem ? "gem" : "currencyOrNamed", base, false)
  case .unreadableRare: return ("unreadableRare", "", false)
  case .unknown: return ("unknown", "", false)
  }
}

let unidGlovesPlan = planResult(gloves)
check("unidentified rare gloves searches by slot category, not base name",
  unidGlovesPlan.kind == "unidentified"
  && unidGlovesPlan.json.contains("\"category\":{\"option\":\"armour.gloves\"}")
  && unidGlovesPlan.json.contains("\"rarity\":{\"option\":\"rare\"}")
  && unidGlovesPlan.json.contains("\"identified\":{\"option\":\"false\"}")
  && unidGlovesPlan.json.contains("\"unidentified_tier\":{\"min\":2}")
  && !unidGlovesPlan.hasNameOrType)

let unidUnknownBase = dictionary.parse("物品種類: 鞋子\n稀有度: 稀有\n全新未知長靴\n--------\n未鑑定\n")
let unidUnknownPlan = planResult(unidUnknownBase)
check("unidentified rare with unknown base still searches by slot category",
  unidUnknownPlan.kind == "unidentified"
  && unidUnknownPlan.json.contains("\"category\":{\"option\":\"armour.boots\"}")
  && !unidUnknownPlan.hasNameOrType)

let unidWaystone = dictionary.parse("物品種類: 換界石\n稀有度: 稀有\n換界石（階級 15）\n--------\n未鑑定\n")
let unidWaystonePlan = planResult(unidWaystone)
check("unidentified waystone searches by map.waystone and exact tier, not base name",
  unidWaystonePlan.kind == "unidentified"
  && unidWaystonePlan.json.contains("\"category\":{\"option\":\"map.waystone\"}")
  && unidWaystonePlan.json.contains("\"map_tier\":{\"max\":15,\"min\":15}")
  && !unidWaystonePlan.hasNameOrType)

let normalBoots = dictionary.parse("物品種類: 鞋子\n稀有度: 普通\n龍鱗長靴\n--------\n閃避值: 100\n--------\n物品等級: 82\n")
let normalBootsPlan = planResult(normalBoots)
check("normal equipment searches by slot category and normal rarity, not base name",
  normalBoots?.rarity == .normal && normalBootsPlan.kind == "category"
  && normalBootsPlan.json.contains("\"category\":{\"option\":\"armour.boots\"}")
  && normalBootsPlan.json.contains("\"rarity\":{\"option\":\"normal\"}")
  && !normalBootsPlan.hasNameOrType)

let englishNormalHelmet = dictionary.parse("Item Class: Helmets\nRarity: Normal\nFelt Cap\n--------\nItem Level: 75\n")
let englishNormalPlan = planResult(englishNormalHelmet)
check("English normal equipment searches by slot category",
  englishNormalPlan.kind == "category"
  && englishNormalPlan.json.contains("\"category\":{\"option\":\"armour.helmet\"}")
  && englishNormalPlan.json.contains("\"rarity\":{\"option\":\"normal\"}")
  && !englishNormalPlan.hasNameOrType)

let magicNoStatsPlan = planResult(magic)
check("magic equipment without matched stats searches by slot category and magic rarity, not base name",
  magicNoStatsPlan.kind == "category"
  && magicNoStatsPlan.json.contains("\"category\":{\"option\":\"armour.helmet\"}")
  && magicNoStatsPlan.json.contains("\"rarity\":{\"option\":\"magic\"}")
  && !magicNoStatsPlan.hasNameOrType)

let magicWithStatsPlan = planResult(magicRune)
check("magic equipment with stats searches by slot category and stats, not base name",
  magicWithStatsPlan.kind == "similar"
  && magicWithStatsPlan.json.contains("\"category\":{\"option\":\"weapon.bow\"}")
  && magicWithStatsPlan.json.contains("\"rarity\":{\"option\":\"magic\"}")
  && !magicWithStatsPlan.hasNameOrType)

let rareBootsPlan = planResult(boots)
check("rare equipment searches by slot category without base name or title",
  rareBootsPlan.kind == "similar"
  && rareBootsPlan.json.contains("\"category\":{\"option\":\"armour.boots\"}")
  && !rareBootsPlan.hasNameOrType)

let rareUnreadable = dictionary.parse("物品種類: 鞋子\n稀有度: 稀有\n昏暗 套靴\n龍鱗長靴\n--------\n物品等級: 82\n")
check("rare equipment without readable stats does not fall back to base name",
  planResult(rareUnreadable).kind == "unreadableRare")

let smallRelic = dictionary.parse("物品種類: 小型聖物\n稀有度: 魔法\n測試聖物\n--------\n物品等級: 78\n")
let smallRelicPlan = planResult(smallRelic)
check("small relic maps to sanctum.relic category instead of base name",
  smallRelic?.itemClass == "Small Relics" && smallRelicPlan.kind == "category"
  && smallRelicPlan.json.contains("\"category\":{\"option\":\"sanctum.relic\"}")
  && !smallRelicPlan.hasNameOrType)

let jaSmallRelic = dictionary.parse("アイテムクラス: レリック (小)\nレアリティ: マジック\nテスト\n--------\n")
check("normalized Japanese item class resolves even without extra space",
  jaSmallRelic?.itemClass == "Small Relics" && TradeQuery.category(for: jaSmallRelic!) == "sanctum.relic")

let altLabelBoots = dictionary.parse("物品類別: 鞋子\n稀有度: 普通\n龍鱗長靴\n--------\n")
check("alternate item class label 物品類別 resolves to category",
  altLabelBoots?.itemClass == "Boots" && planResult(altLabelBoots).json.contains("\"category\":{\"option\":\"armour.boots\"}")
  && !planResult(altLabelBoots).hasNameOrType)

let bareWaystone = dictionary.parse("物品種類: 換界石\n稀有度: 普通\n未知換界石\n--------\n")
let bareWaystonePlan = planResult(bareWaystone)
check("waystone without properties falls back to map.waystone category, not base name",
  bareWaystonePlan.kind == "category"
  && bareWaystonePlan.json.contains("\"category\":{\"option\":\"map.waystone\"}")
  && bareWaystonePlan.json.contains("\"rarity\":{\"option\":\"normal\"}")
  && !bareWaystonePlan.hasNameOrType)

let currencyPlan = planResult(divine)
check("currency still uses currency/named path", currencyPlan.kind == "currencyOrNamed" && currencyPlan.json == "Divine Orb")

let gemPlan = planResult(gem)
check("uncut gem still uses currency/named path", gemPlan.kind == "currencyOrNamed" && gemPlan.json == "Uncut Skill Gem (Level 19)")

let skillGem = dictionary.parse("物品種類: 技能寶石\n稀有度: 寶石\n閃電箭矢\n--------\n等級: 19\n")
let skillGemPlan = planResult(skillGem)
check("skill gem stays on named gem path", skillGemPlan.kind == "gem")

let uniquePlan = planResult(goldrim)
check("unique still searches by unique name and base",
  uniquePlan.kind == "unique" && uniquePlan.json.contains("\"name\":\"Goldrim\"") && uniquePlan.json.contains("\"type\":\"Felt Cap\""))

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
