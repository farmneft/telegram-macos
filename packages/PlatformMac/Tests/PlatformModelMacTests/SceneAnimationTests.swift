import PlatformModelMac
#if canImport(SceneKit)
import QuartzCore
import SceneKit
#endif
import XCTest

final class SceneAnimationTests: XCTestCase {
    func testSampleBudgetAndMissingTimes() {
        var reads = 0
        let animation = SceneAnimation(duration: 1, keyPath: "position") {
            .keyframes(values: [1, 2, 3]) { index in
                reads += 1
                return index == 0 ? 0.1 : nil
            }
        }
        XCTAssertNil(animation.samples(maximum: 2))
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(animation.samples(maximum: 3)?.map(\.fraction), [0.1, 0.5, 1])
        let single = SceneAnimation(duration: 0, keyPath: nil) { .keyframes(values: [1]) { _ in nil } }
        XCTAssertEqual(single.samples(maximum: 1)?.first?.fraction, 0)
    }

    #if canImport(SceneKit)
    func testReadsKeyframesWithTheirTimesOrEvenlySpaced() throws {
        let timed = CAKeyframeAnimation(keyPath: "position"), even = CAKeyframeAnimation(keyPath: "scale")
        timed.values = [0, 1, 2].map { NSValue(scnVector3: SCNVector3($0, 0, 0)) }
        timed.keyTimes = [0, 0.25, 1]
        timed.duration = 2
        even.values = timed.values
        even.duration = 1
        let group = CAAnimationGroup()
        group.animations = [timed, even]
        group.duration = 2
        let members = try XCTUnwrap(SceneAnimation(SCNAnimation(caAnimation: group)).members)
        XCTAssertEqual(members.map(\.keyPath), ["position", "scale"])
        XCTAssertEqual(members.map(\.duration), [2, 1])
        XCTAssertEqual(members[0].samples(maximum: 3)?.map(\.fraction), [0, 0.25, 1])
        XCTAssertEqual(members[1].samples(maximum: 3)?.map(\.fraction), [0, 0.5, 1])
        XCTAssertEqual((members[0].samples(maximum: 3)?.last?.value as? NSValue)?.scnVector3Value.x, 2)
        XCTAssertNil(members[0].samples(maximum: 2))
    }

    func testABasicAnimationHasOnlyTheEndsItNames() throws {
        let basic = CABasicAnimation(keyPath: "opacity")
        basic.toValue = 1
        basic.duration = 1
        let animation = SceneAnimation(SCNAnimation(caAnimation: basic))
        XCTAssertNil(animation.members)
        XCTAssertEqual(animation.samples(maximum: 2)?.map(\.fraction), [1])
        basic.fromValue = 0
        XCTAssertEqual(SceneAnimation(SCNAnimation(caAnimation: basic)).samples(maximum: 2)?.map(\.fraction), [0, 1])
    }
    #endif
}
