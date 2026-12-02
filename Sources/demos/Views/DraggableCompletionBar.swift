import SwiftUI

enum CompletionPercentStyle {
    static func percent(forLocationX x: CGFloat, width: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        let ratio = max(0, min(1, x / width))
        return ProjectProgress.clampedCompletionPercent(Int((ratio * 100).rounded()))
    }

    static func color(for percent: Int?) -> Color {
        guard let percent else { return .tertiaryText }
        switch percent {
        case 100: return Color(hex: "35D06F")
        case 75..<100: return Color(hex: "45D6C8")
        case 45..<75: return Color(hex: "A7E84B")
        case 20..<45: return Color(hex: "F4C542")
        default: return Color(hex: "F39B3D")
        }
    }
}

/// Compact DAW-style draggable percentage pill for list rows, session bars, and cards.
struct CompactDraggableCompletionBar: View {
    let project: Project
    var width: CGFloat = 68
    var height: CGFloat = 19

    @EnvironmentObject private var progressStore: ProjectProgressStore
    @State private var dragPercent: Int? = nil
    @State private var isHovered = false

    private var savedPercent: Int? {
        progressStore.progress(for: project).completionPercent
    }

    private var displayedPercent: Int? {
        dragPercent ?? savedPercent
    }

    private var fillColor: Color {
        CompletionPercentStyle.color(for: displayedPercent)
    }

    var body: some View {
        GeometryReader { proxy in
            let trackWidth = max(1, proxy.size.width)
            let fraction = displayedPercent.map { CGFloat($0) / 100.0 } ?? 0

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4.5)
                    .fill(Color.white.opacity(isHovered || dragPercent != nil ? 0.08 : 0.045))

                if displayedPercent != nil {
                    RoundedRectangle(cornerRadius: 4.5)
                        .fill(fillColor.opacity(isHovered || dragPercent != nil ? 0.36 : 0.26))
                        .frame(width: max(displayedPercent == 0 ? 0 : 4, trackWidth * fraction))

                    Rectangle()
                        .fill(fillColor)
                        .frame(width: 2)
                        .offset(x: max(0, min(trackWidth - 2, trackWidth * fraction - 1)))
                        .opacity(displayedPercent == 0 || displayedPercent == 100 ? 0 : 0.9)
                }

                Text(displayedPercent.map { "\($0)%" } ?? "—")
                    .font(.system(size: 9.5, weight: displayedPercent == nil ? .medium : .bold, design: .monospaced))
                    .foregroundColor(displayedPercent == nil ? (isHovered ? .secondaryText : .tertiaryText) : .primaryText)
                    .frame(maxWidth: .infinity)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4.5))
            .overlay {
                RoundedRectangle(cornerRadius: 4.5)
                    .stroke(
                        dragPercent != nil
                            ? fillColor.opacity(0.85)
                            : (isHovered ? Color.white.opacity(0.24) : Color.subtleBorder),
                        lineWidth: dragPercent != nil ? 1 : 0.7
                    )
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragPercent = CompletionPercentStyle.percent(forLocationX: value.location.x, width: trackWidth)
                    }
                    .onEnded { value in
                        let finalValue = CompletionPercentStyle.percent(forLocationX: value.location.x, width: trackWidth)
                        dragPercent = nil
                        progressStore.setCompletionPercent(finalValue, for: project)
                    }
            )
            .contextMenu {
                ForEach([0, 25, 50, 75, 90, 100], id: \.self) { preset in
                    Button {
                        progressStore.setCompletionPercent(preset, for: project)
                    } label: {
                        Label("\(preset)%", systemImage: savedPercent == preset ? "checkmark" : "percent")
                    }
                }
                if savedPercent != nil {
                    Divider()
                    Button("Clear Estimate") {
                        progressStore.setCompletionPercent(nil, for: project)
                    }
                }
            }
        }
        .frame(width: width, height: height)
        .help(helpText)
    }

    private var helpText: String {
        if let pct = displayedPercent {
            return "Completion estimate: \(pct)% — drag horizontally to adjust, right-click for presets or to clear"
        }
        return "Drag horizontally to estimate % done (right-click for presets)"
    }
}

/// Detailed draggable completion slider for project overview, details panel, and dashboard cards.
struct DraggableCompletionControl: View {
    let project: Project
    var title: String = "COMPLETION ESTIMATE"
    var compactHeader: Bool = false

    @EnvironmentObject private var progressStore: ProjectProgressStore
    @State private var dragPercent: Int? = nil
    @State private var isHovered = false

    private var savedPercent: Int? {
        progressStore.progress(for: project).completionPercent
    }

    private var displayedPercent: Int? {
        dragPercent ?? savedPercent
    }

    private var fillColor: Color {
        CompletionPercentStyle.color(for: displayedPercent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compactHeader ? 5 : 7) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundColor(.tertiaryText)

                Spacer()

                if let pct = displayedPercent {
                    Text("\(pct)%")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(fillColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(fillColor.opacity(0.14), in: Capsule())
                } else {
                    Text("Drag to set")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.tertiaryText)
                }

                if savedPercent != nil && dragPercent == nil {
                    Button {
                        progressStore.setCompletionPercent(nil, for: project)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear completion estimate")
                }
            }

            GeometryReader { proxy in
                let trackWidth = max(1, proxy.size.width)
                let fraction = displayedPercent.map { CGFloat($0) / 100.0 } ?? 0

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(isHovered || dragPercent != nil ? 0.075 : 0.045))

                    // Subtle quarter tick marks
                    ForEach([25, 50, 75], id: \.self) { tick in
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 1, height: 8)
                            .offset(x: trackWidth * CGFloat(tick) / 100.0)
                    }

                    if let pct = displayedPercent {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(
                                LinearGradient(
                                    colors: [fillColor.opacity(0.45), fillColor.opacity(0.85)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(pct == 0 ? 0 : 6, trackWidth * fraction))

                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.white)
                            .frame(width: 4, height: 14)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .offset(x: max(1, min(trackWidth - 5, trackWidth * fraction - 2)))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            dragPercent != nil
                                ? fillColor.opacity(0.75)
                                : (isHovered ? Color.white.opacity(0.22) : Color.subtleBorder),
                            lineWidth: dragPercent != nil ? 1 : 0.8
                        )
                }
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHovered = hovering
                }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            dragPercent = CompletionPercentStyle.percent(forLocationX: value.location.x, width: trackWidth)
                        }
                        .onEnded { value in
                            let finalValue = CompletionPercentStyle.percent(forLocationX: value.location.x, width: trackWidth)
                            dragPercent = nil
                            progressStore.setCompletionPercent(finalValue, for: project)
                        }
                )
                .contextMenu {
                    ForEach([0, 25, 50, 75, 90, 100], id: \.self) { preset in
                        Button {
                            progressStore.setCompletionPercent(preset, for: project)
                        } label: {
                            Label("\(preset)%", systemImage: savedPercent == preset ? "checkmark" : "percent")
                        }
                    }
                    if savedPercent != nil {
                        Divider()
                        Button("Clear Estimate") {
                            progressStore.setCompletionPercent(nil, for: project)
                        }
                    }
                }
            }
            .frame(height: 18)
        }
        .help("Drag horizontally to estimate how close this project is to done")
    }
}
