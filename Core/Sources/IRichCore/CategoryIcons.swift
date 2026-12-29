import Foundation

/// Finds a fitting symbol for a category from its name, in English or Chinese.
public enum CategoryIcon {
    /// The symbol for the first thing the name mentions. At the same place the longest word wins, so "pet food" is not taken for food.
    public static func match(_ name: String) -> String? {
        let text = Brand.plain(name)
        var best: (symbol: String, at: String.Index, length: Int)?
        for (symbol, words) in all {
            for word in words {
                let found: String.Index?
                // Chinese names have no spaces between words.
                if word.unicodeScalars.contains(where: { $0.value > 0x2E80 }) { found = text.range(of: word)?.lowerBound }
                else { found = (text.range(of: " \(word) ") ?? text.range(of: " \(word)s ")).map { text.index(after: $0.lowerBound) } }
                guard let found else { continue }
                if best == nil || found < best!.at || found == best!.at && word.count > best!.length { best = (symbol, found, word.count) }
            }
        }
        return best?.symbol
    }

    /// Every symbol that can be suggested.
    public static var symbols: [String] { all.map(\.0) }

    private static let all: [(String, [String])] = [
        ("fork.knife", ["food", "meal", "eating", "eating out", "dining", "dinner", "lunch", "restaurant", "餐饮", "吃饭", "三餐", "午餐", "晚餐", "正餐", "外出就餐", "餐厅", "美食", "聚餐"]),
        ("sun.horizon", ["breakfast", "brunch", "早餐", "早饭"]),
        ("cup.and.saucer", ["coffee", "tea", "cafe", "café", "drink", "beverage", "bubble tea", "咖啡", "奶茶", "饮料", "饮品", "茶"]),
        ("takeoutbag.and.cup.and.straw", ["fast food", "takeaway", "takeout", "food delivery", "delivery food", "外卖", "快餐"]),
        ("wineglass", ["alcohol", "bar", "beer", "wine", "liquor", "酒水", "喝酒", "酒吧", "烟酒"]),
        ("birthday.cake", ["snack", "dessert", "cake", "bakery", "sweet", "birthday", "零食", "甜品", "蛋糕", "生日", "面包"]),
        ("carrot", ["fruit", "vegetable", "水果", "蔬菜", "果蔬"]),
        ("cart", ["grocery", "groceries", "supermarket", "market", "买菜", "超市", "食材", "生鲜"]),
        ("tram", ["transport", "transportation", "train", "metro", "mrt", "lrt", "subway", "ez link", "交通", "地铁", "火车", "高铁"]),
        ("bus", ["bus", "public transport", "commute", "公交", "公共交通", "巴士", "通勤"]),
        ("car", ["taxi", "car", "grab", "gojek", "uber", "ride", "ride hailing", "vehicle", "auto", "打车", "出租车", "汽车", "用车", "养车", "车"]),
        ("fuelpump", ["fuel", "petrol", "gas station", "gasoline", "diesel", "加油", "油费"]),
        ("parkingsign", ["parking", "停车"]),
        ("road.lanes", ["toll", "erp", "过路费", "高速"]),
        ("bicycle", ["bicycle", "bike", "cycling", "单车", "自行车", "骑行"]),
        ("airplane", ["travel", "flight", "airfare", "trip", "旅行", "旅游", "机票", "飞机"]),
        ("bed.double", ["hotel", "accommodation", "lodging", "airbnb", "酒店", "住宿", "民宿"]),
        ("beach.umbrella", ["holiday", "vacation", "度假"]),
        ("bag", ["shopping", "online shopping", "购物", "网购"]),
        ("tshirt", ["clothes", "clothing", "apparel", "fashion", "衣服", "衣物", "服饰", "服装"]),
        ("shoe", ["shoe", "footwear", "鞋"]),
        ("comb", ["beauty", "hair", "haircut", "salon", "cosmetic", "makeup", "skincare", "personal care", "grooming", "美容", "美发", "理发", "化妆品", "护肤", "美妆"]),
        ("desktopcomputer", ["electronic", "computer", "gadget", "digital", "tech", "数码", "电脑", "电子"]),
        ("house", ["home", "housing", "house", "居住", "住房", "居家", "家居"]),
        ("key", ["rent", "rental", "mortgage", "房租", "房贷", "租金"]),
        ("sofa", ["furniture", "furnishing", "家具"]),
        ("washer", ["household", "laundry", "cleaning", "daily", "daily necessities", "日用", "日用品", "洗衣", "清洁", "家务"]),
        ("refrigerator", ["appliance", "kitchen", "家电", "厨房"]),
        ("hammer", ["repair", "maintenance", "renovation", "side income", "freelance", "维修", "装修", "副业", "兼职"]),
        ("bolt", ["utility", "utilities", "electricity", "electric", "power", "水电", "电费", "水电燃气", "水电煤"]),
        ("drop", ["water", "水费"]),
        ("flame", ["gas", "heating", "燃气", "煤气"]),
        ("wifi", ["internet", "broadband", "wifi", "网费", "宽带", "网络"]),
        ("iphone", ["phone", "mobile", "telco", "话费", "手机", "通讯", "电话"]),
        ("cross.case", ["health", "healthcare", "medical", "hospital", "健康", "医疗", "医院", "看病"]),
        ("stethoscope", ["doctor", "clinic", "checkup", "医生", "体检"]),
        ("pills", ["medicine", "pharmacy", "supplement", "vitamin", "药", "药品", "保健品"]),
        ("mouth", ["dental", "dentist", "牙科", "牙医"]),
        ("dumbbell", ["fitness", "gym", "workout", "健身"]),
        ("figure.run", ["sport", "running", "exercise", "运动", "跑步"]),
        ("gamecontroller", ["entertainment", "game", "gaming", "娱乐", "游戏"]),
        ("film", ["movie", "cinema", "film", "show", "电影", "影视", "影视演出"]),
        ("music.note", ["music", "concert", "音乐", "演唱会"]),
        ("ticket", ["ticket", "event", "门票", "演出"]),
        ("play.rectangle", ["subscription", "streaming", "netflix", "membership", "订阅", "会员"]),
        ("puzzlepiece", ["hobby", "hobbies", "toy", "爱好", "玩具"]),
        ("camera", ["photography", "camera", "摄影"]),
        ("arrow.down.app", ["app", "software", "应用", "软件"]),
        ("graduationcap", ["education", "school", "tuition", "course", "class", "training", "教育", "学费", "培训", "课程", "学习"]),
        ("book", ["book", "reading", "stationery", "书", "书籍", "阅读", "文具"]),
        ("briefcase", ["salary", "wage", "payroll", "work", "business", "job", "工资", "薪资", "工作", "办公"]),
        ("sparkles", ["bonus", "commission", "allowance", "奖金", "提成", "津贴"]),
        ("figure.2.and.child.holdinghands", ["family", "parent", "child", "children", "家庭", "家人", "孩子", "父母", "长辈"]),
        ("stroller", ["baby", "childcare", "infant", "母婴", "宝宝", "育儿"]),
        ("pawprint", ["pet", "pet food", "dog", "cat", "vet", "宠物"]),
        ("person.2", ["friend", "social", "party", "社交", "朋友"]),
        ("gift", ["gift", "present", "red packet", "ang bao", "angbao", "红包", "礼物", "礼金", "人情", "请客"]),
        ("hands.clap", ["charity", "donation", "tithe", "捐赠", "捐款", "慈善"]),
        ("umbrella", ["insurance", "premium", "保险"]),
        ("building.columns", ["tax", "government", "fine", "税", "税费", "罚款"]),
        ("percent", ["interest", "fee", "bank fee", "service charge", "利息", "手续费", "服务费"]),
        ("chart.line.uptrend.xyaxis", ["investment", "stock", "dividend", "fund", "投资", "理财", "股票", "基金", "分红"]),
        ("bitcoinsign.circle", ["crypto", "bitcoin", "加密货币"]),
        ("arrow.uturn.backward", ["refund", "cashback", "rebate", "reimbursement", "退款", "返现", "报销"]),
        ("creditcard", ["credit card", "loan", "debt", "repayment", "信用卡", "贷款", "还款"]),
        ("tray.full", ["saving", "存款", "储蓄"]),
        ("shippingbox", ["delivery", "shipping", "courier", "postage", "快递", "邮费", "运费"]),
        ("leaf", ["garden", "plant", "flower", "植物", "鲜花", "园艺"]),
        ("ellipsis.circle", ["other", "misc", "miscellaneous", "general", "其他", "其它", "杂项"]),
    ]
}

public extension Database {
    /// Categories that never got an icon of their own, with the one that fits their name.
    var categoriesToMatch: [(id: UUID, icon: String)] {
        categories.compactMap { c in
            // A subcategory starts with its parent's icon, and an imported category with a tag.
            guard c.icon == "tag" || c.parentID != nil && c.icon == category(c.parentID)?.icon,
                  let icon = CategoryIcon.match(c.name), icon != c.icon else { return nil }
            return (c.id, icon)
        }
    }

    mutating func matchCategoryIcons() {
        for match in categoriesToMatch { if let i = categories.firstIndex(where: { $0.id == match.id }) { categories[i].icon = match.icon } }
    }
}
