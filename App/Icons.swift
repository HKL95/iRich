import IRichCore
import PhotosUI
import SwiftUI

/// Draws an icon, whether it is a symbol, an emoji or the user's own picture.
struct IconImage: View {
    var icon: String

    var body: some View {
        if let name = icon.iconPhoto {
            if let image = IconPhotos.image(name) { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "photo") }
        } else if let brand = icon.iconBrand {
            BrandTile(brand: brand, size: 22)
        } else if icon.isEmojiIcon {
            Text(verbatim: icon)
        } else {
            Image(systemName: icon)
        }
    }
}

/// A name with its icon, for menus and pickers. Menus can only draw symbols, so an emoji goes in front of the name instead.
struct IconLabel: View {
    var name: String
    var icon: String

    init(_ name: String, _ icon: String) { self.name = name; self.icon = icon }

    var body: some View {
        if icon.isEmojiIcon { Text(verbatim: "\(icon) \(name)") } else if icon.iconPhoto != nil { Text(verbatim: name) } else { Label(name, systemImage: icon.iconBrand?.symbol ?? icon) }
    }
}

@MainActor
enum IconPhotos {
    private static var known: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage? {
        if let image = known[name] { return image }
        guard let image = Store.photo(name) else { return nil }
        known[name] = image
        return image
    }

    /// Cuts a picture to a small square and keeps it. Returns the icon to use.
    static func add(_ data: Data) -> String? {
        let name = UUID().uuidString + ".jpg"
        guard let jpeg = square(data), (try? jpeg.write(to: Store.photoFolder.appendingPathComponent(name))) != nil else { return nil }
        return "photo:" + name
    }

    static func square(_ data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let side: CGFloat = 192, scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { canvas in
            // Logos are often see-through, and a JPEG would turn that black.
            UIColor.white.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.jpegData(compressionQuality: 0.85)
    }
}

/// Picks an icon from the symbols, an emoji, or a photo.
struct IconGrid: View {
    @Binding var selection: String
    var color: String
    /// The account's name, to offer its bank first.
    var name = ""
    @State private var text = ""
    @State private var searching = false
    /// What the App Store answered. nil until the user asks.
    @State private var apps: [BankLogos.App]?
    @State private var photo: PhotosPickerItem?

    /// Each symbol with words that find it, by theme. Symbols this version of iOS doesn't have are left out.
    private static let themes: [(title: LocalizedStringKey, icons: [(name: String, words: String)])] = [
        ("Food and drink", [
        ("fork.knife", "food meal eat restaurant"), ("cup.and.saucer", "coffee tea cafe"), ("sun.horizon", "breakfast morning"), ("mug", "coffee tea"), ("takeoutbag.and.cup.and.straw", "fast food takeaway"),
        ("wineglass", "drink bar alcohol"), ("birthday.cake", "cake dessert party"), ("carrot", "vegetable groceries"), ("fish", "seafood"), ("cart", "groceries supermarket"),
        ("basket", "groceries market"), 
        ]),
        ("Transport", [
            ("tram", "train metro mrt transport"), ("bus", "transport"), ("car", "drive taxi"), ("bicycle", "bike cycle"), ("scooter", "bike"),
        ("fuelpump", "petrol gas fuel"), ("parkingsign", "parking"), ("ev.charger", "electric charge"), ("road.lanes", "toll highway"), 
        ]),
        ("Travel", [
            ("airplane", "flight travel"),
        ("ferry", "boat ship"), ("bed.double", "hotel sleep"), ("suitcase", "travel luggage trip"), ("map", "travel"), ("tent", "camping"), ("beach.umbrella", "holiday beach"),
        
        ]),
        ("Shopping", [
            ("bag", "shopping"), ("handbag", "shopping bag"), ("tshirt", "clothes"), ("shoe", "shoes"), ("eyeglasses", "glasses optical"), ("comb", "hair beauty"), ("scissors", "hair cut"),
        ("desktopcomputer", "computer electronics"), ("laptopcomputer", "computer electronics"), ("iphone", "phone mobile"), ("headphones", "audio music"), ("tv", "television streaming"),
        ("printer", "office"), 
        ]),
        ("Home and bills", [
            ("house", "home rent"), ("building.2", "apartment condo property"), ("key", "rent keys"), ("sofa", "furniture"), ("lamp.table", "furniture light"),
        ("washer", "laundry"), ("refrigerator", "kitchen appliance"), ("bolt", "electricity power"), ("drop", "water"), ("flame", "gas heating"), ("wifi", "internet"),
        ("simcard", "mobile plan phone"), ("phone", "call"), ("trash", "waste"), ("hammer", "repair tools"), ("wrench.and.screwdriver", "repair service"), ("paintbrush", "art renovation"),
        
        ]),
        ("Health and sport", [
            ("cross.case", "medical doctor health"), ("pills", "medicine pharmacy"), ("stethoscope", "doctor clinic"), ("syringe", "vaccine"), ("mouth", "dentist teeth"),
        ("dumbbell", "gym fitness"), ("figure.run", "sport running"), ("figure.pool.swim", "swimming sport"), ("sportscourt", "sport"), ("heart", "health love"),
        
        ]),
        ("Fun", [
            ("gamecontroller", "games"), ("film", "movies cinema"), ("music.note", "music concert"), ("ticket", "event show"), ("theatermasks", "theatre show"), ("camera", "photo"),
        ("party.popper", "party celebration"), ("play.rectangle", "streaming video subscription"), ("arrow.triangle.2.circlepath", "subscription repeat"), ("icloud", "cloud subscription"),
        
        ]),
        ("Learning and work", [
            ("book", "reading education"), ("books.vertical", "library education"), ("book.closed", "ledger"), ("graduationcap", "school education"), ("pencil", "stationery school"),
        ("backpack", "school"), ("newspaper", "news"), ("briefcase", "work salary job"), ("building", "office work"), ("envelope", "mail post"), ("shippingbox", "delivery parcel"), ("arrow.down.app", "app software download"),
        
        ]),
        ("Money", [
            ("doc.text", "document bill tax"), ("percent", "interest fee discount"), ("banknote", "cash money"), ("creditcard", "card"), ("arrow.uturn.backward", "refund cashback"), ("wallet.bifold", "wallet"), ("building.columns", "bank tax"),
        ("chart.line.uptrend.xyaxis", "investment stocks"), ("chart.pie", "fund investment"), ("bitcoinsign.circle", "crypto"), ("dollarsign.circle", "money"), ("tray.full", "savings"),
        ("lock.shield", "insurance security"), ("umbrella", "insurance"), 
        ]),
        ("People and life", [
            ("giftcard", "voucher"), ("gift", "present"), ("sparkles", "bonus"), ("star", "favourite"), ("trophy", "prize award"),
        ("figure.2.and.child.holdinghands", "family children"), ("stroller", "baby"), ("figure.child", "kids child"), ("person", "me"), ("person.2", "friends"), ("person.3", "team group"),
        ("hands.clap", "charity donation"), ("pawprint", "pet dog cat"), ("leaf", "plant garden"), ("tree", "nature garden"), 
        ]),
        ("Everything else", [
            ("sun.max", "summer weather"), ("moon", "night"),
        ("globe", "world overseas"), ("flag", "goal country"), ("location", "place"), ("clock", "time"), ("calendar", "date"), ("tag", "label"), ("cube", "thing"), ("puzzlepiece", "hobby toy"),
        ("square.grid.2x2", "other"), ("ellipsis.circle", "other more"),
        ]),
    ].map { theme in (title: theme.0, icons: theme.1.filter { UIImage(systemName: $0.0) != nil }.map { (name: $0.0, words: $0.1) }) }

