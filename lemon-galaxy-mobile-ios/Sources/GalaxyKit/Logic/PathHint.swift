import Foundation

/// 长按连接路径标记（「中转 · 46 毫秒」）弹出的说明：具体怎么走（与安卓一致）。
/// 中转时说经主服务器还是经哪台中转节点（PeerSession.relayNode()：非空 = 节点名称，空 = 主服务器），TCP 中转注明 TCP；
/// 局域网、直连各一句；连接中、已断开没有说明。
public enum PathHint {
    /// 文案键与参数（界面用 loc(key, args...) 取）
    public static func text(_ kind: PathKind, relayNode: String?) -> (key: String, args: [String])? {
        let node = relayNode.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        switch kind {
        case .lan: return ("path.hint.lan", [])
        case .direct: return ("path.hint.direct", [])
        case .relayUdp: return node.map { ("path.hint.relayNode", [$0]) } ?? ("path.hint.relayMain", [])
        case .relayTcp: return node.map { ("path.hint.relayTcpNode", [$0]) } ?? ("path.hint.relayTcpMain", [])
        case .connecting, .closed: return nil
        }
    }
}
