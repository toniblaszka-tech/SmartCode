import SwiftUI
import Charts
import MapKit
import UIKit
import SmartCodeKit

// MARK: - Environment

private struct DynamicUISubmitKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    /// Sends a message composed by a smartui form (only ever called after the user taps submit).
    var dynamicUISubmit: ((String) -> Void)? {
        get { self[DynamicUISubmitKey.self] }
        set { self[DynamicUISubmitKey.self] = newValue }
    }
}

enum DynamicUICache {
    private final class Box { let value: [UIParsed]; init(_ v: [UIParsed]) { value = v } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 200; return c }()

    static func parse(_ raw: String) -> [UIParsed] {
        if let hit = cache.object(forKey: raw as NSString) { return hit.value }
        let parsed = UIParser.parse(raw)
        cache.setObject(Box(parsed), forKey: raw as NSString)
        return parsed
    }
}

// MARK: - Block

/// One ```smartui block: native components, or a readable fallback when the data is invalid.
struct DynamicUIBlockView: View {
    let raw: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(DynamicUICache.parse(raw).enumerated()), id: \.offset) { _, item in
                switch item {
                case .component(let c):
                    DynamicComponentView(component: c, raw: raw)
                case .invalid(let reason, let raw):
                    DynamicFallbackView(reason: reason, raw: raw)
                }
            }
        }
    }
}

/// Placeholder while a component is still streaming in.
struct DynamicUIPendingView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "Building visualisation…"), systemImage: "chart.bar.xaxis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textSecondary)
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.surfaceRaised)
                    .frame(width: [220, 160, 250][i], height: 12)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(pulse ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityLabel(String(localized: "Building visualisation…"))
    }
}

struct DynamicFallbackView: View {
    @Environment(\.appTheme) private var theme
    let reason: String
    let raw: String
    @State private var showData = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(String(localized: "This visualisation could not be shown: \(reason)"), systemImage: "exclamationmark.triangle")
                .font(.system(size: 13))
                .foregroundStyle(theme.textSecondary)
            Button(showData ? String(localized: "Hide data") : String(localized: "Show data")) {
                AnimationManager.animate(.expand) { showData.toggle() }
            }
            .font(.system(size: 13, weight: .medium))
            if showData {
                CodeBlockView(language: "json", code: raw, highlight: false)
                    .transition(AnimationManager.expandTransition)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Component container

struct DynamicComponentView: View {
    @Environment(\.appTheme) private var theme
    let component: UIComponent
    let raw: String

    var body: some View {
        switch component {
        case .text(let md):
            MarkdownView(text: md).smoothAppear()
        case .code(let c):
            VStack(alignment: .leading, spacing: 6) {
                if let title = c.header.title { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textSecondary) }
                CodeBlockView(language: c.language, code: c.code)
            }
            .smoothAppear()
        case .scene3d(let s):
            Scene3DCardView(component: s, raw: raw).smoothAppear()
        case .file(let f):
            FileCardView(file: f, raw: raw)
        case .writing(let w):
            WritingBlockView(writing: w, raw: raw)
        default:
            ComponentCard(component: component, raw: raw)
        }
    }
}

struct ComponentCard: View {
    @Environment(\.appTheme) private var theme
    let component: UIComponent
    let raw: String

