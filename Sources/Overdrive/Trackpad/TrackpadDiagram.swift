import EdgeGestures
import SwiftUI

/// A trackpad drawn to scale: edge strips with what they control, corner zones with what a
/// double tap does, and, while it's open, the fingers on it.
struct TrackpadDiagram: View {
    let settings: TrackpadSettings
    var surface: SurfaceSize = .standard
    var activeEdge: TrackpadEdge? = nil
    var flashedCorner: Corner? = nil
    var touches: [TouchPoint] = []
    var compact = false
    /// Dims everything when gestures are off.
    var isLive = true

    var body: some View {
        GeometryReader { geo in
            let size = fitted(in: geo.size)
            let scale = size.width / CGFloat(surface.width)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: compact ? 10 : 16, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                RoundedRectangle(cornerRadius: compact ? 10 : 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)

                ForEach(TrackpadEdge.allCases, id: \.self) { edge in
                    edgeStrip(edge, size: size, scale: scale)
                }
                ForEach(Corner.allCases, id: \.self) { corner in
                    cornerZone(corner, size: size, scale: scale)
                }
                ForEach(touches, id: \.id) { touch in
                    Circle()
                        .fill(Theme.accent.opacity(0.85))
                        .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
                        .frame(width: compact ? 12 : 18, height: compact ? 12 : 18)
                        // MultitouchSupport's y runs from the bottom; the screen's from the top.
                        .position(x: CGFloat(touch.x) * size.width, y: CGFloat(1 - touch.y) * size.height)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: size.width, height: size.height)
            .opacity(isLive ? 1 : 0.55)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(surface.aspectRatio, contentMode: .fit)
        .animation(.smooth(duration: 0.2), value: activeEdge)
        .animation(.smooth(duration: 0.25), value: flashedCorner)
        .animation(.linear(duration: 0.05), value: touches)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trackpad map")
        .accessibilityValue(accessibilitySummary)
    }

    private func fitted(in space: CGSize) -> CGSize {
        let ratio = CGFloat(surface.aspectRatio)
        let width = min(space.width, space.height * ratio)
        return CGSize(width: width, height: width / ratio)
    }

    // MARK: Edges

    private func stripRect(_ edge: TrackpadEdge, size: CGSize, scale: CGFloat) -> CGRect {
        let thickness = CGFloat(min(settings.edgeWidth, min(surface.width, surface.height) / 3)) * scale
        let inset = CGFloat(min(settings.cornerSize, min(surface.width, surface.height) / 2)) * scale
        switch edge {
        case .left, .right:
            // The Active Area limits where a side slide may begin; draw only that part.
            let usable = (size.height - 2 * inset) * CGFloat(settings.activeArea.fraction)
            let x = edge == .left ? 0 : size.width - thickness
            return CGRect(x: x, y: size.height - inset - usable, width: thickness, height: usable)
        case .top:
            return CGRect(x: inset, y: 0, width: size.width - 2 * inset, height: thickness)
        case .bottom:
            return CGRect(x: inset, y: size.height - thickness, width: size.width - 2 * inset, height: thickness)
        }
    }

    @ViewBuilder
    private func edgeStrip(_ edge: TrackpadEdge, size: CGSize, scale: CGFloat) -> some View {
        let role = settings.role(of: edge)
        let rect = stripRect(edge, size: size, scale: scale)
        let isActive = activeEdge == edge
        let isOn = role != .off
        let shape = Capsule(style: .continuous)

        shape
            .fill(isActive ? Theme.accent.opacity(0.55) : Color.primary.opacity(isOn ? 0.10 : 0.03))
            .overlay(shape.strokeBorder(Color.primary.opacity(isOn ? 0.12 : 0.06), style: StrokeStyle(lineWidth: 1, dash: isOn ? [] : [3, 3])))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)

        edgeLabel(edge, role: role)
            .position(labelPosition(edge, rect: rect, size: size))
    }

    private func edgeLabel(_ edge: TrackpadEdge, role: EdgeRole) -> some View {
        let arrows = edge.isVertical ? "arrow.up.and.down" : "arrow.left.and.right"
        return HStack(spacing: 3) {
            Image(systemName: role.symbol)
            if role != .off, !compact {
                Image(systemName: arrows).font(.system(size: 8, weight: .semibold))
            }
            if !compact { Text(role.title) }
        }
        .font(.system(size: compact ? 9 : 11, weight: .medium))
        .foregroundStyle(role == .off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
        .lineLimit(1)
        .fixedSize()
        .rotationEffect(.degrees(edge == .left ? -90 : edge == .right ? 90 : 0))
    }

    private func labelPosition(_ edge: TrackpadEdge, rect: CGRect, size: CGSize) -> CGPoint {
        let gap: CGFloat = compact ? 9 : 14
        switch edge {
        case .left: return CGPoint(x: rect.maxX + gap, y: rect.midY)
        case .right: return CGPoint(x: rect.minX - gap, y: rect.midY)
        case .top: return CGPoint(x: rect.midX, y: rect.maxY + gap - 2)
        case .bottom: return CGPoint(x: rect.midX, y: rect.minY - gap + 2)
        }
    }

    // MARK: Corners

    @ViewBuilder
    private func cornerZone(_ corner: Corner, size: CGSize, scale: CGFloat) -> some View {
        let side = CGFloat(min(settings.cornerSize, min(surface.width, surface.height) / 2)) * scale
        let binding = settings.binding(for: corner)
        let isOn = settings.isCornerActive(corner)
        let isFlashed = flashedCorner == corner
        let x = corner.isLeft ? side / 2 : size.width - side / 2
        let y = corner.isTop ? side / 2 : size.height - side / 2
        let shape = RoundedRectangle(cornerRadius: compact ? 6 : 10, style: .continuous)

        VStack(spacing: 1) {
            Image(systemName: isOn ? binding.action.symbol : "circle.dashed")
                .font(.system(size: compact ? 10 : 13, weight: .medium))
            if !compact {
                Text(isOn ? binding.shortTitle : "Off")
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(isFlashed ? AnyShapeStyle(.white) : isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        .frame(width: side - 4, height: side - 4)
        .background(shape.fill(isFlashed ? Theme.accent : Color.primary.opacity(isOn ? 0.09 : 0.03)))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: isOn ? [] : [3, 3])))
        .scaleEffect(isFlashed ? 1.08 : 1)
        .position(x: x, y: y)
        .help(isOn ? "Double-tap: \(binding.title)" : "\(corner.title) corner is off")
    }

    private var accessibilitySummary: String {
        let edges = TrackpadEdge.allCases.map { "\($0.title) edge: \(settings.role(of: $0).title)" }
        let corners = Corner.allCases.map { corner in
            "\(corner.title): \(settings.isCornerActive(corner) ? settings.binding(for: corner).title : "off")"
        }
        return (edges + corners).joined(separator: ". ")
    }
}
