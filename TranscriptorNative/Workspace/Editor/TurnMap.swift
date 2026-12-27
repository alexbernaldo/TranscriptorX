import SwiftUI

/// Someone talking without a pause.
struct TurnRun: Equatable, Identifiable {
    let id: Int
    let speaker: Int?
    let start: TimeInterval
    let end: TimeInterval
}

struct TurnMapMarks: Equatable {
    var gaps: [ClosedRange<TimeInterval>] = []
    var favorites: [TimeInterval] = []
    var matches: [TimeInterval] = []
}

enum TurnRunBuilder {
    /// A longer silence splits what the same person says.
    static let pause: TimeInterval = 1

    static func runs(from segments: [TranscriptionSegment]) -> [TurnRun] {
        var runs: [TurnRun] = []
        for segment in segments where segment.endTime > segment.startTime {
            if let last = runs.last, last.speaker == segment.speaker, segment.startTime - last.end < pause {
                runs[runs.count - 1] = TurnRun(id: last.id, speaker: last.speaker, start: last.start, end: max(last.end, segment.endTime))
            } else {
                runs.append(TurnRun(id: runs.count, speaker: segment.speaker, start: segment.startTime, end: segment.endTime))
            }
        }
        return runs
    }

    /// Joins neighbours until each block lasts at least `minimum`. The block is of whoever talks most in it.
    static func merged(_ runs: [TurnRun], minimum: TimeInterval) -> [TurnRun] {
        var blocks: [TurnRun] = []
        var group: [TurnRun] = []
        func close() {
            guard let first = group.first, let last = group.last else { return }
            let time = Dictionary(grouping: group, by: \.speaker).mapValues { $0.reduce(0) { $0 + $1.end - $1.start } }
            let speaker = time.max { ($0.value, $1.key ?? 0) < ($1.value, $0.key ?? 0) }?.key ?? nil
            blocks.append(TurnRun(id: blocks.count, speaker: speaker, start: first.start, end: last.end))
            group = []
        }
        for run in runs {
            if let first = group.first, run.start - first.start >= minimum { close() }
            group.append(run)
            if run.end - group[0].start >= minimum { close() }
        }
        close()
        return blocks
    }
}