    var body: some View {
        let h = component.header
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let title = h.title {
                        Text(title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    if let sub = h.subtitle {
                        Text(sub).font(.system(size: 13)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                ComponentExportMenu(component: component, raw: raw)
            }
            DynamicComponentBody(component: component)
            if let note = h.footnote {
                Text(note).font(.system(size: 12)).foregroundStyle(theme.textTertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hairline))
        .smoothAppear()
    }
}

/// The content of a component without its frame (also used for image/PDF export).
struct DynamicComponentBody: View {
    let component: UIComponent
    var exporting = false

    var body: some View {
        switch component {
        case .table(let t): TableComponentView(table: t, exporting: exporting)
        case .barChart(let b): BarChartComponentView(chart: b, animated: !exporting)
        case .lineChart(let l): LineChartComponentView(chart: l, animated: !exporting)
        case .pieChart(let p): PieChartComponentView(chart: p, animated: !exporting)
        case .statistics(let s): StatisticsComponentView(stats: s)
        case .comparison(let c): ComparisonComponentView(comparison: c)
        case .timeline(let t): TimelineComponentView(timeline: t, exporting: exporting)
        case .map(let m): MapComponentView(map: m)
        case .calculator(let c): CalculatorComponentView(calculator: c)
        case .sources(let s): SourcesComponentView(sources: s)
        case .checklist(let c): ChecklistComponentView(checklist: c)
        case .accordion(let a): AccordionComponentView(accordion: a, exporting: exporting)
        case .form(let f): FormComponentView(form: f)
        case .progress(let p): ProgressComponentView(progress: p, animated: !exporting)
        case .infoCard(let i): InfoCardComponentView(card: i)
        case .text(let md): MarkdownView(text: md)
        case .code(let c): CodeBlockView(language: c.language, code: c.code)
        case .scene3d(let s): Scene3DStaticImage(block: s.block, raw: "")
        case .file(let f): Label(f.name, systemImage: GeneratedFileMaker.symbol(f.format))
        case .writing(let w): Text(w.text).font(.system(size: 15))
        case .quiz(let q): QuizComponentView(quiz: q)
        }
    }
}

private func formatNumber(_ v: Double, unit: String?) -> String {
    let s: String
    if abs(v) >= 10_000 { s = UINumber.compact(v) }
    else if v == v.rounded() { s = String(Int64(v)) }
    else { s = v.formatted(.number.precision(.fractionLength(0...2))) }
    guard let unit, !unit.isEmpty else { return s }
    return unit == "%" ? s + " %" : s + " " + unit
}

// MARK: - Table

struct TableComponentView: View {
    @Environment(\.appTheme) private var theme
    let table: UITable
    var exporting = false
    @State private var sortColumn: Int?
    @State private var ascending = true
    @State private var query = ""
    @State private var showAll = false

    private var rows: [[String]] {
        var r = table.rows
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { r = r.filter { $0.contains { $0.localizedCaseInsensitiveContains(q) } } }
        if let c = sortColumn {
            let numeric = table.numericColumns.contains(c)
            r.sort { a, b in
                let x = c < a.count ? a[c] : "", y = c < b.count ? b[c] : ""
                let less: Bool
                if numeric { less = (UINumber.parse(x) ?? -.infinity) < (UINumber.parse(y) ?? -.infinity) }
                else { less = x.localizedStandardCompare(y) == .orderedAscending }
                return ascending ? less : !less
            }
        }
        return r
    }

    var body: some View {
        let all = rows
        let visible = showAll || exporting ? all : Array(all.prefix(50))
        let numeric = table.numericColumns
        VStack(alignment: .leading, spacing: 10) {
            if table.rows.count > 12 && !exporting {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.textTertiary)
                    TextField(String(localized: "Filter rows"), text: $query).textInputAutocapitalization(.never)
                }
                .font(.system(size: 14))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(theme.surfaceRaised, in: Capsule())
            }
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(table.columns.indices, id: \.self) { c in
                            Button {
                                Haptics.tap()
                                AnimationManager.animate(.quick) {
                                    if sortColumn == c { ascending.toggle() } else { sortColumn = c; ascending = true }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(table.columns[c]).lineLimit(2)
                                    if sortColumn == c { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)) }
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(minWidth: 60, maxWidth: 260, alignment: numeric.contains(c) ? .trailing : .leading)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Sort by \(table.columns[c])"))
                        }
                    }
                    .background(theme.surfaceRaised)
                    ForEach(visible.indices, id: \.self) { r in
                        Rectangle().fill(theme.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            ForEach(table.columns.indices, id: \.self) { c in
                                let cell = c < visible[r].count ? visible[r][c] : ""
                                Text((try? AttributedString(markdown: cell)) ?? AttributedString(cell))
                                    .font(.system(size: 14))
                                    .monospacedDigit()
                                    .frame(minWidth: 60, maxWidth: 260, alignment: numeric.contains(c) ? .trailing : .leading)
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.hairline))
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            if !exporting && all.count > visible.count {
                Button(String(localized: "Show all \(all.count) rows")) { AnimationManager.animate(.expand) { showAll = true } }
                    .font(.system(size: 13, weight: .medium))
            } else if !query.isEmpty {
                Text(String(localized: "\(all.count) of \(table.rows.count) rows")).font(.caption).foregroundStyle(theme.textTertiary)
            }
        }
    }
}

// MARK: - Charts

private struct ChartSelectionLabel: View {
    @Environment(\.appTheme) private var theme
    let text: String?
    var body: some View {
        Text(text ?? String(localized: "Tap the chart for details"))
            .font(.system(size: 12.5, weight: text == nil ? .regular : .medium))
            .foregroundStyle(text == nil ? theme.textTertiary : .primary)
            .contentTransition(.opacity)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(2)
    }
}

struct BarChartComponentView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chart: UIBarChart
    var animated = true
    @State private var built = false
    @State private var selected: String?

    private var horizontal: Bool { chart.orientation == .horizontal }

