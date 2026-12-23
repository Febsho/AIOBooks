import Charts
import SwiftUI

struct HomeChartLegend: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { entries }
            VStack(alignment: .leading, spacing: 5) { entries }
        }.font(.caption).foregroundStyle(.secondary)
    }

    private var entries: some View {
        Group {
            entry("Reading", color: HomeBarChart.readColor)
            entry("Listening", color: HomeBarChart.listenColor)
        }
    }

    private func entry(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title)
        }
    }
}

struct HomeBarChart: View {
    struct Column: Equatable {
        let label: String
        let reading: Double
        var listening = 0.0
        let detail: String
    }

    static let readColor = Color.teal
    static let listenColor = Color.indigo

    let id: String
    let columns: [Column]
    let stacked: Bool
    var height: CGFloat = 156

    @Environment(\.homeTooltip) private var tooltip
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var entered = false
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .body) private var chartHeight = 1

    var body: some View {
        let growth = entered || reduceMotion || phase != .active ? 1.0 : 0.0
        let indices = Array(columns.indices)
        let maximum = max(1, columns.map { $0.reading + $0.listening }.max() ?? 0)
        Chart(indices, id: \.self) { index in
            let column = columns[index]
            BarMark(x: .value("Period", Double(index)), yStart: .value("Start", 0.0),
                    yEnd: .value("End", column.reading * growth), width: .ratio(0.7))
                .foregroundStyle(stacked ? Self.readColor : Self.listenColor)
                .opacity(opacity(index))
                .accessibilityHidden(true)
            if stacked {
                BarMark(x: .value("Period", Double(index)), yStart: .value("Start", column.reading * growth),
                        yEnd: .value("End", (column.reading + column.listening) * growth), width: .ratio(0.7))
                    .foregroundStyle(Self.listenColor)
                    .opacity(opacity(index))
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: -0.5...max(0.5, Double(columns.count) - 0.5))
        .chartYScale(domain: 0...maximum)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, maximum]) { value in
                AxisGridLine()
                if let seconds = value.as(Double.self), seconds > 0 {
                    AxisValueLabel { Text(HomeText.duration(seconds)).font(.caption2) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: indices.filter { !columns[$0].label.isEmpty }.map(Double.init)) { value in
                if let number = value.as(Double.self), columns.indices.contains(Int(number)) {
                    AxisValueLabel { Text(columns[Int(number)].label).font(.caption2) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let plot = geometry[frame]
                    HStack(spacing: 0) {
                        ForEach(indices, id: \.self) { index in
                            HomeTipTarget(id: targetID(index), label: columns[index].detail) {
                                Rectangle().fill(.clear).frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .frame(width: plot.width, height: plot.height)
                    .position(x: plot.midX, y: plot.midY)
                }
            }
        }
        .frame(height: height * max(1, chartHeight))
        .onScrollVisibilityChange(threshold: 0.05) { visible in
            if visible && !entered {
                withAnimation(reduceMotion || phase != .active ? nil : .smooth(duration: 0.65)) {
                    entered = true
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: columns)
    }

    private func targetID(_ index: Int) -> String { "\(id)/\(index)" }

    private func opacity(_ index: Int) -> Double {
        guard let selection = tooltip.wrappedValue?.id, selection.hasPrefix(id + "/") else { return 1 }
        return selection == targetID(index) ? 1 : 0.55
    }
}
