import CoreGraphics

public struct NotchWingPlacement {
    public let frame: CGRect
    public let compactLights: Bool
    public let overlappingMenuFrames: [CGRect]

    /// Both wings keep the selected width as menus, task counts and pointer positions change.
    /// Rectangles use global AppKit screen coordinates.
    public static func pair(leftArea: CGRect, rightArea: CGRect, lightsOnLeft: Bool, menuItems: [CGRect]?,
                            preferredWidth: CGFloat, overlap: CGFloat, compactLightsThreshold: CGFloat = 78)
        -> (left: Self, right: Self) {
        // The camera edges can fall on half points. WindowServer places our panels on
        // whole points, so snap away from the camera on both sides before placing them.
        let leftEdge = floor(leftArea.maxX)
        let rightEdge = ceil(rightArea.minX)
        let width = max(0, floor(min(leftEdge - leftArea.minX, rightArea.maxX - rightEdge, preferredWidth)))

        func placement(in area: CGRect, isLeft: Bool) -> Self {
            let x = isLeft ? leftEdge - width : rightEdge
            let visible = CGRect(x: x, y: area.minY, width: width, height: area.height)
            let frame = CGRect(x: isLeft ? x : x - overlap, y: area.minY,
                               width: width + overlap, height: area.height)
            let intersections = (menuItems ?? []).map { $0.intersection(visible) }.filter { !$0.isEmpty }
            return Self(frame: frame, compactLights: isLeft == lightsOnLeft && width < compactLightsThreshold,
                        overlappingMenuFrames: intersections)
        }

        return (placement(in: leftArea, isLeft: true), placement(in: rightArea, isLeft: false))
    }
}
