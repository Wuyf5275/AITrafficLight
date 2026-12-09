import CoreGraphics
import Testing
@testable import AITrafficLightCore

struct NotchWingPlacementTests {
    let left = CGRect(x: 0, y: 950, width: 663.5, height: 32)
    let right = CGRect(x: 848.5, y: 950, width: 663.5, height: 32)

    func pair(_ items: [CGRect]?, width: CGFloat = 90, lightsOnLeft: Bool = true)
        -> (left: NotchWingPlacement, right: NotchWingPlacement) {
        NotchWingPlacement.pair(leftArea: left, rightArea: right, lightsOnLeft: lightsOnLeft,
                                menuItems: items, preferredWidth: width, overlap: 14)
    }

    @Test func menuChangesAndSideSwitchesKeepTheSelectedSizeAndAnchors() {
        let leftTitle = CGRect(x: 550, y: 950, width: 60, height: 32)
        let rightTitle = CGRect(x: 890, y: 950, width: 52, height: 32)
        let menus: [[CGRect]?] = [nil, [], [leftTitle], [leftTitle, rightTitle], [rightTitle], nil]
        for width: CGFloat in [89, 106, 123] {
            for menu in menus {
                for lightsOnLeft in [false, true] {
                    let result = pair(menu, width: width, lightsOnLeft: lightsOnLeft)
                    #expect(result.left.frame == CGRect(x: 663 - width, y: 950, width: width + 14, height: 32))
                    #expect(result.right.frame == CGRect(x: 849 - 14, y: 950, width: width + 14, height: 32))
                    #expect(left.maxX - result.left.frame.minX == result.right.frame.maxX - right.minX)
                    #expect(!result.left.compactLights && !result.right.compactLights)
                }
            }
        }
    }

    @Test func intersectionsYieldOnlyTheVisiblePartOfEachNativeMenu() {
        let leftTitle = CGRect(x: 540, y: 950, width: 50, height: 32)
        let nearCamera = CGRect(x: 620, y: 954, width: 52, height: 24)
        let rightTitle = CGRect(x: 898, y: 950, width: 74, height: 32)
        let offScreen = leftTitle.offsetBy(dx: 0, dy: -100)
        let result = pair([leftTitle, nearCamera, rightTitle, offScreen])
        #expect(result.left.overlappingMenuFrames == [CGRect(x: 573, y: 950, width: 17, height: 32),
                                                      CGRect(x: 620, y: 954, width: 43, height: 24)])
        #expect(result.right.overlappingMenuFrames == [CGRect(x: 898, y: 950, width: 41, height: 32)])
    }

    @Test func unmeasuredMenusLeaveTheApproachToTheRedLightInteractive() {
        for width: CGFloat in [89, 106, 123] {
            for lightsOnLeft in [false, true] {
                let result = pair(nil, width: width, lightsOnLeft: lightsOnLeft)
                #expect(result.left.overlappingMenuFrames.isEmpty)
                #expect(result.right.overlappingMenuFrames.isEmpty)
            }
        }
    }

    @Test func physicallyNarrowDisplayClampsBothWings() {
        let narrow = CGRect(x: -70, y: 650, width: 70, height: 26)
        let other = CGRect(x: 140, y: 650, width: 220, height: 26)
        let result = NotchWingPlacement.pair(leftArea: narrow, rightArea: other, lightsOnLeft: false,
                                             menuItems: [left], preferredWidth: 106, overlap: 14)
        #expect(result.left.frame == CGRect(x: -70, y: 650, width: 84, height: 26))
        #expect(result.right.frame == CGRect(x: 126, y: 650, width: 84, height: 26))
        #expect(result.right.compactLights)
        #expect(result.left.overlappingMenuFrames.isEmpty && result.right.overlappingMenuFrames.isEmpty)
    }
}
