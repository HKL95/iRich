import Foundation

// Popular listings a user can add to an investment account in one tap. Each symbol is a Yahoo Finance ticker, checked to resolve.

public struct Listing: Identifiable, Hashable, Sendable {
    public var symbol: String
    public var name: String
    public var market: String
    public var id: String { symbol }

    public init(symbol: String, name: String, market: String) {
        self.symbol = symbol; self.name = name; self.market = market
    }
}

public enum Listings {
    public static let popular: [Listing] = [
        Listing(symbol: "D05.SI", name: "DBS Group", market: "Singapore"),
        Listing(symbol: "O39.SI", name: "OCBC", market: "Singapore"),
        Listing(symbol: "U11.SI", name: "UOB", market: "Singapore"),
        Listing(symbol: "Z74.SI", name: "Singtel", market: "Singapore"),
        Listing(symbol: "C38U.SI", name: "CapitaLand Integrated Commercial Trust", market: "Singapore"),
        Listing(symbol: "S68.SI", name: "Singapore Exchange", market: "Singapore"),
        Listing(symbol: "ES3.SI", name: "SPDR STI ETF", market: "Singapore"),
        Listing(symbol: "G3B.SI", name: "Amova STI ETF", market: "Singapore"),
        Listing(symbol: "7203.T", name: "Toyota Motor", market: "Japan"),
        Listing(symbol: "6758.T", name: "Sony Group", market: "Japan"),
        Listing(symbol: "9984.T", name: "SoftBank Group", market: "Japan"),
        Listing(symbol: "8306.T", name: "Mitsubishi UFJ Financial", market: "Japan"),
        Listing(symbol: "6861.T", name: "Keyence", market: "Japan"),
        Listing(symbol: "9433.T", name: "KDDI", market: "Japan"),
        Listing(symbol: "1306.T", name: "TOPIX ETF (Nomura)", market: "Japan"),
        Listing(symbol: "1321.T", name: "Nikkei 225 ETF (Nomura)", market: "Japan"),
        Listing(symbol: "1155.KL", name: "Maybank", market: "Malaysia"),
        Listing(symbol: "1295.KL", name: "Public Bank", market: "Malaysia"),
        Listing(symbol: "1023.KL", name: "CIMB Group", market: "Malaysia"),
        Listing(symbol: "5225.KL", name: "IHH Healthcare", market: "Malaysia"),
        Listing(symbol: "4863.KL", name: "Telekom Malaysia", market: "Malaysia"),
        Listing(symbol: "5347.KL", name: "Tenaga Nasional", market: "Malaysia"),
        Listing(symbol: "0700.HK", name: "Tencent", market: "Hong Kong"),
        Listing(symbol: "9988.HK", name: "Alibaba", market: "Hong Kong"),
        Listing(symbol: "SPY", name: "SPDR S&P 500 ETF", market: "United States"),
        Listing(symbol: "VOO", name: "Vanguard S&P 500 ETF", market: "United States"),
        Listing(symbol: "QQQ", name: "Invesco QQQ (Nasdaq 100)", market: "United States"),
        Listing(symbol: "VTI", name: "Vanguard Total Stock Market ETF", market: "United States"),
        Listing(symbol: "AAPL", name: "Apple", market: "United States"),
        Listing(symbol: "MSFT", name: "Microsoft", market: "United States"),
        Listing(symbol: "NVDA", name: "NVIDIA", market: "United States"),
        Listing(symbol: "TSLA", name: "Tesla", market: "United States"),
        Listing(symbol: "VWRA.L", name: "Vanguard FTSE All-World ETF", market: "Global ETFs"),
        Listing(symbol: "IWDA.AS", name: "iShares Core MSCI World ETF", market: "Global ETFs"),
    ]

    /// Markets in the order they first appear.
    public static var markets: [String] {
        var seen = Set<String>()
        return popular.map(\.market).filter { seen.insert($0).inserted }
    }

    public static func listings(in market: String) -> [Listing] {
        popular.filter { $0.market == market }
    }
}