    private var selectionText: String? {
        guard let selected else { return nil }
        let points = chart.data.filter { $0.label == selected }
        guard !points.isEmpty else { return nil }
        return selected + ": " + points.map { p in
            (p.group.map { $0 + " " } ?? "") + formatNumber(p.value, unit: chart.unit) + (p.note.map { " – " + $0 } ?? "")
        }.joined(separator: ", ")
    }

    var body: some View {
        let groups = Array(Set(chart.data.compactMap(\.group))).sorted()
        let height = horizontal ? min(640, CGFloat(Set(chart.data.map(\.label)).count) * (groups.count > 1 ? 44 : 32) + 24) : 230
        VStack(alignment: .leading, spacing: 8) {
            if animated { ChartSelectionLabel(text: selectionText) }
            Chart {
                ForEach(Array(chart.data.enumerated()), id: \.offset) { i, p in
                    let v = built || !animated ? p.value : 0
                    let dim = selected != nil && selected != p.label
                    if chart.hasGroups {
                        if horizontal {
                            BarMark(x: .value("Value", v), y: .value("Label", p.label))
                                .foregroundStyle(by: .value("Group", p.group ?? ""))
                                .position(by: .value("Group", p.group ?? ""))
                                .opacity(dim ? 0.35 : 1)
                                .cornerRadius(4)
                        } else {
                            BarMark(x: .value("Label", p.label), y: .value("Value", v))
                                .foregroundStyle(by: .value("Group", p.group ?? ""))
                                .position(by: .value("Group", p.group ?? ""))
                                .opacity(dim ? 0.35 : 1)
                                .cornerRadius(4)
                        }
                    } else if horizontal {
                        BarMark(x: .value("Value", v), y: .value("Label", p.label))
                            .foregroundStyle(theme.chartPalette[0].opacity(dim ? 0.35 : 0.9))
                            .cornerRadius(4)
                            .annotation(position: .trailing, alignment: .leading, spacing: 4) {
                                if chart.data.count <= 15 {
                                    Text(formatNumber(p.value, unit: chart.unit)).font(.system(size: 11)).foregroundStyle(theme.textSecondary)
                                }
                            }
                    } else {
                        BarMark(x: .value("Label", p.label), y: .value("Value", v))
                            .foregroundStyle(theme.chartPalette[0].opacity(dim ? 0.35 : 0.9))
                            .cornerRadius(4)
                            .annotation(position: .top, spacing: 3) {
                                if chart.data.count <= 8 {
                                    Text(formatNumber(p.value, unit: chart.unit)).font(.system(size: 10.5)).foregroundStyle(theme.textSecondary)
                                }
                            }
                    }
                }
            }
            .chartForegroundStyleScale(domain: groups, range: Array(theme.chartPalette.prefix(max(1, groups.count))))
            .chartLegend(groups.count > 1 ? .visible : .hidden)
            .chartXSelection(value: horizontal ? .constant(nil) : $selected)
            .chartYSelection(value: horizontal ? $selected : .constant(nil))
            .frame(height: height)
            .onChange(of: selected) { _, new in if new != nil { Haptics.selection() } }
            .accessibilityElement(children: .combine)
        }
        .onAppear {
            guard animated, !built else { return }
            withAnimation(AnimationManager.animation(.build, reduceMotion: reduceMotion).delay(0.05)) { built = true }
        }
    }
}

struct LineChartComponentView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chart: UILineChart
    var animated = true
    @State private var reveal: CGFloat = 0
    @State private var selected: Int?

    private struct Point: Identifiable { let id: Int; let series: String; let x: Int; let y: Double }

