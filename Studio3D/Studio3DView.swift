import SwiftUI
import PhotosUI
import SmartCodeKit

/// SmartCode 3D Studio: Blender-inspired workspace (viewport, outliner, properties, materials,
/// lights, timeline, versions) in a calm, touch-first layout.
struct Studio3DView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AppState.self) private var app
    let sceneID: String
    var viewerMode = false
    @State private var model: Studio3DModel?
    @State private var panel: Panel? = .objects
    @State private var exports = Scene3DExportState()
    @State private var showVersions = false
    @State private var renaming: Scene3DObject?
    @State private var renameText = ""

    enum Panel: String, CaseIterable, Identifiable {
        case objects, properties, add, world, timeline
        var id: String { rawValue }
        var title: String {
            switch self {
            case .objects: return String(localized: "Objects")
            case .properties: return String(localized: "Properties")
            case .add: return String(localized: "Add")
            case .world: return String(localized: "Light")
            case .timeline: return String(localized: "Timeline")
            }
        }
        var symbol: String {
            switch self {
            case .objects: return "list.bullet.indent"
            case .properties: return "slider.horizontal.3"
            case .add: return "plus.square"
            case .world: return "sun.max"
            case .timeline: return "timeline.selection"
            }
        }
    }

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.pageBackground.ignoresSafeArea())
        .onAppear(perform: load)
        .onDisappear { model?.playing = false; model?.saveVersion() }
    }

    private func load() {
        guard model == nil else { return }
        let store = Scene3DStore.shared
        guard let doc = store.working(sceneID) ?? store.latest(sceneID) else { return }
        let quality = Scene3DQuality(rawValue: app.settings.data.scene3DQuality ?? "") ?? .medium
        let m = Studio3DModel(document: doc, version: store.latestVersion(sceneID), readOnly: false, quality: quality)
        if store.working(sceneID) != nil { m.markDirty() }
        m.renderMode = viewerMode ? .realistic : .material
        model = m
        if viewerMode { panel = nil }
    }

    @ViewBuilder
    private func content(_ model: Studio3DModel) -> some View {
        let wide = sizeClass == .regular
        ZStack {
            Scene3DViewport(model: model, editing: !viewerMode)
                .ignoresSafeArea()
                .accessibilityIdentifier("studioViewport")
            VStack(spacing: 0) {
                topBar(model)
                HStack(alignment: .top) {
                    if !viewerMode { toolBar(model) }
                    Spacer()
                    viewBar(model)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                Spacer()
                if !viewerMode && !wide { bottomPanel(model) }
                if viewerMode && model.duration > 0 { playbackBar(model).padding(12) }
            }
            if !viewerMode && wide {
                HStack {
                    Spacer()
                    sidePanel(model)
                        .frame(width: 360)
                        .padding(.top, 70)
                        .padding([.trailing, .bottom], 12)
                }
            }
        }
        .sheet(isPresented: $showVersions) { VersionsSheet(model: model) }
        .sheet(item: Binding(get: { exports.shareURL }, set: { exports.shareURL = $0 })) { f in ActivityShareSheet(items: [f.url]) }
        .fullScreenCover(item: Binding(get: { exports.arURL }, set: { exports.arURL = $0 })) { f in Scene3DARPreview(url: f.url).ignoresSafeArea() }
        .alert(String(localized: "Export failed"), isPresented: Binding(get: { exports.error != nil }, set: { if !$0 { exports.error = nil } })) {
            Button("OK") { exports.error = nil }
        } message: { Text(exports.error ?? "") }
        .alert(String(localized: "Rename"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(String(localized: "Name"), text: $renameText)
            Button(String(localized: "Save")) { if let r = renaming { model.rename(r.id, renameText) }; renaming = nil }
            Button(String(localized: "Cancel"), role: .cancel) { renaming = nil }
        }
    }

    // MARK: Bars

    private func topBar(_ model: Studio3DModel) -> some View {
        HStack(spacing: 14) {
            Button { model.saveVersion(); dismiss() } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)) }
                .accessibilityLabel(String(localized: "Close"))
                .accessibilityIdentifier("closeStudio")
            VStack(alignment: .leading, spacing: 0) {
                Text(model.doc.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(String(localized: "Version \(model.loadedVersion)") + (model.dirty ? " · " + String(localized: "edited") : ""))
                    .font(.caption2).foregroundStyle(theme.textSecondary)
            }
            Spacer()
            if !viewerMode {
                Button { model.undo(); Haptics.tap() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.canUndo).accessibilityLabel(String(localized: "Undo"))
                Button { model.redo(); Haptics.tap() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.canRedo).accessibilityLabel(String(localized: "Redo"))
            }
            if Scene3DARPreview.isSupported {
                Button { exports.openAR(model.doc) } label: { Image(systemName: "arkit") }.accessibilityLabel(String(localized: "View in AR"))
            }
            Scene3DExportMenu(doc: model.doc, mode: model.renderMode == .wireframe ? .material : model.renderMode, state: exports)
            Menu {
                Button { showVersions = true } label: { Label(String(localized: "Versions"), systemImage: "clock.arrow.circlepath") }
                Button { if let n = model.saveVersion(note: String(localized: "Saved manually")) { _ = n; Haptics.success() } } label: {
                    Label(String(localized: "Save version"), systemImage: "square.and.arrow.down.on.square")
                }
                .disabled(!model.dirty)
                Picker(String(localized: "Detail"), selection: Binding(get: { model.quality }, set: { model.quality = $0; app.settings.data.scene3DQuality = $0.rawValue })) {
                    ForEach(Scene3DQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassSurface(cornerRadius: 22)
        .padding(.horizontal, 12)
    }

    private func toolBar(_ model: Studio3DModel) -> some View {
        VStack(spacing: 4) {
            ForEach(Studio3DModel.Tool.allCases) { tool in
                Button {
                    model.tool = tool
                    Haptics.selection()
                } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 40, height: 40)
                        .background(model.tool == tool ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
            }
            Divider().frame(width: 28)
            Button { model.snapping.toggle(); Haptics.selection() } label: {
                Image(systemName: "squareshape.split.3x3")
                    .frame(width: 40, height: 40)
                    .background(model.snapping ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .accessibilityLabel(String(localized: "Snap to grid"))
            Button { model.requestCamera(.frame) } label: { Image(systemName: "scope").frame(width: 40, height: 40) }
                .accessibilityLabel(String(localized: "Frame selection"))
        }
        .foregroundStyle(.primary)
        .padding(4)
        .glassSurface(cornerRadius: 16)
    }

    private func viewBar(_ model: Studio3DModel) -> some View {
        VStack(spacing: 4) {
            Menu {
                Picker(String(localized: "Shading"), selection: Binding(get: { model.renderMode }, set: { model.renderMode = $0 })) {
                    ForEach(Scene3DRenderMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            } label: { Image(systemName: model.renderMode.symbol).frame(width: 40, height: 40) }
                .accessibilityLabel(String(localized: "Shading: \(model.renderMode.title)"))
            Menu {
                Toggle(String(localized: "Orthographic"), isOn: Binding(get: { model.orthographic }, set: { model.orthographic = $0 }))
                Button(String(localized: "Front")) { model.requestCamera(.front) }
                Button(String(localized: "Back")) { model.requestCamera(.back) }
                Button(String(localized: "Right")) { model.requestCamera(.right) }
                Button(String(localized: "Left")) { model.requestCamera(.left) }
                Button(String(localized: "Top")) { model.requestCamera(.top) }
                Button(String(localized: "Perspective")) { model.requestCamera(.perspective) }
            } label: { Image(systemName: model.orthographic ? "square.grid.3x3" : "camera").frame(width: 40, height: 40) }
                .accessibilityLabel(String(localized: "Camera"))
        }
        .foregroundStyle(.primary)
        .padding(4)
        .glassSurface(cornerRadius: 16)
    }

    private func playbackBar(_ model: Studio3DModel) -> some View {
        HStack(spacing: 12) {
            Button { model.playing.toggle(); Haptics.tap() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill") }
            Slider(value: Binding(get: { min(model.time, model.duration) }, set: { model.playing = false; model.time = $0 }), in: 0...max(0.1, model.duration))
            Text(String(format: "%.1f s", model.time)).font(.caption.monospacedDigit()).frame(width: 48)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassSurface(cornerRadius: 20)
    }

    // MARK: Panels

    private func bottomPanel(_ model: Studio3DModel) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(Panel.allCases) { p in
                    Button {
                        AnimationManager.animate(.quick) { panel = panel == p ? nil : p }
                        Haptics.selection()
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: p.symbol).font(.system(size: 15, weight: .medium))
                            Text(p.title).font(.system(size: 10, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(panel == p ? Color.accentColor : .primary)
                    }
                    .accessibilityIdentifier("studioPanel-\(p.rawValue)")
                }
            }
            .padding(.horizontal, 6)
            if let panel {
                Divider()
                ScrollView { panelContent(panel, model).padding(14) }
                    .frame(height: panel == .timeline ? 210 : 300)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .glassSurface(cornerRadius: 24)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private func sidePanel(_ model: Studio3DModel) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { panel ?? .objects }, set: { panel = $0 })) {
                ForEach(Panel.allCases) { Image(systemName: $0.symbol).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(10)
            Divider()
            ScrollView { panelContent(panel ?? .objects, model).padding(14) }
        }
        .glassSurface(cornerRadius: 22)
    }

    @ViewBuilder
    private func panelContent(_ p: Panel, _ model: Studio3DModel) -> some View {
        switch p {
        case .objects: OutlinerPanel(model: model, rename: { renaming = $0; renameText = $0.displayName })
        case .properties: PropertiesPanel(model: model)
        case .add: AddPanel(model: model)
        case .world: WorldPanel(model: model)
        case .timeline: TimelinePanel(model: model)
        }
    }
}

// MARK: - Outliner

struct OutlinerPanel: View {
    @Environment(\.appTheme) private var theme
    let model: Studio3DModel
    let rename: (Scene3DObject) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "\(model.doc.objects.count) objects")).font(.caption).foregroundStyle(theme.textSecondary)
                Spacer()
                Button(model.multiSelect ? String(localized: "Done") : String(localized: "Select several")) {
                    model.multiSelect.toggle()
                    model.multiSelection = model.multiSelect ? Set(model.selection.map { [$0] } ?? []) : []
                }
                .font(.caption.weight(.semibold))
            }
            if !model.layers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.layers, id: \.self) { layer in
                            let hidden = model.hiddenLayers.contains(layer)
                            Button {
                                if hidden { model.hiddenLayers.remove(layer) } else { model.hiddenLayers.insert(layer) }
                            } label: {
                                Label(layer, systemImage: hidden ? "eye.slash" : "eye")
                                    .font(.caption)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(theme.surfaceRaised, in: Capsule())
                                    .opacity(hidden ? 0.5 : 1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            actions
            let list = rows
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(list.indices, id: \.self) { i in row(list[i].0, depth: list[i].1) }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 16) {
            Button { model.duplicateSelection() } label: { Label(String(localized: "Duplicate"), systemImage: "plus.square.on.square") }
                .disabled(model.selection == nil)
            Button(role: .destructive) { model.deleteSelection(); Haptics.warning() } label: { Label(String(localized: "Delete"), systemImage: "trash") }
                .disabled(model.selection == nil && model.multiSelection.isEmpty)
            if model.multiSelect {
                Button { model.groupSelection() } label: { Label(String(localized: "Group"), systemImage: "square.on.square.dashed") }
                    .disabled(model.multiSelection.count < 2)
            }
            if let s = model.selected {
                Button { rename(s) } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
            }
        }
        .labelStyle(.iconOnly)
        .font(.system(size: 17))
    }

    /// Depth-first tree (children under their group).
    private var rows: [(Scene3DObject, Int)] {
        var out: [(Scene3DObject, Int)] = []
        let byParent = Dictionary(grouping: model.doc.objects, by: { $0.parent ?? "" })
        func walk(_ parent: String, _ depth: Int) {
            for o in byParent[parent] ?? [] {
                out.append((o, depth))
                if out.count > 2_000 { return }
                walk(o.id, depth + 1)
            }
        }
        walk("", 0)
        return out
    }

    private func row(_ o: Scene3DObject, depth: Int) -> some View {
        let selected = model.selection == o.id || model.multiSelection.contains(o.id)
        return HStack(spacing: 8) {
            if model.multiSelect { Image(systemName: model.multiSelection.contains(o.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.accentColor) }
            Image(systemName: icon(o)).font(.system(size: 13)).foregroundStyle(theme.textSecondary).frame(width: 18)
            Text(o.displayName).font(.system(size: 14)).lineLimit(1)
            if o.generator != nil { Image(systemName: "wand.and.stars").font(.system(size: 10)).foregroundStyle(theme.textTertiary) }
            Spacer()
            Button {
                model.commit { doc in if let i = doc.index(of: o.id) { doc.objects[i].visible = !(doc.objects[i].visible ?? true) } }
            } label: { Image(systemName: o.isVisible ? "eye" : "eye.slash").font(.system(size: 13)).foregroundStyle(theme.textTertiary) }
                .buttonStyle(.plain)
                .accessibilityLabel(o.isVisible ? String(localized: "Hide") : String(localized: "Show"))
        }
        .padding(.leading, CGFloat(depth) * 14)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(selected ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { model.select(o.id); Haptics.selection() }
    }

    private func icon(_ o: Scene3DObject) -> String {
        if let g = Scene3DGenerators.kind(o.generator) { return g.symbol }
        switch o.type {
        case .group: return "folder"
        case .sphere: return "circle"
        case .cylinder, .tube: return "cylinder"
        case .cone, .pyramid: return "triangle"
        case .plane: return "square"
        case .torus: return "circle.circle"
        case .capsule: return "capsule"
        case .mesh: return "cube.transparent"
        default: return "cube"
        }
    }
}

// MARK: - Properties

struct PropertiesPanel: View {
    @Environment(\.appTheme) private var theme
    let model: Studio3DModel

    var body: some View {
        if let o = model.selected {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(o.displayName).font(.headline)
                    Spacer()
                    Text(o.type.title).font(.caption).foregroundStyle(theme.textSecondary)
                }
                section(String(localized: "Transform")) {
                    vectorRow(String(localized: "Position"), o.positionVector, step: 0.1) { v in set(o.id) { $0.position = [v.x, v.y, v.z] } }
                    vectorRow(String(localized: "Rotation °"), o.rotationVector, step: 15) { v in set(o.id) { $0.rotation = [v.x, v.y, v.z] } }
                    vectorRow(String(localized: "Scale"), o.scaleVector, step: 0.1) { v in set(o.id) { $0.scale = [v.x, v.y, v.z] } }
                }
                if o.type != .group, let size = o.size, !size.isEmpty {
                    section(String(localized: "Dimensions")) {
                        HStack {
                            ForEach(size.indices, id: \.self) { i in
                                NumberField(value: size[i], step: 0.1) { v in set(o.id) { var s = $0.size ?? []; if i < s.count { s[i] = max(0.001, v) }; $0.size = s } }
                            }
                        }
                    }
                }
                if o.type != .group { materialSection(o) }
                if let gen = Scene3DGenerators.kind(o.generator) { generatorSection(o, gen) }
            }
        } else {
            Text(String(localized: "Tap an object in the view or in the object list."))
                .font(.callout).foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func set(_ id: String, _ change: @escaping (inout Scene3DObject) -> Void) {
        model.commit { doc in if let i = doc.index(of: id) { change(&doc.objects[i]) } }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textTertiary)
            content()
        }
    }

    private func vectorRow(_ label: String, _ v: SIMD3<Double>, step: Double, _ apply: @escaping (SIMD3<Double>) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).frame(width: 72, alignment: .leading)
            ForEach(0..<3, id: \.self) { i in
                NumberField(value: v[i], step: step, tint: [Color.red, .green, .blue][i]) { nv in var c = v; c[i] = nv; apply(c) }
            }
        }
    }

    private func materialSection(_ o: Scene3DObject) -> some View {
        let m = o.material
        return section(String(localized: "Material")) {
            ColorPicker(String(localized: "Color"), selection: Binding(
                get: { Color(red: m.color.r, green: m.color.g, blue: m.color.b) },
                set: { c in set(o.id) { $0.color = Scene3DColor(c).hex } }), supportsOpacity: false)
            slider(String(localized: "Metallic"), m.metallic) { v in set(o.id) { $0.metallic = v } }
            slider(String(localized: "Roughness"), m.roughness) { v in set(o.id) { $0.roughness = v } }
            slider(String(localized: "Opacity"), m.opacity) { v in set(o.id) { $0.opacity = v >= 0.999 ? nil : v } }
            Toggle(String(localized: "Glow"), isOn: Binding(get: { o.emission != nil }, set: { on in set(o.id) { $0.emission = on ? ($0.color ?? "#FFFFFF") : nil } }))
            if o.emission != nil {
                ColorPicker(String(localized: "Glow color"), selection: Binding(
                    get: { let e = m.emission ?? m.color; return Color(red: e.r, green: e.g, blue: e.b) },
                    set: { c in set(o.id) { $0.emission = Scene3DColor(c).hex } }), supportsOpacity: false)
                slider(String(localized: "Glow strength"), m.emissionStrength / 5) { v in set(o.id) { $0.emissionStrength = v * 5 } }
            }
            Picker(String(localized: "Texture"), selection: Binding(get: { o.pattern ?? "none" }, set: { v in set(o.id) { $0.pattern = v == "none" ? nil : v } })) {
                Text(String(localized: "None")).tag("none")
                ForEach(Scene3DPattern.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
            }
            if o.pattern != nil {
                slider(String(localized: "Texture scale"), min(1, m.patternScale / 20)) { v in set(o.id) { $0.patternScale = max(0.2, v * 20) } }
            }
        }
    }

    private func slider(_ label: String, _ value: Double, _ apply: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label).font(.caption).frame(width: 90, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { apply(($0 * 100).rounded() / 100) }), in: 0...1)
            Text(String(format: "%.2f", value)).font(.caption.monospacedDigit()).frame(width: 36)
        }
    }

    private func generatorSection(_ o: Scene3DObject, _ gen: Scene3DGenerators.Kind) -> some View {
        section(String(localized: "Generator: \(gen.title)")) {
            ForEach((o.params ?? [:]).keys.sorted(), id: \.self) { key in
                let value = o.params?[key]
                HStack {
                    Text(key).font(.caption).frame(width: 110, alignment: .leading)
                    if case .bool(let b)? = value {
                        Toggle("", isOn: Binding(get: { b }, set: { nb in regenerate(o.id, [key: .bool(nb)]) })).labelsHidden()
                    } else if case .number(let d)? = value {
                        NumberField(value: d, step: 1) { nv in regenerate(o.id, [key: .number(nv)]) }
                    } else {
                        Text(value?.string ?? "").font(.caption).foregroundStyle(theme.textSecondary)
                    }
                }
            }
            if (o.params ?? [:]).isEmpty {
                Text(String(localized: "Default parameters – ask the AI, e.g. \"add three floors\".")).font(.caption).foregroundStyle(theme.textSecondary)
            }
        }
    }

    private func regenerate(_ id: String, _ params: [String: Scene3DValue]) {
        model.commit { doc in Scene3DGenerators.regenerate(id: id, params: params, in: &doc) }
    }
}

/// Compact numeric input with steppers (keyboard or tap).
struct NumberField: View {
    let value: Double
    var step: Double = 0.1
    var tint: Color = .secondary
    let apply: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            Rectangle().fill(tint).frame(width: 2, height: 16)
            TextField("", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .font(.system(size: 13, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, f in if !f { commit() } }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onAppear { text = format(value) }
        .onChange(of: value) { _, v in if !focused { text = format(v) } }
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { dir in apply(value + (dir == .increment ? step : -step)) }
    }

    private func commit() {
        let t = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        if let v = Double(t), v.isFinite, v != value { apply(v) } else { text = format(value) }
    }

    private func format(_ v: Double) -> String {
        let r = (v * 1_000).rounded() / 1_000
        return r == r.rounded() ? String(Int(r)) : String(r)
    }
}

extension Scene3DColor {
    init(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(min(1, max(0, r))), g: Double(min(1, max(0, g))), b: Double(min(1, max(0, b))))
    }
}

// MARK: - Add

struct AddPanel: View {
    let model: Studio3DModel
    private let shapes: [Scene3DShape] = [.box, .sphere, .cylinder, .cone, .plane, .torus, .capsule, .pyramid, .tube, .extrude, .lathe, .group]
    private let columns = [GridItem(.adaptive(minimum: 74), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Shapes")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(shapes, id: \.self) { s in tile(s.title, symbol: symbol(s)) { model.add(shape: s) } }
            }
            Text(String(localized: "Models (procedural, free)")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Scene3DGenerators.Kind.allCases, id: \.self) { g in tile(g.title, symbol: g.symbol) { model.add(generator: g) } }
            }
            Text(String(localized: "Lights")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 8) {
                tile(String(localized: "Point light"), symbol: "lightbulb") { model.addLight(.point) }
                tile(String(localized: "Spot light"), symbol: "light.recessed") { model.addLight(.spot) }
                tile(String(localized: "Sun"), symbol: "sun.max") { model.addLight(.directional) }
            }
        }
    }

    private func tile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button { action(); Haptics.tap() } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func symbol(_ s: Scene3DShape) -> String {
        switch s {
        case .box: return "cube"
        case .sphere: return "circle"
        case .cylinder: return "cylinder"
        case .cone: return "cone"
        case .plane: return "square"
        case .torus: return "circle.circle"
        case .capsule: return "capsule"
        case .pyramid: return "pyramid"
        case .tube: return "circle.dashed"
        case .extrude: return "square.3.layers.3d"
        case .lathe: return "rotate.3d"
        case .group: return "folder"
        case .mesh: return "cube.transparent"
        }
    }
}

