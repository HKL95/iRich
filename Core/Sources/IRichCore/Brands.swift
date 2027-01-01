import Foundation

/// A bank, broker or wallet that iRich knows by name. It is drawn as its short name on a plain tile.
/// No company's logo ships with the app: `BankLogos` reads those from the company's own site or its app in the App Store, and the user can turn that off.
public struct Brand: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case bank, broker, wallet, card, prepaid, pension, studentLoan, phone }

    public let id: String
    /// Shown on the tile.
    public let short: String
    public let name: String
    public let kind: Kind
    /// The tile, as 0xRRGGBB.
    public let color: UInt32
    /// Where its own site is. Empty when it has none that suits.
    public let site: String
    /// Words that name it. One that starts with ^ has to begin the account's name.
    let words: [String]

    /// The icon to store on an account.
    public var icon: String { "brand:\(id)" }
    /// A system symbol for places that can't draw the tile, such as menus.
    public var symbol: String {
        switch kind {
        case .bank, .pension, .studentLoan: "building.columns"
        case .broker: "chart.line.uptrend.xyaxis"
        case .wallet: "wallet.bifold"
        case .card, .prepaid: "creditcard"
        case .phone: "simcard"
        }
    }
    /// For the icon search.
    public func isNamed(_ text: String) -> Bool { name.lowercased().contains(text) || words.contains { $0.contains(text) } }
    /// Black or white, whichever reads better on the tile.
    public var isLight: Bool {
        let (r, g, b) = (Double(color >> 16 & 255), Double(color >> 8 & 255), Double(color & 255))
        return (0.299 * r + 0.587 * g + 0.114 * b) > 165
    }
    /// The closest of the app's own colours, for tints and charts.
    public var nearestColor: String {
        let (r, g, b) = (Double(color >> 16 & 255) / 255, Double(color >> 8 & 255) / 255, Double(color & 255) / 255)
        let high = max(r, g, b), spread = high - min(r, g, b)
        guard spread > 0.12 else { return "gray" }
        var hue = high == r ? (g - b) / spread : high == g ? 2 + (b - r) / spread : 4 + (r - g) / spread
        hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        switch hue {
        case ..<14, 346...: return "red"
        case ..<42: return "orange"
        case ..<70: return "yellow"
        case ..<155: return "green"
        case ..<185: return "teal"
        case ..<200: return "cyan"
        case ..<232: return "blue"
        case ..<256: return "indigo"
        case ..<300: return "purple"
        default: return "pink"
        }
    }

    private init(_ id: String, _ short: String, _ name: String, _ kind: Kind, _ color: UInt32, _ site: String, _ words: [String]) {
        self.id = id; self.short = short; self.name = name; self.kind = kind; self.color = color; self.site = site; self.words = words
    }

    public static func find(_ id: String) -> Brand? { byID[id] }

    /// The brand an account's name mentions. The longest match wins, so "Trust Bank" is not taken for another bank.
    public static func match(_ name: String) -> Brand? {
        let text = plain(name)
        var best: (brand: Brand, length: Int)?
        for brand in all {
            for word in brand.words {
                let found: Bool
                if word.hasPrefix("^") { found = text.hasPrefix(" \(word.dropFirst()) ") && !text.contains(" trust fund ") }
                // Chinese names have no spaces between words.
                else if word.unicodeScalars.contains(where: { $0.value > 0x2E80 }) { found = text.contains(word) }
                else { found = text.contains(" \(word) ") }
                if found, word.count > best?.length ?? 0 { best = (brand, word.count) }
            }
        }
        return best?.brand
    }

    /// Lower case words with one space around each, so whole words can be looked for.
    static func plain(_ name: String) -> String {
        " " + name.lowercased().replacingOccurrences(of: "'", with: "").split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static let all: [Brand] = [
        // Singapore
        Brand("dbs", "DBS", "DBS", .bank, 0xE2231A, "www.dbs.com.sg", ["dbs", "星展"]),
        Brand("posb", "POSB", "POSB", .bank, 0x0B4EA2, "www.posb.com.sg", ["posb"]),
        Brand("ocbc", "OCBC", "OCBC", .bank, 0xE1261C, "www.ocbc.com", ["ocbc", "华侨银行"]),
        Brand("uob", "UOB", "UOB", .bank, 0x0B3B8C, "www.uob.com.sg", ["uob", "大华银行"]),
        Brand("trust", "trust", "Trust Bank", .bank, 0x4B2BD6, "trustbank.sg", ["trust bank", "^trust"]),
        Brand("gxs", "GXS", "GXS Bank", .bank, 0x5B2EDB, "www.gxs.com.sg", ["gxs"]),
        Brand("mari", "Mari", "MariBank", .bank, 0xF2600C, "www.maribank.sg", ["maribank", "mari bank", "mari"]),
        Brand("sc", "SC", "Standard Chartered", .bank, 0x0473EA, "www.sc.com", ["standard chartered", "stanchart", "渣打"]),
        Brand("hsbc", "HSBC", "HSBC", .bank, 0xDB0011, "www.hsbc.com", ["hsbc", "汇丰", "滙豐"]),
        Brand("citi", "citi", "Citibank", .bank, 0x255BE3, "www.citi.com", ["citibank", "citi", "花旗"]),
        // India
        Brand("icici", "ICICI", "ICICI Bank", .bank, 0xB02A30, "www.icicibank.com", ["icici"]),
        Brand("hdfc", "HDFC", "HDFC Bank", .bank, 0x004B8D, "www.hdfcbank.com", ["hdfc"]),
        Brand("sbi", "SBI", "State Bank of India", .bank, 0x22409A, "sbi.co.in", ["sbi", "state bank of india"]),
        Brand("axis", "AXIS", "Axis Bank", .bank, 0x97144D, "www.axisbank.com", ["axis bank"]),
        Brand("kotak", "KOTAK", "Kotak Mahindra Bank", .bank, 0xED1C24, "www.kotak.com", ["kotak"]),
        // Malaysia
        Brand("maybank", "MBB", "Maybank", .bank, 0xFFC83D, "www.maybank2u.com.my", ["maybank", "maybank2u", "mae"]),
        Brand("cimb", "CIMB", "CIMB", .bank, 0xB8131A, "www.cimb.com", ["cimb"]),
        Brand("publicbank", "PBB", "Public Bank", .bank, 0xC8102E, "www.publicbankgroup.com", ["public bank", "pbe"]),
        Brand("rhb", "RHB", "RHB", .bank, 0x0067B1, "www.rhbgroup.com", ["rhb"]),
        Brand("hongleong", "HLB", "Hong Leong Bank", .bank, 0x00338D, "www.hlb.com.my", ["hong leong", "hlb"]),
        Brand("ambank", "Am", "AmBank", .bank, 0xED1C24, "www.ambank.com.my", ["ambank"]),
        Brand("bankislam", "BI", "Bank Islam", .bank, 0xB5103C, "www.bankislam.com", ["bank islam"]),
        Brand("bsn", "BSN", "BSN", .bank, 0x0096A9, "www.bsn.com.my", ["bsn"]),
        Brand("gxbank", "GX", "GXBank", .bank, 0x7B2FF2, "gxbank.my", ["gxbank", "gx bank"]),
        Brand("tng", "TNG", "Touch 'n Go", .wallet, 0x005ABB, "www.touchngo.com.my", ["tng", "touch n go", "touchngo"]),
        Brand("boost", "Boost", "Boost", .wallet, 0xE8112D, "myboost.co", ["boost"]),
        // Wallets
        Brand("wise", "wise", "Wise", .wallet, 0x9FE870, "wise.com", ["wise", "transferwise"]),
        Brand("revolut", "R", "Revolut", .wallet, 0x191C1F, "www.revolut.com", ["revolut"]),
        Brand("youtrip", "You", "YouTrip", .wallet, 0x5C2D91, "www.you.co", ["youtrip"]),
        Brand("grab", "Grab", "Grab", .wallet, 0x00A83E, "www.grab.com", ["grab", "grabpay"]),
        Brand("shopeepay", "S Pay", "ShopeePay", .wallet, 0xEE4D2D, "shopeepay.com", ["shopeepay", "shopee pay", "spaylater"]),
        Brand("paypal", "PP", "PayPal", .wallet, 0x003087, "www.paypal.com", ["paypal"]),
        Brand("alipay", "支", "Alipay", .wallet, 0x1677FF, "www.alipay.com", ["alipay", "alipayhk", "支付宝", "支付寶", "余额宝"]),
        Brand("wechat", "微", "WeChat Pay", .wallet, 0x07A650, "pay.weixin.qq.com", ["wechat", "wechat pay", "weixin", "微信", "零钱通"]),
        Brand("paypay", "PayPay", "PayPay", .wallet, 0xFF0033, "paypay.ne.jp", ["paypay"]),
        Brand("gopay", "GoPay", "GoPay", .wallet, 0x00AED6, "gopay.co.id", ["gopay"]),
        Brand("ovo", "OVO", "OVO", .wallet, 0x4C2A86, "www.ovo.id", ["ovo"]),
        Brand("bigpay", "Big", "BigPay", .wallet, 0x00A6CE, "www.bigpayme.com", ["bigpay"]),
        Brand("cashapp", "$", "Cash App", .wallet, 0x00B140, "cash.app", ["cash app", "cashapp"]),
        Brand("venmo", "V", "Venmo", .wallet, 0x008CFF, "venmo.com", ["venmo"]),
        Brand("gcash", "G", "GCash", .wallet, 0x0B5CFF, "www.gcash.com", ["gcash"]),
        Brand("maya", "maya", "Maya", .wallet, 0x00B464, "www.maya.ph", ["paymaya", "maya wallet", "maya bank"]),
        Brand("truemoney", "TM", "TrueMoney", .wallet, 0xF47B20, "www.truemoney.com", ["truemoney", "true money"]),
        Brand("kakaopay", "Pay", "KakaoPay", .wallet, 0xFFEB00, "www.kakaopay.com", ["kakaopay", "kakao pay", "카카오페이"]),
        Brand("momo", "MoMo", "MoMo", .wallet, 0xA50064, "www.momo.vn", ["momo"]),
        Brand("zalopay", "Zalo", "Zalopay", .wallet, 0x0068FF, "zalopay.vn", ["zalopay", "zalo pay"]),
        Brand("instarem", "In", "Instarem", .wallet, 0x7B2CBF, "www.instarem.com", ["instarem", "amaze"]),
        Brand("shopback", "SB", "ShopBack", .wallet, 0xF5333F, "www.shopback.sg", ["shopback"]),
        Brand("atome", "A", "Atome", .wallet, 0xF0FF5F, "www.atome.sg", ["atome"]),
        Brand("setel", "setel", "Setel", .wallet, 0x00B2A9, "www.setel.com", ["setel"]),
        Brand("googlewallet", "G", "Google Wallet", .wallet, 0x4285F4, "wallet.google", ["google wallet", "google pay", "gpay"]),
        Brand("payme", "PayMe", "PayMe", .wallet, 0xDB0011, "payme.hsbc.com.hk", ["payme"]),
        Brand("paytm", "Paytm", "Paytm", .wallet, 0x00296B, "paytm.com", ["paytm"]),
        Brand("phonepe", "Pe", "PhonePe", .wallet, 0x5F259F, "www.phonepe.com", ["phonepe"]),
        Brand("aeonbank", "AEON", "AEON Bank", .bank, 0xB4007C, "www.aeonbank.com.my", ["aeon bank", "aeon"]),
        Brand("rytbank", "Ryt", "Ryt Bank", .bank, 0x1B1BFF, "www.rytbank.my", ["ryt bank", "ryt"]),
        Brand("gotyme", "Go", "GoTyme Bank", .bank, 0x00C4D8, "www.gotyme.com.ph", ["gotyme"]),
        Brand("cryptocom", "CRO", "Crypto.com", .broker, 0x03316C, "crypto.com", ["crypto com"]),
        // Prepaid
        Brand("ezlink", "EZ", "EZ-Link", .prepaid, 0x0072BC, "www.ezlink.com.sg", ["ez link", "ezlink", "simplygo"]),
        Brand("octopus", "8", "Octopus", .prepaid, 0xF08300, "www.octopus.com.hk", ["octopus", "八达通", "八達通"]),
        Brand("suica", "Suica", "Suica", .prepaid, 0x1DA838, "", ["suica", "pasmo", "icoca"]),
        // Brokers
        Brand("moomoo", "moo", "Moomoo", .broker, 0xFF6A00, "www.moomoo.com", ["moomoo", "futu", "富途"]),
        Brand("tiger", "Tiger", "Tiger Brokers", .broker, 0xFFCC00, "www.tigerbrokers.com.sg", ["tiger brokers", "tiger", "老虎证券"]),
        Brand("ibkr", "IBKR", "Interactive Brokers", .broker, 0xC8102E, "www.interactivebrokers.com", ["interactive brokers", "ibkr"]),
        Brand("webull", "We", "Webull", .broker, 0x0C5CE6, "www.webull.com", ["webull"]),
        Brand("syfe", "Syfe", "Syfe", .broker, 0x1B2B65, "www.syfe.com", ["syfe"]),
        Brand("endowus", "En", "Endowus", .broker, 0x16325C, "endowus.com", ["endowus"]),
        Brand("stashaway", "SA", "StashAway", .broker, 0x122B4A, "www.stashaway.sg", ["stashaway"]),
        Brand("rakutensec", "R", "Rakuten Trade", .broker, 0xBF0000, "www.rakutentrade.my", ["rakuten trade", "rakuten securities", "ispeed", "楽天証券"]),
        Brand("longbridge", "LB", "Longbridge", .broker, 0x00A89D, "longbridge.com", ["longbridge", "long bridge"]),
        Brand("robinhood", "RH", "Robinhood", .broker, 0x00A806, "robinhood.com", ["robinhood"]),
        Brand("schwab", "CS", "Charles Schwab", .broker, 0x00A0DF, "www.schwab.com", ["schwab"]),
        Brand("fidelity", "F", "Fidelity", .broker, 0x2F7D32, "www.fidelity.com", ["fidelity"]),
        Brand("vanguard", "V", "Vanguard", .broker, 0x96151D, "investor.vanguard.com", ["vanguard"]),
        Brand("etoro", "eToro", "eToro", .broker, 0x12A32A, "www.etoro.com", ["etoro"]),
        Brand("coinbase", "C", "Coinbase", .broker, 0x0052FF, "www.coinbase.com", ["coinbase"]),
        Brand("binance", "BNB", "Binance", .broker, 0xF3BA2F, "www.binance.com", ["binance"]),
        Brand("versa", "Versa", "Versa", .broker, 0x1A9E6B, "versa.com.my", ["versa"]),
        // Pensions and public schemes
        Brand("cpf", "CPF", "CPF", .pension, 0x00806A, "www.cpf.gov.sg", ["cpf", "公积金"]),
        Brand("epf", "EPF", "EPF / KWSP", .pension, 0x1C3F94, "www.kwsp.gov.my", ["epf", "kwsp"]),
        Brand("mpf", "MPF", "MPF", .pension, 0x0F6AB4, "", ["mpf", "强积金"]),
        Brand("ptptn", "PTPTN", "PTPTN", .studentLoan, 0x1F4E9E, "www.ptptn.gov.my", ["ptptn"]),
        // Phone companies that people keep a bill for
        Brand("singtel", "Singtel", "Singtel", .phone, 0xE60000, "www.singtel.com", ["singtel"]),
        Brand("starhub", "StarHub", "StarHub", .phone, 0x4AA526, "www.starhub.com", ["starhub"]),
        Brand("maxis", "Maxis", "Maxis", .phone, 0x2E9E3F, "www.maxis.com.my", ["maxis", "hotlink"]),
        // Cards
        Brand("amex", "AMEX", "American Express", .card, 0x016FD0, "www.americanexpress.com", ["amex", "american express", "运通"]),
        // China and Hong Kong
        Brand("icbc", "工", "ICBC", .bank, 0xC7000B, "www.icbc.com.cn", ["icbc", "工商银行", "工行"]),
        Brand("ccb", "建", "China Construction Bank", .bank, 0x0066B3, "www.ccb.com", ["ccb", "建设银行", "建行"]),
        Brand("boc", "中", "Bank of China", .bank, 0xB31F24, "www.boc.cn", ["boc", "bank of china", "中国银行", "中行"]),
        Brand("abc", "农", "Agricultural Bank of China", .bank, 0x00907B, "www.abchina.com", ["农业银行", "农行"]),
        Brand("cmb", "招", "China Merchants Bank", .bank, 0xC8152D, "www.cmbchina.com", ["cmb", "招商银行", "招行", "招商"]),
        Brand("bocom", "交", "Bank of Communications", .bank, 0x1D2D6B, "www.bankcomm.com", ["交通银行", "交行"]),
        Brand("hangseng", "恒", "Hang Seng Bank", .bank, 0x00854A, "www.hangseng.com", ["hang seng", "恒生"]),
        Brand("mox", "mox", "Mox", .bank, 0x1A1A2E, "mox.com", ["mox"]),
        Brand("za", "ZA", "ZA Bank", .bank, 0x00A88F, "bank.za.group", ["za bank"]),
        // Japan
        Brand("mufg", "MUFG", "MUFG", .bank, 0xD7000F, "www.bk.mufg.jp", ["mufg", "三菱ufj"]),
        Brand("smbc", "SMBC", "SMBC", .bank, 0x00693E, "www.smbc.co.jp", ["smbc", "三井住友"]),
        Brand("mizuho", "Mizuho", "Mizuho", .bank, 0x0B2A8C, "www.mizuhobank.co.jp", ["mizuho", "みずほ"]),
        Brand("rakutenbank", "R", "Rakuten Bank", .bank, 0xBF0000, "www.rakuten-bank.co.jp", ["rakuten bank", "楽天銀行"]),
        Brand("jpbank", "JP", "Japan Post Bank", .bank, 0x00873C, "www.jp-bank.japanpost.jp", ["japan post bank", "yucho", "ゆうちょ"]),
        // Indonesia and Thailand
        Brand("bca", "BCA", "BCA", .bank, 0x0060AF, "www.bca.co.id", ["bca"]),
        Brand("mandiri", "MDR", "Mandiri", .bank, 0x003D79, "www.bankmandiri.co.id", ["mandiri"]),
        Brand("bri", "BRI", "BRI", .bank, 0x00529C, "bri.co.id", ["bri"]),
        Brand("bni", "BNI", "BNI", .bank, 0xE55300, "www.bni.co.id", ["bni"]),
        Brand("jago", "Jago", "Bank Jago", .bank, 0xF5A623, "www.jago.com", ["jago"]),
        Brand("kasikorn", "K", "KBank", .bank, 0x138F2D, "www.kasikornbank.com", ["kbank", "kasikorn"]),
        Brand("scb", "SCB", "SCB", .bank, 0x4E2A84, "www.scb.co.th", ["scb", "siam commercial"]),
        Brand("bangkokbank", "BBL", "Bangkok Bank", .bank, 0x1E4598, "www.bangkokbank.com", ["bangkok bank"]),
        // United Kingdom, Europe, Australia, United States
        Brand("barclays", "B", "Barclays", .bank, 0x00AEEF, "www.barclays.co.uk", ["barclays"]),
        Brand("lloyds", "LL", "Lloyds", .bank, 0x006A4D, "www.lloydsbank.com", ["lloyds"]),
        Brand("natwest", "NW", "NatWest", .bank, 0x42145F, "www.natwest.com", ["natwest"]),
        Brand("monzo", "monzo", "Monzo", .bank, 0xFF4F40, "monzo.com", ["monzo"]),
        Brand("starling", "St", "Starling", .bank, 0x6935D3, "www.starlingbank.com", ["starling"]),
        Brand("n26", "N26", "N26", .bank, 0x36A18B, "n26.com", ["n26"]),
        Brand("commbank", "CBA", "CommBank", .bank, 0xFFCC00, "www.commbank.com.au", ["commbank", "commonwealth bank"]),
        Brand("anz", "ANZ", "ANZ", .bank, 0x007DBA, "www.anz.com.au", ["anz"]),
        Brand("nab", "NAB", "NAB", .bank, 0xC20000, "www.nab.com.au", ["nab"]),
        Brand("westpac", "W", "Westpac", .bank, 0xDA1710, "www.westpac.com.au", ["westpac"]),
        Brand("chase", "Chase", "Chase", .bank, 0x117ACA, "www.chase.com", ["chase"]),
        Brand("bofa", "BofA", "Bank of America", .bank, 0xE31837, "www.bankofamerica.com", ["bank of america", "bofa"]),
        Brand("wellsfargo", "WF", "Wells Fargo", .bank, 0xD71E28, "www.wellsfargo.com", ["wells fargo"]),
        Brand("capitalone", "C1", "Capital One", .bank, 0x004977, "www.capitalone.com", ["capital one"]),
        Brand("ally", "ally", "Ally", .bank, 0x650360, "www.ally.com", ["ally"]),
        Brand("discover", "D", "Discover", .card, 0xF26A21, "www.discover.com", ["discover"]),
    ]
}