    var body: some View {
        let xs = chart.xValues
        let index = Dictionary(xs.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let points: [Point] = chart.series.enumerated().flatMap { si, s in
            s.points.enumerated().compactMap { pi, p in index[p.label].map { Point(id: si * 100_000 + pi, series: s.name, x: $0, y: p.value) } }
        }
        let names = chart.series.map(\.name)
        let multi = chart.series.count > 1
        let showPoints = points.count <= 40
        VStack(alignment: .leading, spacing: 8) {
            if animated {
                ChartSelectionLabel(text: selected.flatMap { i -> String? in
                    guard xs.indices.contains(i) else { return nil }
                    let values = points.filter { $0.x == i }.map { (multi ? $0.series + " " : "") + formatNumber($0.y, unit: chart.unit) }
                    return values.isEmpty ? nil : xs[i] + ": " + values.joined(separator: " · ")
                })
            }
            Chart {
                ForEach(points) { p in
                    if chart.area {
                        AreaMark(x: .value(chart.xLabel ?? "x", p.x), y: .value(chart.yLabel ?? "y", p.y), stacking: .unstacked)
                            .foregroundStyle(by: .value("Series", p.series))
                            .interpolationMethod(.monotone)
                            .opacity(0.22)
                    }
                    LineMark(x: .value(chart.xLabel ?? "x", p.x), y: .value(chart.yLabel ?? "y", p.y))
                        .foregroundStyle(by: .value("Series", p.series))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    if showPoints {
                        PointMark(x: .value(chart.xLabel ?? "x", p.x), y: .value(chart.yLabel ?? "y", p.y))
                            .foregroundStyle(by: .value("Series", p.series))
                            .symbolSize(18)
                    }
                }
                if let selected, xs.indices.contains(selected) {
                    RuleMark(x: .value("Selected", selected))
                        .foregroundStyle(theme.textTertiary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartForegroundStyleScale(domain: names, range: Array(theme.chartPalette.prefix(max(1, names.count))))
            .chartLegend(multi ? .visible : .hidden)
            .chartYScale(domain: .automatic(includesZero: chart.area))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: min(6, max(2, xs.count)))) { value in
                    AxisGridLine().foregroundStyle(theme.hairline)
                    AxisValueLabel {
                        if let i = value.as(Int.self), xs.indices.contains(i) { Text(xs[i]).font(.system(size: 10)) }
                    }
                }
            }
            .chartXSelection(value: $selected)
            .frame(height: 220)
            .mask(alignment: .leading) {
                GeometryReader { geo in Rectangle().frame(width: geo.size.width * (animated ? reveal : 1)) }
            }
            .onChange(of: selected) { _, new in if new != nil { Haptics.selection() } }
        }
        .onAppear {
            guard animated, reveal == 0 else { return }
            if reduceMotion { reveal = 1 } else { withAnimation(.easeOut(duration: 0.45)) { reveal = 1 } }
        }
    }
}

struct PieChartComponentView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chart: UIPieChart
    var animated = true
    @State private var built = false
    @State private var angle: Double?
    @State private var selectedIndex: Int?

