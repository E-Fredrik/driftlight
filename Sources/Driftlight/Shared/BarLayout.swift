import SwiftUI

// What the menu bar shows and where. The notch app draws it, Driftlight's settings change it (../Halo links to this file).

/// One number that can stand in the menu bar.
enum Reading: String, CaseIterable, Identifiable {
    case cpuHeat, cpu, gpuHeat, gpu, memory, memoryUsed, power, fan, down, up
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpuHeat: "CPU temperature"; case .cpu: "CPU usage"; case .gpuHeat: "GPU temperature"; case .gpu: "GPU usage"; case .memory: "Memory in percent"
        case .memoryUsed: "Memory in GB"; case .power: "Power"; case .fan: "Fan speed"; case .down: "Download speed"; case .up: "Upload speed"
        }
    }
    var label: String {
        switch self { case .cpuHeat, .cpu: "CPU"; case .gpuHeat, .gpu: "GPU"; case .memory, .memoryUsed: "RAM"; case .power: "PWR"; case .fan: "FAN"; case .down, .up: "" }  // the arrow says it
    }
    /// The widest this reading gets, so its column never changes width.
    var widest: String { switch self { case .cpuHeat, .gpuHeat: "100°"; case .cpu, .gpu, .memory: "100%"; case .memoryUsed: "100.0G"; case .power: "188W"; case .fan: "8888"; case .down, .up: "↓888M" } }
}

/// What stands where: columns from left to right, each with one reading or two on top of each other.
struct BarLayout: Equatable {
    var columns: [[Reading]]
    static let most = 6
    static let usual = BarLayout(columns: [[.cpuHeat, .gpuHeat], [.power, .memory]])

    init(columns: [[Reading]]) { self.columns = Array(columns.map { Array($0.prefix(2)) }.filter { !$0.isEmpty }.prefix(Self.most)) }
    /// Saved as "cpuHeat/gpuHeat,power/memory". Words it does not know are left out.
    init(_ s: String) { self.init(columns: s.split(separator: ",").map { $0.split(separator: "/").compactMap { Reading(rawValue: String($0)) } }) }
    var text: String { columns.map { $0.map(\.rawValue).joined(separator: "/") }.joined(separator: ",") }
}

/// Each row here is one column of the menu bar. Changes show in the menu bar at once.
struct BarEditor: View {
    @Binding var layout: BarLayout
    @Binding var labels: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show the names (CPU, GPU, RAM, PWR)", isOn: $labels).toggleStyle(.switch).controlSize(.small)
            ForEach(layout.columns.indices, id: \.self) { i in
                HStack(spacing: 6) {
                    pick(i, 0, "Top of column \(i + 1)")
                    pick(i, 1, "Bottom of column \(i + 1)")
                    button("chevron.left", "Move column \(i + 1) left", off: i == 0) { layout.columns.swapAt(i, i - 1) }
                    button("chevron.right", "Move column \(i + 1) right", off: i == layout.columns.count - 1) { layout.columns.swapAt(i, i + 1) }
                    button("minus.circle", "Remove column \(i + 1)", off: false) { layout.columns.remove(at: i) }
                }
            }
            HStack {
                Button("Add a column") { layout.columns.append([Reading.allCases.first { r in !layout.columns.joined().contains(r) } ?? .cpu]) }.disabled(layout.columns.count >= BarLayout.most)
                Spacer()
                Button("Reset") { layout = .usual }.disabled(layout == .usual)
            }.controlSize(.small)
        }
        .font(.system(size: 12))
    }

    private func pick(_ i: Int, _ row: Int, _ name: String) -> some View {
        let now = Binding<Reading?>(
            get: { let c = layout.columns; return i < c.count && row < c[i].count ? c[i][row] : nil },
            set: { new in
                guard i < layout.columns.count else { return }
                var c = layout.columns[i]
                if let new { if row < c.count { c[row] = new } else { c.append(new) } } else if row < c.count { c.remove(at: row) }
                layout.columns[i] = c
            })
        return Picker(name, selection: now) {
            if row == 1 { Text("Nothing below").tag(Reading?.none) }  // the top always has something; remove the column instead
            ForEach(Reading.allCases) { Text($0.title).tag(Reading?.some($0)) }
        }.labelsHidden().controlSize(.small).frame(maxWidth: .infinity)
    }
    private func button(_ symbol: String, _ name: String, off: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).frame(width: 18, height: 18).contentShape(.rect) }.buttonStyle(.plain).disabled(off).opacity(off ? 0.3 : 0.85).help(name).accessibilityLabel(name)
    }
}
