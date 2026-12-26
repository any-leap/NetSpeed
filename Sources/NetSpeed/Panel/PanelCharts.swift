import Charts
import SwiftUI

/// 大陆与海外画在同一把尺子上：两条线的间距就是「出海」多花的时间。
struct LatencyChart: View {
    let mainland: [Double?]
    let overseas: [Double?]
    let capacity: Int

    static let mainlandColor = Color.teal
    static let overseasColor = Color.indigo

    struct Point: Identifiable, Equatable {
        let x: Int
        let ms: Double
        let series: String
        var id: Int { x }
    }

    /// 最新一点对齐右边缘；超时（nil）处断开成新的一段，不连线。
    static func points(_ history: [Double?], name: String) -> [Point] {
        var segment = 0
        return history.enumerated().compactMap { i, value in
            guard let value else { segment += 1; return nil }
            return Point(x: i - history.count + 1, ms: value, series: "\(name)\(segment)")
        }
    }

    var body: some View {
        let top = max((mainland + overseas).compactMap { $0 }.max() ?? 0, 100)
        Chart {
            line(Self.points(mainland, name: "cn"), Self.mainlandColor)
            line(Self.points(overseas, name: "intl"), Self.overseasColor)
        }
        .chartXScale(domain: (1 - capacity)...0)
        .chartYScale(domain: 0...(top * 1.08))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [0, top]) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.14))
                AxisValueLabel {
                    Text(verbatim: "\(Int(value.as(Double.self) ?? 0))")
                        .font(.system(size: 9)).monospacedDigit().foregroundStyle(Color.soft)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func line(_ points: [Point], _ color: Color) -> some ChartContent {
        ForEach(points) { p in
            LineMark(x: .value("t", p.x), y: .value("ms", p.ms), series: .value("s", p.series))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                .foregroundStyle(color)
        }
    }
}

/// 下行朝上、上行朝下，共用一把尺子。方向已经区分了两者，不再占用颜色。
struct ThroughputChart: View {
    let down: [Double]
    let up: [Double]
    let capacity: Int

    var body: some View {
        // 至少 1 KB/s，免得空闲时的零星字节被放大成满屏波形。
        let maxDown = max(down.max() ?? 0, 1024)
        let maxUp = max(up.max() ?? 0, 1024)
        Chart {
            area(down, name: "down", sign: 1, opacity: 0.6)
            area(up, name: "up", sign: -1, opacity: 0.3)
            RuleMark(y: .value("zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.3))
        }
        .chartXScale(domain: (1 - capacity)...0)
        .chartYScale(domain: -maxUp...maxDown)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityHidden(true)
    }

    private func area(_ data: [Double], name: String, sign: Double, opacity: Double) -> some ChartContent {
        ForEach(Array(data.enumerated()), id: \.offset) { i, value in
            AreaMark(x: .value("t", i - data.count + 1), y: .value("speed", value * sign),
                     series: .value("s", name), stacking: .unstacked)
                .interpolationMethod(.monotone)
                .foregroundStyle(Color.primary.opacity(opacity))
        }
    }
}