    var body: some View {
        let total = max(chart.total, .leastNonzeroMagnitude)
        let labels = chart.data.map(\.label)
        let palette = chart.data.indices.map { theme.chartPalette[$0 % theme.chartPalette.count] }
        VStack(alignment: .leading, spacing: 12) {
            Chart {
                ForEach(Array(chart.data.enumerated()), id: \.offset) { i, p in
                    SectorMark(angle: .value("Value", p.value), innerRadius: .ratio(0.62), angularInset: 1.5)
                        .cornerRadius(3)
                        .foregroundStyle(by: .value("Label", p.label))
                        .opacity(selectedIndex == nil || selectedIndex == i ? 1 : 0.35)
                }
            }
            .chartForegroundStyleScale(domain: labels, range: palette)
            .chartLegend(.hidden)
            .chartAngleSelection(value: $angle)
            .chartBackground { proxy in
                GeometryReader { geo in
                    if let frame = proxy.plotFrame.map({ geo[$0] }) {
                        VStack(spacing: 2) {
                            if let i = selectedIndex, chart.data.indices.contains(i) {
                                Text(chart.data[i].label).font(.system(size: 12)).foregroundStyle(theme.textSecondary).lineLimit(1)
                                Text(percent(chart.data[i].value / total)).font(.system(size: 20, weight: .semibold, design: .rounded))
                            } else {
                                Text(String(localized: "Total")).font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                                Text(formatNumber(chart.total, unit: chart.unit)).font(.system(size: 18, weight: .semibold, design: .rounded))
                            }
                        }
                        .frame(width: frame.width * 0.55)
                        .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
            .frame(height: 220)
            .scaleEffect(built || !animated ? 1 : 0.88)
            .opacity(built || !animated ? 1 : 0)
            .onChange(of: angle) { _, a in
                guard let a else { return }
                var acc = 0.0
                for (i, p) in chart.data.enumerated() {
                    acc += p.value
                    if a <= acc { if selectedIndex != i { Haptics.selection() }; selectedIndex = i; return }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(chart.data.enumerated()), id: \.offset) { i, p in
                    Button {
                        AnimationManager.animate(.quick) { selectedIndex = selectedIndex == i ? nil : i }
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(palette[i]).frame(width: 9, height: 9)
                            Text(p.label).font(.system(size: 14)).lineLimit(2)
                            Spacer(minLength: 8)
                            Text(formatNumber(p.value, unit: chart.unit)).font(.system(size: 13)).foregroundStyle(theme.textSecondary).monospacedDigit()
                            Text(percent(p.value / total)).font(.system(size: 13, weight: .medium)).monospacedDigit().frame(minWidth: 46, alignment: .trailing)
                        }
                        .opacity(selectedIndex == nil || selectedIndex == i ? 1 : 0.45)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            guard animated, !built else { return }
            withAnimation(AnimationManager.animation(.build, reduceMotion: reduceMotion)) { built = true }
        }
    }

    private func percent(_ f: Double) -> String { (f * 100).formatted(.number.precision(.fractionLength(0...1))) + " %" }
}

// MARK: - Statistics, comparison, timeline

struct StatisticsComponentView: View {
    @Environment(\.appTheme) private var theme
    let stats: UIStatistics

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(Array(stats.items.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.label).font(.system(size: 12.5)).foregroundStyle(theme.textSecondary).lineLimit(2)
                    Text(s.value).font(.system(size: 24, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
                    if let delta = s.delta {
                        HStack(spacing: 3) {
                            if let t = s.trend, t != .neutral { Image(systemName: t == .up ? "arrow.up.right" : "arrow.down.right") }
                            Text(delta)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(s.trend == .up ? theme.positive : s.trend == .down ? theme.negative : theme.textSecondary)
                    }
                    if let note = s.note { Text(note).font(.system(size: 11.5)).foregroundStyle(theme.textTertiary).lineLimit(3) }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surfaceRaised.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

struct ComparisonComponentView: View {
    @Environment(\.appTheme) private var theme
    let comparison: UIComparison

    @ViewBuilder
    private func value(_ s: String) -> some View {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if ["✓", "✔", "yes", "ja", "true"].contains(t) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.positive)
        } else if ["✗", "✘", "no", "nein", "false", "—", "-"].contains(t) {
            Image(systemName: "minus.circle").foregroundStyle(theme.textTertiary)
        } else {
            Text(s).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(comparison.items.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 3) {
                            if comparison.highlight == i {
                                Text(String(localized: "Recommended")).font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(theme.accent.opacity(0.18), in: Capsule())
                            }
                            Text(comparison.items[i]).font(.system(size: 14, weight: .semibold)).lineLimit(3)
                        }
                        .frame(width: 150, alignment: .leading)
                        .padding(10)
                        .background(comparison.highlight == i ? theme.accent.opacity(0.08) : .clear)
                    }
                }
                ForEach(comparison.rows.indices, id: \.self) { r in
                    Rectangle().fill(theme.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(comparison.rows[r].label).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.textSecondary)
                            .frame(width: 110, alignment: .leading).padding(10)
                        ForEach(comparison.items.indices, id: \.self) { i in
                            value(i < comparison.rows[r].values.count ? comparison.rows[r].values[i] : "")
                                .frame(width: 150, alignment: .leading)
                                .padding(10)
                                .background(comparison.highlight == i ? theme.accent.opacity(0.08) : .clear)
                        }
                    }
                }
            }
        }
    }
}

struct TimelineComponentView: View {
    @Environment(\.appTheme) private var theme
    let timeline: UITimeline
    var exporting = false
    @State private var showAll = false

    var body: some View {
        let events = showAll || exporting ? timeline.events : Array(timeline.events.prefix(8))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(events.enumerated()), id: \.offset) { i, e in
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        Circle().fill(theme.accent).frame(width: 9, height: 9).padding(.top, 5)
                        if i < events.count - 1 { Rectangle().fill(theme.hairline).frame(width: 2).frame(maxHeight: .infinity) }
                    }
                    .frame(width: 10)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(e.date).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(theme.accent)
                        Text(e.title).font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        if let d = e.detail {
                            Text(d).font(.system(size: 13.5)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 14)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if !exporting && timeline.events.count > events.count {
                Button(String(localized: "Show all \(timeline.events.count) events")) { AnimationManager.animate(.expand) { showAll = true } }
                    .font(.system(size: 13, weight: .medium))
            }
        }
    }
}

// MARK: - Map

struct MapComponentView: View {
    @Environment(\.appTheme) private var theme
    let map: UIMap
    @State private var selected: Int?
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Map(position: $position, selection: $selected) {
                ForEach(Array(map.places.enumerated()), id: \.offset) { i, p in
                    Marker(p.name, coordinate: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude))
                        .tint(theme.accent)
                        .tag(i)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: selected) { _, i in
                guard let i, map.places.indices.contains(i) else { return }
                Haptics.selection()
            }
            let list = map.places.prefix(12)
            ForEach(Array(list.enumerated()), id: \.offset) { i, p in
                Button {
                    selected = i
                    AnimationManager.animate(.drawer) {
                        position = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude),
                                                              span: MKCoordinateSpan(latitudeDelta: 2, longitudeDelta: 2)))
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(selected == i ? theme.accent : theme.textTertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).font(.system(size: 14, weight: .medium))
                            if let d = p.detail { Text(d).font(.system(size: 12.5)).foregroundStyle(theme.textSecondary).lineLimit(2) }
                        }
                        Spacer(minLength: 6)
                        if let v = p.value { Text(formatNumber(v, unit: map.unit)).font(.system(size: 13)).monospacedDigit() }
                    }
                }
                .buttonStyle(.plain)
            }
            if map.places.count > list.count {
                Text(String(localized: "\(map.places.count - list.count) more places on the map"))
                    .font(.caption).foregroundStyle(theme.textTertiary)
            }
        }
    }
}

