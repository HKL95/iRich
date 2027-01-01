import Foundation

/// Changes to many categories at once, or to their order.
public extension Database {
    /// How many records are filed under any of these categories.
    func records(inCategories ids: Set<UUID>) -> Int { transactions.filter { $0.categoryID.map(ids.contains) ?? false }.count }

    /// Deletes several categories. Records of a subcategory move to its main category if that one stays,
    /// and the others are left without one. Subcategories that weren't chosen become main categories.
    mutating func removeCategories(_ ids: Set<UUID>) {
        let chosen = categories.filter { ids.contains($0.id) }.sorted { $0.order < $1.order }
        for c in chosen {
            guard let parent = c.parentID else { continue }
            mergeCategory(c.id, into: ids.contains(parent) || category(parent) == nil ? nil : parent)
        }
        for c in chosen where c.parentID == nil {
            let left = categories.filter { $0.parentID == c.id }.sorted { $0.order < $1.order }.map(\.id)
            var next = nextOrder(under: nil, c.kind)
            mergeCategory(c.id, into: nil)
            for id in left {
                if let i = categories.firstIndex(where: { $0.id == id }) { categories[i].order = next; next += 1 }
            }
        }
    }

    /// Deletes a category and files its records under another one. Its subcategories go with it,
    /// their records moving too, or become main categories.
    mutating func deleteCategory(_ id: UUID, movingRecordsTo target: UUID?, keepingSubcategories: Bool = false) {
        guard let c = category(id), id != target else { return }
        let inside = categories.filter { $0.parentID == id }.sorted { $0.order < $1.order }.map(\.id)
        if keepingSubcategories {
            var next = nextOrder(under: nil, c.kind)
            for child in inside {
                if let i = categories.firstIndex(where: { $0.id == child }) { (categories[i].parentID, categories[i].order) = (nil, next); next += 1 }
            }
        } else {
            guard !(target.map(inside.contains) ?? false) else { return }
            for child in inside { mergeCategory(child, into: target) }
        }
        mergeCategory(id, into: target)
    }

    /// Puts categories inside a main category, or with nil makes them main categories.
    /// Only one level is allowed, so the subcategories of a moved main category go along.
    mutating func moveCategories(_ ids: Set<UUID>, under parent: UUID?) {
        var kind: CategoryKind?
        if let parent {
            guard let p = category(parent), p.parentID == nil, !ids.contains(parent) else { return }
            kind = p.kind
        }
        // One whose main category is moving too just follows it.
        let chosen = categories.filter { c in
            ids.contains(c.id) && !(c.parentID.map(ids.contains) ?? false) && (kind == nil || c.kind == kind) && c.parentID != parent
        }.sorted { ($0.parentID == nil ? 0 : 1, $0.order) < ($1.parentID == nil ? 0 : 1, $1.order) }
        var moving: [Category] = []
        for c in chosen {
            moving.append(c)
            if parent != nil { moving += categories.filter { $0.parentID == c.id }.sorted { $0.order < $1.order } }
        }
        for c in moving {
            let next = nextOrder(under: parent, c.kind)
            guard let i = categories.firstIndex(where: { $0.id == c.id }) else { continue }
            categories[i].parentID = parent
            categories[i].order = next
        }
    }

    /// Takes the order of a list that shows subcategories under their main category, after one row was dragged.
    /// A dragged subcategory joins the main category above it.
    mutating func arrangeCategories(_ shown: [UUID], moved: UUID) {
        guard let c = category(moved), let at = shown.firstIndex(of: moved) else { return }
        let mains = shown.filter { id in category(id).map { $0.parentID == nil } ?? false }
        if c.parentID == nil {
            number(mains)
            return
        }
        guard let parent = shown[..<at].last(where: mains.contains) ?? mains.first else { return }
        let before = categories.filter { $0.parentID == parent && $0.id != moved }.sorted { $0.order < $1.order }.map(\.id)
        if let i = categories.firstIndex(where: { $0.id == moved }) { categories[i].parentID = parent }
        let visible = shown.filter { category($0)?.parentID == parent }
        // Alone in the list means the group is folded away (or empty), so it goes to the end.
        let order = visible.count > 1 ? visible + before.filter { !visible.contains($0) } : before + [moved]
        number(order)
    }

    private func nextOrder(under parent: UUID?, _ kind: CategoryKind) -> Int {
        (categories.filter { $0.parentID == parent && $0.kind == kind }.map(\.order).max() ?? -1) + 1
    }

    private mutating func number(_ ids: [UUID]) {
        for (n, id) in ids.enumerated() {
            if let i = categories.firstIndex(where: { $0.id == id }) { categories[i].order = n }
        }
    }
}