/// Who talks at each moment. It is drawn again only when the runs, the marks or the size change, never while it plays.
struct TurnMap: View, Equatable {
    let runs: [TurnRun]
    let marks: TurnMapMarks
    let duration: TimeInterval
    private static let narrowest: CGFloat = 1.5
    /// Draws it again when the appearance changes.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    init(runs: [TurnRun], marks: TurnMapMarks, duration: TimeInterval) {
        self.runs = runs
        self.marks = marks
        self.duration = duration
    }

    static func == (first: Self, second: Self) -> Bool {
        first.runs == second.runs && first.marks == second.marks && first.duration == second.duration
    }

    var body: some View {
        let spacing: CGFloat = contrast == .increased ? 2 : 1
        Canvas { context, size in
            guard duration > 0, size.width > 0 else { return }
            func x(_ time: TimeInterval) -> CGFloat { size.width * CGFloat(time / duration) }
            let lane = CGRect(x: 0, y: size.height / 2 - 4, width: size.width, height: 8)
            if runs.isEmpty { context.fill(Path(roundedRect: lane, cornerRadius: 2), with: .color(TX.Colors.borderStrong)) }
            let narrowest = TimeInterval((Self.narrowest + spacing) / size.width) * duration
            for run in TurnRunBuilder.merged(runs, minimum: narrowest) {
                let width = max(Self.narrowest, x(run.end) - x(run.start) - spacing)
                let block = CGRect(x: x(run.start), y: lane.minY, width: width, height: lane.height)
                let color = run.speaker.map(TX.Speakers.color) ?? TX.Colors.borderStrong
                context.fill(Path(roundedRect: block, cornerRadius: min(2, width / 2)), with: .color(color))
            }
            for gap in marks.gaps {
                let block = CGRect(x: x(gap.lowerBound), y: lane.minY, width: max(3, x(gap.upperBound) - x(gap.lowerBound)), height: lane.height)
                context.stroke(Path(block.insetBy(dx: 0.5, dy: 0.5)), with: .color(TX.Colors.warning),
                               style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
            for time in marks.favorites {
                context.fill(Path(ellipseIn: CGRect(x: x(time) - 2, y: lane.minY - 7, width: 4, height: 4)), with: .color(TX.Colors.textPrimary))
            }
            for time in marks.matches {
                context.fill(Path(CGRect(x: x(time) - 1, y: lane.maxY + 3, width: 2, height: 4)), with: .color(TX.Colors.searchMatch))
            }
        }
        .accessibilityHidden(true)
    }
}

/// What the pointer has under it: the time, who talks and how it starts.
struct TurnMapLabel: Equatable {
    let time: String
    let speaker: Int?
    let name: String?
    let text: String
}

/// The map with its playhead: a click or a drag goes to that moment.
struct TurnMapScrubber: View {
    let runs: [TurnRun]
    let marks: TurnMapMarks
    let current: TimeInterval
    let duration: TimeInterval
    let label: (TimeInterval) -> TurnMapLabel?
    let onSeek: (TimeInterval) -> Void
    static let height: CGFloat = 28
    private static let firstLabelDelay: Duration = .milliseconds(300)
    @State private var dragTime: TimeInterval?
    @State private var pointer: CGFloat?
    @State private var showsLabel = false
    @State private var labelDelay: Task<Void, Never>?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let time = dragTime ?? current
            // To the half point: in a long recording most seconds do not move it.
            let x = duration > 0 ? (2 * width * CGFloat(min(max(time / duration, 0), 1))).rounded() / 2 : 0
            ZStack(alignment: .leading) {
                TurnMap(runs: runs, marks: marks, duration: duration).equatable()
                Capsule()
                    .fill(TX.Colors.accentFill)
                    .frame(width: 3, height: 22)
                    .offset(x: x - 1.5)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragTime = seconds(at: value.location.x, width: width)
                        pointer = value.location.x
                    }
                    .onEnded { value in
                        onSeek(seconds(at: value.location.x, width: width))
                        dragTime = nil
                    }
            )
            .onContinuousHover { hover($0) }
            .overlay(alignment: .bottomLeading) {
                if showsLabel, let pointer, let label = label(seconds(at: pointer, width: width)) {
                    TurnMapTooltip(label: label)
                        .alignmentGuide(.leading) { -min(max(pointer - $0.width / 2, 0), max(width - $0.width, 0)) }
                        .alignmentGuide(.bottom) { $0.height + Self.height + TX.Space.s8 }
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: Self.height)
        .frame(minWidth: 120)
        .onDisappear { labelDelay?.cancel() }
        .accessibilityElement()
        .accessibilityLabel(TXL.t("player.position", "Posición"))
        .accessibilityValue(TXL.f("player.position.value", "%@ de %@", TXFormat.spokenDuration(current), TXFormat.spokenDuration(duration)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(min(duration, current + 5))
            case .decrement: onSeek(max(0, current - 5))
            @unknown default: break
            }
        }
        .accessibilityAction(named: TXL.t("player.nextTurn", "Turno siguiente")) {
            if let next = runs.first(where: { $0.start > current + 0.1 }) { onSeek(next.start) }
        }
        .accessibilityAction(named: TXL.t("player.previousTurn", "Turno anterior")) {
            if let previous = runs.last(where: { $0.end < current }) { onSeek(previous.start) }
        }
    }

    /// The first label waits, so it does not appear when the pointer only passes by.
    private func hover(_ phase: HoverPhase) {
        switch phase {
        case .active(let location):
            pointer = location.x
            guard !showsLabel, labelDelay == nil else { return }
            labelDelay = Task {
                try? await Task.sleep(for: Self.firstLabelDelay)
                if !Task.isCancelled { showsLabel = true }
            }
        case .ended:
            labelDelay?.cancel()
            labelDelay = nil
            showsLabel = false
            pointer = nil
        }
    }

    private func seconds(at x: CGFloat, width: CGFloat) -> TimeInterval {
        duration * TimeInterval(min(max(x / max(width, 1), 0), 1))
    }
}

private struct TurnMapTooltip: View {
    let label: TurnMapLabel

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            HStack(spacing: TX.Space.s8) {
                Text(label.time).font(TX.Typography.timestamp).foregroundStyle(TX.Colors.textSecondary)
                if let speaker = label.speaker { SpeakerMark(index: speaker) }
                if let name = label.name { Text(name).font(TX.Typography.secondaryMedium).foregroundStyle(TX.Colors.textPrimary) }
            }
            Text(label.text)
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textPrimary)
        }
        .lineLimit(1)
        .frame(maxWidth: 280, alignment: .leading)
        .fixedSize()
        .padding(.horizontal, TX.Space.s8)
        .padding(.vertical, TX.Space.s8)
        .background(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).fill(TX.Colors.bgElevated))
        .overlay(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).strokeBorder(TX.Colors.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}