// MARK: - Calculator

struct CalculatorComponentView: View {
    @Environment(\.appTheme) private var theme
    let calculator: UICalculator
    @State private var values: [String: Double] = [:]

    private func binding(_ input: UICalculator.Input) -> Binding<Double> {
        Binding(get: { values[input.id] ?? input.value }, set: { values[input.id] = $0 })
    }

    var body: some View {
        let current = Dictionary(uniqueKeysWithValues: calculator.inputs.map { ($0.id, values[$0.id] ?? $0.value) })
        let results = calculator.evaluate(current)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(calculator.inputs.enumerated()), id: \.offset) { _, input in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(input.label).font(.system(size: 14))
                        Spacer()
                        TextField("", value: binding(input), format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.system(size: 15, weight: .medium).monospacedDigit())
                            .frame(maxWidth: 120)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        if let unit = input.unit { Text(unit).font(.system(size: 13)).foregroundStyle(theme.textSecondary) }
                    }
                    if let min = input.min, let max = input.max, max > min {
                        Slider(value: binding(input), in: min...max, step: input.step ?? Swift.max((max - min) / 100, .leastNonzeroMagnitude))
                            .tint(theme.accent)
                    }
                }
            }
            Rectangle().fill(theme.hairline).frame(height: 1)
            ForEach(Array(calculator.outputs.enumerated()), id: \.offset) { i, output in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(output.label).font(.system(size: 14)).foregroundStyle(theme.textSecondary)
                        Text(output.formula.source).font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.textTertiary).lineLimit(1)
                    }
                    Spacer()
                    Text(results[i].map { $0.formatted(.number.precision(.fractionLength(0...output.decimals))) } ?? "–")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .motion(.quick, value: results[i])
                    if let unit = output.unit { Text(unit).font(.system(size: 14)).foregroundStyle(theme.textSecondary) }
                }
            }
            if let chart = calculator.chart {
                CalculatorChartView(chart: chart, values: calculator.variables(current))
            }
        }
    }
}

// MARK: - Sources

struct SourcesComponentView: View {
    @Environment(\.appTheme) private var theme
    let sources: UISources

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(sources.sources.enumerated()), id: \.offset) { i, s in
                SourceLinkRow(number: s.id ?? String(i + 1), title: s.title, url: s.url, publisher: s.publisher,
                              published: s.published, accessed: s.accessed, badge: s.quality.map(qualityTitle), note: s.note)
            }
        }
    }

    private func qualityTitle(_ q: UISource.Quality) -> String {
        switch q {
        case .high: return String(localized: "High reliability")
        case .medium: return String(localized: "Medium reliability")
        case .low: return String(localized: "Low reliability")
        }
    }
}

/// Clickable source row used by source cards and DeepSearch.
struct SourceLinkRow: View {
    @Environment(\.appTheme) private var theme
    let number: String
    let title: String
    let url: URL
    var publisher: String?
    var published: String?
    var accessed: String?
    var badge: String?
    var note: String?

    var body: some View {
        Link(destination: url) {
            HStack(alignment: .top, spacing: 10) {
                Text(number)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 22, minHeight: 22)
                    .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                    let meta = [publisher ?? url.host, published.map { String(localized: "published \($0)") }, accessed.map { String(localized: "retrieved \($0)") }]
                        .compactMap { $0 }.joined(separator: " · ")
                    Text(meta).font(.system(size: 12)).foregroundStyle(theme.textSecondary).lineLimit(2)
                    if let badge {
                        Text(badge).font(.system(size: 10.5, weight: .medium)).foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(theme.surfaceRaised, in: Capsule())
                    }
                    if let note { Text(note).font(.system(size: 12)).foregroundStyle(theme.textTertiary).lineLimit(3) }
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint(url.host ?? "")
    }
}

// MARK: - Checklist, accordion, form, progress, info card

struct ChecklistComponentView: View {
    @Environment(\.appTheme) private var theme
    let checklist: UIChecklist
    @State private var checked: [Bool] = []