public extension String {
    /// The bank an icon stands for, when it is one of those iRich draws.
    var iconBrand: Brand? { hasPrefix("brand:") ? Brand.find(String(dropFirst(6))) : nil }
    /// Whether the icon is the name of a system symbol, and not an emoji, a photo or a bank.
    var isSymbolIcon: Bool { !isEmojiIcon && iconPhoto == nil && !hasPrefix("brand:") }
}

/// Finds the picture a site offers for home screens.
public enum SiteIcon {
    /// Links to a site's icons, the most useful first. `page` is where the HTML came from.
    public static func links(in html: String, page: URL) -> [URL] {
        var found: [(url: URL, size: Int)] = []
        for tag in html.matches(of: #/<link\b[^>]*>/#.ignoresCase()).map({ String($0.output) }) {
            let rel = attribute("rel", tag).lowercased(), type = attribute("type", tag).lowercased(), href = attribute("href", tag).replacingOccurrences(of: "&amp;", with: "&")
            guard rel.contains("icon"), !rel.contains("mask"), !type.contains("svg"), !href.lowercased().contains(".svg"), !href.hasPrefix("data:"),
                  let url = URL(string: href, relativeTo: page)?.absoluteURL, url.scheme == "https" else { continue }
            let stated = Int(attribute("sizes", tag).lowercased().split(separator: "x").first ?? "")
            found.append((url, stated ?? (rel.contains("apple-touch") ? 180 : 32)))
        }
        // The usual place, for sites that don't mention it.
        if let usual = URL(string: "/apple-touch-icon.png", relativeTo: page)?.absoluteURL, !found.contains(where: { $0.url == usual }) { found.append((usual, 100)) }
        return found.enumerated().sorted { ($1.element.size, $0.offset) < ($0.element.size, $1.offset) }.map(\.element.url)
    }

