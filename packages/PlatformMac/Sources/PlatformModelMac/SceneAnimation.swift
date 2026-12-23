#if canImport(SceneKit)
import SceneKit
#endif

public struct SceneAnimation {
    public let duration: Double
    public let keyPath: String?
    private let children: (() -> [SceneAnimation])?
    private let frames: () -> Frames

    public enum Frames {
        case keyframes(values: [Any], timeAt: (Int) -> Float?)
        case endpoints(from: Any?, to: Any?)
    }

    public init(duration: Double, keyPath: String?, members: (() -> [SceneAnimation])? = nil, frames: @escaping () -> Frames) {
        self.duration = duration
        self.keyPath = keyPath
        self.children = members
        self.frames = frames
    }

    // The importer checks its depth budget before descending into each group.
    public var members: [SceneAnimation]? { children?() }

    public func samples(maximum: Int) -> [(fraction: Float, value: Any)]? {
        guard maximum >= 0 else { return nil }
        switch frames() {
        case let .keyframes(values, timeAt):
            guard values.count <= maximum else { return nil }
            return values.enumerated().map { index, value in
                let even = values.count > 1 ? Float(index) / Float(values.count - 1) : 0
                return (timeAt(index) ?? even, value)
            }
        case let .endpoints(from, to):
            let samples = [(Float(0), from), (1, to)].compactMap { fraction, value in value.map { (fraction, $0) } }
            return samples.count <= maximum ? samples : nil
        }
    }
}

#if canImport(SceneKit)
public extension SceneAnimation {
    init(_ animation: SCNAnimation) { self.init(member: CAAnimation(scnAnimation: animation)) }

    private init(member: CAAnimation) {
        let children: (() -> [SceneAnimation])? = (member as? CAAnimationGroup).map { group in
            { (group.animations ?? []).map(SceneAnimation.init(member:)) }
        }
        self.init(duration: member.duration, keyPath: (member as? CAPropertyAnimation)?.keyPath, members: children) {
            if let keys = member as? CAKeyframeAnimation {
                let times = keys.keyTimes ?? []
                return .keyframes(values: keys.values ?? []) { $0 < times.count ? times[$0].floatValue : nil }
            }
            let basic = member as? CABasicAnimation
            return .endpoints(from: basic?.fromValue, to: basic?.toValue)
        }
    }
}
#endif