    private var storageKey: String {
        "smartui.checklist." + String(TextAnalysis.fnv1a(checklist.items.map(\.text).joined(separator: "|")), radix: 36)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(checklist.items.enumerated()), id: \.offset) { i, item in
                let on = i < checked.count ? checked[i] : item.checked
                Button {
                    Haptics.tap()
                    if checked.count != checklist.items.count { checked = checklist.items.map(\.checked) }
                    AnimationManager.animate(.quick) { checked[i].toggle() }
                    UserDefaults.standard.set(checked, forKey: storageKey)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? theme.accent : theme.textTertiary)
                            .contentTransition(.symbolEffect(.replace))
                        Text(item.text).font(.system(size: 15)).strikethrough(on, color: theme.textTertiary)
                            .foregroundStyle(on ? theme.textSecondary : .primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            let done = (checked.isEmpty ? checklist.items.map(\.checked) : checked).filter { $0 }.count
            Text(String(localized: "\(done) of \(checklist.items.count) done")).font(.caption).foregroundStyle(theme.textTertiary).padding(.top, 4)
        }
        .onAppear {
            if let saved = UserDefaults.standard.array(forKey: storageKey) as? [Bool], saved.count == checklist.items.count { checked = saved }
            else { checked = checklist.items.map(\.checked) }
        }
    }
}

struct AccordionComponentView: View {
    @Environment(\.appTheme) private var theme
    let accordion: UIAccordion
    var exporting = false
    @State private var open: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(accordion.sections.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rectangle().fill(theme.hairline).frame(height: 1) }
                Button {
                    Haptics.tap()
                    AnimationManager.animate(.expand) { if open.contains(i) { open.remove(i) } else { open.insert(i) } }
                } label: {
                    HStack {
                        Text(s.title).font(.system(size: 15, weight: .medium)).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.textTertiary)
                            .rotationEffect(.degrees(open.contains(i) || exporting ? 90 : 0))
                    }
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open.contains(i) || exporting {
                    MarkdownView(text: s.markdown)
                        .padding(.bottom, 12)
                        .transition(AnimationManager.expandTransition)
                }
            }
        }
    }
}

struct FormComponentView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicUISubmit) private var submit
    let form: UIForm
    @State private var values: [String: String] = [:]
    @State private var toggles: [String: Bool] = [:]
    @State private var dates: [String: Date] = [:]
    @State private var sent = false

    private func text(_ id: String) -> Binding<String> { Binding(get: { values[id] ?? "" }, set: { values[id] = $0 }) }

    private var missingRequired: Bool {
        form.fields.contains { $0.required && $0.kind != .toggle && (values[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty && $0.kind != .date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(form.fields.enumerated()), id: \.offset) { _, f in
                switch f.kind {
                case .toggle:
                    Toggle(f.label, isOn: Binding(get: { toggles[f.id] ?? false }, set: { toggles[f.id] = $0 })).font(.system(size: 15))
                case .choice:
                    HStack {
                        Text(f.label).font(.system(size: 15))
                        Spacer()
                        Picker(f.label, selection: text(f.id)) {
                            Text(String(localized: "Choose")).tag("")
                            ForEach(f.options, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                case .date:
                    DatePicker(f.label, selection: Binding(get: { dates[f.id] ?? Date() }, set: { dates[f.id] = $0 }), displayedComponents: .date)
                        .font(.system(size: 15))
                case .text, .number:
                    VStack(alignment: .leading, spacing: 4) {
                        Text(f.label + (f.required ? " *" : "")).font(.system(size: 13)).foregroundStyle(theme.textSecondary)
                        TextField(f.placeholder ?? "", text: text(f.id))
                            .keyboardType(f.kind == .number ? .decimalPad : .default)
                            .font(.system(size: 15))
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            Button {
                guard let submit else { return }
                var all = values
                for (k, v) in toggles { all[k] = v ? String(localized: "yes") : String(localized: "no") }
                for (k, v) in dates { all[k] = v.formatted(date: .abbreviated, time: .omitted) }
                for f in form.fields where f.kind == .toggle && all[f.id] == nil { all[f.id] = String(localized: "no") }
                Haptics.success()
                submit(form.message(values: all))
                AnimationManager.animate(.quick) { sent = true }
            } label: {
                Label(sent ? String(localized: "Sent") : (form.submitLabel ?? String(localized: "Send")),
                      systemImage: sent ? "checkmark" : "arrow.up")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.primaryPill)
            .disabled(submit == nil || missingRequired || sent)
        }
    }
}

struct ProgressComponentView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: UIProgressList
    var animated = true
    @State private var built = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(progress.items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.label).font(.system(size: 14))
                        Spacer()
                        Text(item.valueText ?? (item.fraction * 100).formatted(.number.precision(.fractionLength(0))) + " %")
                            .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(theme.textSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.surfaceRaised)
                            Capsule().fill(theme.accent).frame(width: geo.size.width * (built || !animated ? item.fraction : 0))
                        }
                    }
                    .frame(height: 7)
                }
            }
        }
        .onAppear {
            guard animated, !built else { return }
            withAnimation(AnimationManager.animation(.build, reduceMotion: reduceMotion)) { built = true }
        }
    }
}