    /// The App Store search that finds a bank's own app, for banks whose site offers no picture large enough.
    public static func appSearch(_ brand: Brand) -> URL? {
        let endings = [".sg": "sg", ".my": "my", ".id": "id", ".jp": "jp", ".cn": "cn", ".hk": "hk", ".th": "th", ".uk": "gb", ".au": "au", ".ph": "ph", ".vn": "vn"]
        let known = ["ocbc": "sg", "sc": "sg", "singtel": "sg", "starhub": "sg", "youtrip": "sg", "cimb": "my", "bankislam": "my", "boost": "my", "publicbank": "my", "rhb": "my", "kasikorn": "th", "bangkokbank": "th", "jago": "id", "gcash": "ph", "truemoney": "th", "kakaopay": "kr", "instarem": "sg", "setel": "my", "paytm": "in", "phonepe": "in"]
        let store = known[brand.id] ?? endings.first { brand.site.hasSuffix($0.key) }?.value ?? "us"
        return appSearch(brand.name, in: store)
    }

    /// The App Store search for any words, in the store of a country such as "sg".
    public static func appSearch(_ words: String, in store: String) -> URL? {
        var url = URLComponents(string: "https://itunes.apple.com/search")
        url?.queryItems = [URLQueryItem(name: "term", value: words), URLQueryItem(name: "entity", value: "software"), URLQueryItem(name: "country", value: store), URLQueryItem(name: "limit", value: "10")]
        return url?.url
    }