    /// The bank in the account's name, or those the search finds.
    private var brands: [Brand] {
        let word = text.trimmingCharacters(in: .whitespaces).lowercased()
        if word.isEmpty { return [Brand.match(name)].compactMap { $0 } }
        return word.count < 2 ? [] : Array(Brand.all.filter { $0.isNamed(word) }.prefix(12))
    }

    private func searchApps() {
        let words = text.trimmingCharacters(in: .whitespaces)
        searching = true
        Task { apps = await BankLogos.search(words); searching = false }
    }

    /// The themes, with only the icons the search finds.
    private var shown: [(title: LocalizedStringKey, icons: [String])] {
        let word = text.trimmingCharacters(in: .whitespaces).lowercased()
        return Self.themes.map { theme in
            (title: theme.title, icons: theme.icons.filter { word.isEmpty || $0.name.contains(word) || $0.words.contains(word) }.map(\.name))
        }.filter { !$0.icons.isEmpty }
    }

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(icon: selection, color: color, size: 42)
            TextField("Search, or type an emoji", text: $text)
                .onChange(of: text) { _, new in
                    apps = nil
                    guard let emoji = new.first(where: { $0.unicodeScalars.first.map { $0.properties.isEmoji && !$0.isASCII } ?? false }) else { return }
                    selection = String(emoji)
                    text = ""
                }
            PhotosPicker(selection: $photo, matching: .images) { Label("Use a photo", systemImage: "photo") }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { if let data = try? await item.loadTransferable(type: Data.self), let icon = IconPhotos.add(data) { selection = icon } }
        }
        let word = text.trimmingCharacters(in: .whitespaces)
        if word.count > 1 {
            Button(action: searchApps) {
                HStack { Label("Find a logo for “\(word)” in the App Store", systemImage: "magnifyingglass"); if searching { Spacer(); ProgressView() } }
            }
            .disabled(searching)
        }
        if let apps {
            if apps.isEmpty { Text("No app found. You can use a photo instead.").font(.footnote).foregroundStyle(.secondary) } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(apps) { app in
                            Button { Task { if let icon = await BankLogos.keep(app) { selection = icon } } } label: {
                                VStack(spacing: 4) {
                                    AsyncImage(url: app.icon) { $0.resizable().scaledToFill() } placeholder: { Color(.tertiarySystemFill) }
                                        .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                                    Text(verbatim: app.name).font(.caption2).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .frame(width: 72)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        VStack(alignment: .leading, spacing: 14) {
            if !brands.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
                    ForEach(brands) { brand in
                        Button { selection = brand.icon } label: {
                            BrandTile(brand: brand, size: 42)
                                .overlay { if selection == brand.icon { RoundedRectangle(cornerRadius: 14).stroke(Color.primary, lineWidth: 2).padding(-3) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(brand.name)
                    }
                }
            }
            let shown = self.shown
            ForEach(shown.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 8) {
                    Text(shown[i].title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
                        ForEach(shown[i].icons, id: \.self) { symbol($0) }
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .task(id: selection + name) {
            // Not for every bank a search passes by, only for the one in the name or the one chosen.
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { await Logos.shared.want([Brand.match(name), selection.iconBrand].compactMap { $0 }) }
        }
    }

    private func symbol(_ icon: String) -> some View {
        Button { selection = icon } label: {
            Image(systemName: icon)
                .symbolVariant(.fill)
                .frame(width: 42, height: 42)
                .foregroundStyle(selection == icon ? Color.white : Color.named(color))
                .background(selection == icon ? Color.named(color) : Color.named(color).opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.replacingOccurrences(of: ".", with: " "))
    }
}