struct InfoCardComponentView: View {
    @Environment(\.appTheme) private var theme
    let card: UIInfoCard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let badge = card.badge {
                Text(badge).font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(theme.accent.opacity(0.16), in: Capsule())
            }
            if !card.fields.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    ForEach(Array(card.fields.enumerated()), id: \.offset) { _, f in
                        GridRow(alignment: .firstTextBaseline) {
                            Text(f.label).font(.system(size: 13)).foregroundStyle(theme.textSecondary)
                            Text(f.value).font(.system(size: 14.5)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if let md = card.markdown { MarkdownView(text: md) }
        }
    }
}

// MARK: - Export

struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum DynamicExport {
    static func write(_ data: Data, name: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    @MainActor
    static func renderer<V: View>(_ view: V, theme: AppTheme, scheme: ColorScheme, width: CGFloat = 640) -> ImageRenderer<some View> {
        let content = view
            .environment(\.appTheme, theme)
            .environment(\.colorScheme, scheme)
            .frame(width: width)
            .padding(24)
            .background(theme.pageBackground)
        let r = ImageRenderer(content: content)
        r.scale = 3
        return r
    }

    @MainActor
    static func png<V: View>(_ view: V, theme: AppTheme, scheme: ColorScheme) -> Data? {
        renderer(view, theme: theme, scheme: scheme).uiImage?.pngData()
    }

    @MainActor
    static func pdf<V: View>(_ view: V, theme: AppTheme, scheme: ColorScheme) -> Data? {
        let r = renderer(view, theme: theme, scheme: scheme)
        let data = NSMutableData()
        r.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
        }
        return data.length > 0 ? data as Data : nil
    }
}

struct ComponentExportMenu: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let component: UIComponent
    let raw: String
    @State private var file: ExportFile?
    @State private var copied = false

    private var snapshot: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let t = component.header.title { Text(t).font(.system(size: 18, weight: .semibold)) }
            if let s = component.header.subtitle { Text(s).font(.system(size: 13)).foregroundStyle(theme.textSecondary) }
            DynamicComponentBody(component: component, exporting: true)
            if let n = component.header.footnote { Text(n).font(.system(size: 12)).foregroundStyle(theme.textTertiary) }
            Text("SmartCode").font(.system(size: 10)).foregroundStyle(theme.textTertiary)
        }
    }

    private var canRender: Bool {
        if case .map = component { return false }
        if case .form = component { return false }
        return true
    }

    var body: some View {
        Menu {
            Button { copy() } label: { Label(String(localized: "Copy"), systemImage: "doc.on.doc") }
            if let t = UIExport.tabular(component) {
                Section(String(localized: "Download")) {
                    Button { share(Data(UIExport.csv(t).utf8), "csv") } label: { Label("CSV", systemImage: "tablecells") }
                    Button { share(UIExport.xlsx(t, sheetName: component.header.title ?? "SmartCode"), "xlsx") } label: {
                        Label("Excel", systemImage: "tablecells.badge.ellipsis")
                    }
                }
            }
            Section {
                if canRender {
                    Button { if let d = DynamicExport.png(snapshot, theme: theme, scheme: scheme) { share(d, "png") } } label: {
                        Label(String(localized: "Image"), systemImage: "photo")
                    }
                    Button { if let d = DynamicExport.pdf(snapshot, theme: theme, scheme: scheme) { share(d, "pdf") } } label: {
                        Label("PDF", systemImage: "doc.richtext")
                    }
                }
                Button { share(Data(UIExport.markdown(component).utf8), "md") } label: { Label("Markdown", systemImage: "text.alignleft") }
                Button { share(Data(prettyJSON.utf8), "json") } label: { Label("JSON", systemImage: "curlybraces") }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(String(localized: "Share and export"))
        .sheet(item: $file) { f in ActivityShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
    }

    private var prettyJSON: String {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return raw }
        return s
    }

    private func copy() {
        UIPasteboard.general.string = UIExport.markdown(component)
        Haptics.tap()
        AnimationManager.animate(.quick) { copied = true }
        Task { try? await Task.sleep(nanoseconds: 1_400_000_000); AnimationManager.animate(.quick) { copied = false } }
    }

    private func share(_ data: Data, _ ext: String) {
        guard let url = DynamicExport.write(data, name: UIExport.fileName(component, ext: ext)) else { return }
        file = ExportFile(url: url)
    }
}
