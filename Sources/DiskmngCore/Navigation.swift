/// 図をキーボードでたどる。項目は親の直後に子が並ぶ順で渡す
public enum DiagramNavigation {
    public enum Move: Sendable { case previous, next, parent, child }

    /// 移動先。移動できない場合は nil
    public static func move(_ move: Move, from selected: String?, in items: [(id: String, depth: Int)]) -> String? {
        guard let index = items.firstIndex(where: { $0.id == selected }) else { return items.first?.id }
        let depth = items[index].depth
        switch move {
        case .child:
            let next = index + 1
            return next < items.count && items[next].depth > depth ? items[next].id : nil
        case .parent:
            return items[..<index].last { $0.depth < depth }?.id
        case .next:
            return items[(index + 1)...].prefix { $0.depth >= depth }.first { $0.depth == depth }?.id
        case .previous:
            return items[..<index].reversed().prefix { $0.depth >= depth }.first { $0.depth == depth }?.id
        }
    }
}