// MARK: - World and lights

struct WorldPanel: View {
    let model: Studio3DModel
    private let skies = ["studio", "day", "sunset", "night", "space"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(String(localized: "Environment"), selection: Binding(get: { model.doc.environment.sky ?? "studio" },
                                                                    set: { v in model.commit { $0.environment.sky = v } })) {
                ForEach(skies, id: \.self) { Text($0.capitalized).tag($0) }
            }
            HStack {
                Text(String(localized: "Brightness")).font(.caption).frame(width: 90, alignment: .leading)
                Slider(value: Binding(get: { model.doc.environment.intensity ?? 1 }, set: { v in model.commit { $0.environment.intensity = v } }), in: 0...3)
            }
            Toggle(String(localized: "Shadow on the ground"), isOn: Binding(get: { model.doc.environment.ground ?? true }, set: { v in model.commit { $0.environment.ground = v } }))
            Divider()
            ForEach(model.doc.lights) { l in lightRow(l) }
            if model.doc.lights.isEmpty { Text(String(localized: "No lights – add one in \"Add\".")).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func lightRow(_ l: Scene3DLight) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(l.id, systemImage: l.kind == .directional ? "sun.max" : l.kind == .point ? "lightbulb" : l.kind == .spot ? "light.recessed" : "circle.lefthalf.filled")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button(role: .destructive) { model.commit { $0.lights.removeAll { $0.id == l.id } } } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(.red)
            }
            HStack {
                Text(String(localized: "Intensity")).font(.caption).frame(width: 90, alignment: .leading)
                Slider(value: Binding(get: { l.intensity ?? 1 }, set: { v in edit(l.id) { $0.intensity = v } }), in: 0...5)
            }
            ColorPicker(String(localized: "Color"), selection: Binding(
                get: { let c = Scene3DColor(hex: l.color) ?? Scene3DColor(r: 1, g: 1, b: 1); return Color(red: c.r, green: c.g, blue: c.b) },
                set: { c in edit(l.id) { $0.color = Scene3DColor(c).hex } }), supportsOpacity: false)
            if l.kind == .directional || l.kind == .spot {
                HStack {
                    Text(String(localized: "Height")).font(.caption).frame(width: 90, alignment: .leading)
                    Slider(value: Binding(get: { -(l.rotation?.first ?? -50) }, set: { v in edit(l.id) { var r = $0.rotation ?? [-50, 35, 0]; r[0] = -v; $0.rotation = r } }), in: 5...90)
                }
                HStack {
                    Text(String(localized: "Direction")).font(.caption).frame(width: 90, alignment: .leading)
                    Slider(value: Binding(get: { l.rotation?.dropFirst().first ?? 35 }, set: { v in edit(l.id) { var r = $0.rotation ?? [-50, 35, 0]; if r.count < 2 { r = [-50, 35, 0] }; r[1] = v; $0.rotation = r } }), in: -180...180)
                }
                Toggle(String(localized: "Shadows"), isOn: Binding(get: { l.castsShadow ?? true }, set: { v in edit(l.id) { $0.castsShadow = v } }))
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func edit(_ id: String, _ change: @escaping (inout Scene3DLight) -> Void) {
        model.commit { doc in if let i = doc.lights.firstIndex(where: { $0.id == id }) { change(&doc.lights[i]) } }
    }
}

// MARK: - Timeline

struct TimelinePanel: View {
    @Environment(\.appTheme) private var theme
    let model: Studio3DModel
    @State private var length: Double = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { model.playing.toggle(); Haptics.tap() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.title3) }
                    .accessibilityLabel(model.playing ? String(localized: "Pause") : String(localized: "Play"))
                Button { model.playing = false; model.time = 0 } label: { Image(systemName: "backward.end.fill") }
                Slider(value: Binding(get: { min(model.time, span) }, set: { model.playing = false; model.time = $0 }), in: 0...span)
                Text(String(format: "%.1f s", model.time)).font(.caption.monospacedDigit()).frame(width: 46)
            }
            if let o = model.selected {
                HStack {
                    Button { keyframe(o) } label: { Label(String(localized: "Set keyframe"), systemImage: "diamond.fill") }
                    Spacer()
                    Menu {
                        Button(String(localized: "Spin around Y")) { spin(o, [0, 1, 0]) }
                        Button(String(localized: "Spin around X")) { spin(o, [1, 0, 0]) }
                        Button(String(localized: "Spin around Z")) { spin(o, [0, 0, 1]) }
                    } label: { Label(String(localized: "Rotation loop"), systemImage: "arrow.triangle.2.circlepath") }
                }
                .font(.footnote.weight(.medium))
                let anims = model.doc.animations.filter { $0.target == o.id }
                ForEach(anims) { a in
                    HStack {
                        Image(systemName: "waveform.path").foregroundStyle(theme.textTertiary)
                        Text("\(a.property.rawValue) · \(a.keyframes.count) " + String(localized: "keyframes") + ((a.loop ?? false) ? " · " + String(localized: "loop") : ""))
                            .font(.caption)
                        Spacer()
                        Button(role: .destructive) { model.commit { $0.animations.removeAll { $0.id == a.id } } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(.red)
                    }
                }
            } else {
                Text(String(localized: "Select an object to animate it.")).font(.caption).foregroundStyle(theme.textSecondary)
            }
            Text(String(localized: "Keyframes store the current position, rotation and scale at the current time."))
                .font(.caption2).foregroundStyle(theme.textTertiary)
        }
    }

    private var span: Double { max(length, model.duration, 1) }

    private func keyframe(_ o: Scene3DObject) {
        let t = (model.time * 10).rounded() / 10
        model.commit { doc in
            guard let obj = doc.object(o.id) else { return }
            let pose = Scene3DAnimator.pose(of: o.id, base: Scene3DAnimator.basePose(obj), at: t, in: doc)
            for (property, value) in [(Scene3DAnimation.Property.position, pose.position), (.rotation, pose.rotation), (.scale, pose.scale)] {
                let v = [value.x, value.y, value.z]
                if let i = doc.animations.firstIndex(where: { $0.target == o.id && $0.property == property }) {
                    doc.animations[i].keyframes.removeAll { abs($0.time - t) < 0.05 }
                    doc.animations[i].keyframes.append(Scene3DKeyframe(time: t, value: v))
                    doc.animations[i].keyframes.sort { $0.time < $1.time }
                } else {
                    doc.animations.append(Scene3DAnimation(id: doc.uniqueID("key-\(o.id)-\(property.rawValue)"), target: o.id, property: property,
                                                           keyframes: [Scene3DKeyframe(time: t, value: v)], loop: false, easing: .easeInOut))
                }
            }
        }
        if t >= length { length = t + 2 }
        Haptics.success()
    }

    private func spin(_ o: Scene3DObject, _ axis: SIMD3<Double>) {
        model.commit { doc in
            doc.animations.removeAll { $0.target == o.id && $0.property == .rotation }
            doc.animations.append(Scene3DAnimator.spin(id: doc.uniqueID("spin-\(o.id)"), target: o.id, axis: axis, period: 4, base: o.rotationVector))
        }
        model.playing = true
    }
}

// MARK: - Versions

struct VersionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: Studio3DModel

    private static func detail(date: Date, objects: Int, note: String?) -> String {
        var parts: [String] = [date.formatted(date: .abbreviated, time: .shortened), String(localized: "\(objects) objects")]
        if let note { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(Scene3DStore.shared.versions(model.sceneID).reversed()) { v in
                    Button {
                        if let d = Scene3DStore.shared.restore(model.sceneID, version: v.number) {
                            model.load(d, version: Scene3DStore.shared.latestVersion(model.sceneID))
                            Haptics.success()
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(String(localized: "Version \(v.number)")).font(.body.weight(.medium))
                                if v.number == model.loadedVersion { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                                Spacer()
                                Text(v.source.title).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(Self.detail(date: v.date, objects: v.objects, note: v.note))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Versions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Text(String(localized: "Restoring creates a new version – nothing is overwritten."))
                    .font(.caption).foregroundStyle(.secondary).padding()
            }
        }
        .presentationDetents([.medium, .large])
    }
}