    /// Every app in the answer that has a picture, for the user to choose from.
    public static func apps(in answer: Data) -> [(name: String, icon: URL)] {
        struct Answer: Decodable { struct App: Decodable { var trackName: String?; var artworkUrl512: String? }; var results: [App] }
        return ((try? JSONDecoder().decode(Answer.self, from: answer))?.results ?? []).compactMap { app in
            guard let name = app.trackName, let icon = app.artworkUrl512.flatMap(URL.init), icon.scheme == "https" else { return nil }
            return (name, icon)
        }
    }

    /// The icon of the first app in the answer that carries the bank's name, or was made by it.
    public static func appIcon(in answer: Data, for brand: Brand) -> URL? {
        struct Answer: Decodable { struct App: Decodable { var trackName: String?; var sellerName: String?; var artworkUrl512: String? }; var results: [App] }
        let apps = (try? JSONDecoder().decode(Answer.self, from: answer))?.results ?? []
        func named(_ text: String?) -> Bool { text.flatMap(Brand.match)?.id == brand.id }
        let app = apps.first { named($0.trackName) && named($0.sellerName) } ?? apps.first { named($0.trackName) } ?? apps.first { named($0.sellerName) }
        return app?.artworkUrl512.flatMap(URL.init).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    private static func attribute(_ name: String, _ tag: String) -> String {
        guard let regex = try? Regex("\\s\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))").ignoresCase(), let match = tag.firstMatch(of: regex) else { return "" }
        return (1...3).lazy.compactMap { match.output[$0].substring }.first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    }
}
