import SwiftUI
import UIKit

struct WaveformPlayerView: View {
    let samples: [SpectralWaveformSample]
    let currentTime: TimeInterval
    let duration: TimeInterval
    let markers: [ListeningSyncMarker]
    var onSeek: (TimeInterval) -> Void

    @State private var isDragging = false
    @State private var dragFraction: Double = 0
    @State private var lastCrossedMarkerID: String?

    private var activeFraction: Double {
        if isDragging { return dragFraction }
        guard duration > 0 else { return 0 }
        return min(1.0, max(0.0, currentTime / duration))
    }

    private var activeTime: TimeInterval {
        if isDragging { return dragFraction * duration }
        return currentTime
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let height = proxy.size.height

                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        drawWaveform(context: context, size: size)
                    }
                    .frame(width: width, height: height)

                    // Playhead line + subtle dot
                    let playheadX = CGFloat(activeFraction) * width
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: height)
                        .shadow(color: Color.gvAccent.opacity(0.6), radius: 4)
                        .position(x: playheadX, y: height / 2)

                    Circle()
                        .fill(Color.gvAccent)
                        .frame(width: 8, height: 8)
                        .position(x: playheadX, y: 4)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let raw = Double(value.location.x / width)
                            let clamped = min(1.0, max(0.0, raw))
                            dragFraction = clamped
                            isDragging = true
                            triggerHapticIfCrossingMarker(clamped)
                        }
                        .onEnded { value in
                            let raw = Double(value.location.x / width)
                            let clamped = min(1.0, max(0.0, raw))
                            isDragging = false
                            lastCrossedMarkerID = nil
                            if duration > 0 {
                                onSeek(clamped * duration)
                            }
                        }
                )
            }
            .frame(height: 86)
            .padding(.horizontal, 4)

            // Time labels
            HStack {
                Text(activeTime.mmss)
                Spacer()
                Text(duration.mmss)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)

            // Marker chips row (jump straight to any marker or Ableton locator)
            if !markers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(markers) { marker in
                            let isActive = isMarkerActive(marker)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                if duration > 0 {
                                    onSeek(marker.fraction * duration)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(marker.isAbletonLocator ? Color.gvAccent : Color.orange)
                                        .frame(width: 6, height: 6)
                                    Text(marker.title)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    if duration > 0 {
                                        Text((marker.fraction * duration).mmss)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(isActive ? Color.black.opacity(0.65) : .secondary)
                                    }
                                }
                                .foregroundStyle(isActive ? .black : .white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isActive ? Color.gvAccent : Color.gvElevated,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(isActive ? Color.clear : Color.gvBorder, lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    private func isMarkerActive(_ marker: ListeningSyncMarker) -> Bool {
        if let end = marker.endFraction {
            return activeFraction >= marker.fraction && activeFraction <= end
        }
        guard let idx = markers.firstIndex(where: { $0.id == marker.id }) else { return false }
        let nextFraction = idx + 1 < markers.count ? markers[idx + 1].fraction : 1.01
        return activeFraction >= marker.fraction && activeFraction < nextFraction
    }

    private func triggerHapticIfCrossingMarker(_ fraction: Double) {
        if let nearby = markers.first(where: { abs($0.fraction - fraction) < 0.012 }) {
            if lastCrossedMarkerID != nearby.id {
                lastCrossedMarkerID = nearby.id
                UISelectionFeedbackGenerator().selectionChanged()
            }
        } else {
            lastCrossedMarkerID = nil
        }
    }

    private func drawWaveform(context: GraphicsContext, size: CGSize) {
        let waveTop: CGFloat = 14
        let waveHeight = max(1, size.height - waveTop - 4)
        let centerY = waveTop + waveHeight / 2
        let halfHeight = max(1, waveHeight / 2 - 2)

        // 1. Section highlight bands behind waveform
        for marker in markers {
            guard let end = marker.endFraction, end > marker.fraction else { continue }
            let x1 = CGFloat(marker.fraction) * size.width
            let x2 = CGFloat(min(1.0, end)) * size.width
            let rect = CGRect(x: x1, y: waveTop, width: max(2, x2 - x1), height: waveHeight)
            context.fill(Path(rect), with: .color(Color.gvAccent.opacity(0.14)))
        }

        // 2. 3-band RGB spectral bars
        if !samples.isEmpty {
            let count = samples.count
            let stepX = size.width / CGFloat(count)
            let barWidth = max(1.2, stepX * 0.72)

            for i in 0..<count {
                let sample = samples[i]
                let fraction = Double(i) / Double(max(1, count - 1))
                let x = CGFloat(fraction) * size.width
                let h = max(1.5, CGFloat(sample.amplitude) * halfHeight)

                let energy = max(0.001, sample.low + sample.mid + sample.high)
                let low = Double(min(1, sample.low / energy))
                let mid = Double(min(1, sample.mid / energy))
                let high = Double(min(1, sample.high / energy))

                // Rekordbox 3-band RGB formula matching Mac SpectralWaveformView
                let r = min(1.0, low * 0.06 + mid * 1.00 + high * 0.92)
                let g = min(1.0, low * 0.45 + mid * 0.58 + high * 0.96)
                let b = min(1.0, low * 1.00 + mid * 0.08 + high * 1.00)
                let opacity = fraction <= activeFraction ? 1.0 : 0.34

                var bar = Path()
                bar.move(to: CGPoint(x: x, y: centerY - h))
                bar.addLine(to: CGPoint(x: x, y: centerY + h))
                context.stroke(bar, with: .color(Color(red: r, green: g, blue: b).opacity(opacity)), lineWidth: barWidth)
            }
        }

        // Subtle center baseline
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: centerY))
        baseline.addLine(to: CGPoint(x: size.width, y: centerY))
        context.stroke(baseline, with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)

        // 3. Marker vertical pins & diamonds
        for marker in markers {
            let x = CGFloat(marker.fraction) * size.width
            let pinColor = marker.isAbletonLocator ? Color.gvAccent : Color.orange

            var line = Path()
            line.move(to: CGPoint(x: x, y: waveTop - 2))
            line.addLine(to: CGPoint(x: x, y: size.height - 2))
            context.stroke(line, with: .color(pinColor.opacity(0.85)), lineWidth: 1.2)

            let diamond = CGRect(x: x - 3.5, y: 5, width: 7, height: 7)
            context.fill(Path(ellipseIn: diamond), with: .color(pinColor))
        }
    }
}
