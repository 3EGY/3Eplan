import SwiftUI

/// The tools of the selected wall, the same in the 3D model and the floor plan
enum WallTool: String, CaseIterable, Identifiable {
    case move, length, thickness, height, rotate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .move: return tr("Move", "تحريك")
        case .length: return tr("Length", "الطول")
        case .thickness: return tr("Thickness", "السُمك")
        case .height: return tr("Height", "الارتفاع")
        case .rotate: return tr("Rotate", "تدوير")
        }
    }

    var icon: String {
        switch self {
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .length: return "arrow.left.and.right"
        case .thickness: return "rectangle.expand.vertical"
        case .height: return "arrow.up.and.down"
        case .rotate: return "rotate.right"
        }
    }
}

/// One row of tool buttons under the wall's name
struct WallToolBar: View {
    @Binding var tool: WallTool?
    /// Moving has its own card (drag on the plan, or steps)
    var onMove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(WallTool.allCases) { t in
                Button {
                    if t == .move {
                        onMove()
                    } else {
                        tool = tool == t ? nil : t
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 16, weight: .semibold))
                        Text(t.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(tool == t ? Color.white : Color.primary)
                    .background(tool == t ? Color.accentColor : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The controls of one wall tool. Every press changes the wall at once; the plan and the 3D model follow.
struct WallToolPanel: View {
    let tool: WallTool
    let plan: FloorPlanData
    let wall: FloorPlanData.Wall
    let building: TradeSettings.Building
    var perform: (WallOperation) -> Void

    @AppStorage("wallTools.lengthStepCM") private var lengthStepCM = 5
    @AppStorage("wallTools.sizeStepCM") private var sizeStepCM = 1
    @AppStorage("wallTools.heightStepCM") private var heightStepCM = 5
    @AppStorage("wallTools.rotateStepCM") private var rotateStepCM = 5.0
    @AppStorage("wallTools.followers") private var followers = true
    @AppStorage("wallTools.snap") private var snap = true
    @AppStorage("wallTools.pivotLeft") private var pivotLeft = true

    var body: some View {
        switch tool {
        case .move: EmptyView()
        case .length: lengthPanel
        case .thickness: thicknessPanel
        case .height: heightPanel
        case .rotate: rotatePanel
        }
    }

    // MARK: - Length

    private var lengthPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                bigValue(wall.length)
                Spacer()
                stepPicker([1, 5, 10, 50], selection: $lengthStepCM)
            }
            HStack(spacing: 8) {
                endControl(left: true)
                endControl(left: false)
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 8) {
                chipToggle(tr("Joined walls move", "الحوائط المتصلة تتحرك"), icon: "link", isOn: $followers)
                Spacer(minLength: 0)
            }
            Text(followers
                 ? tr("The wall at that end moves with it, so the room stays closed. Left and right as you stand in the room facing the wall.",
                      "الحائط عند هذا الطرف يتحرك معه فتبقى الغرفة مغلقة. اليسار واليمين وأنت واقف في الغرفة ووجهك للحائط.")
                 : tr("Only this wall changes; the wall at that end stays where it is. Left and right as you stand in the room facing the wall.",
                      "يتغير هذا الحائط وحده، والحائط عند الطرف يبقى مكانه. اليسار واليمين وأنت واقف في الغرفة ووجهك للحائط."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func endControl(left: Bool) -> some View {
        let end: WallEnd = WallEdit.end(left: left, of: wall)
        let neighbour: FloorPlanData.Wall? = WallEdit.neighbour(of: wall, at: end, in: plan)
        let side: String = left ? tr("Left end", "الطرف الأيسر") : tr("Right end", "الطرف الأيمن")
        let title: String = neighbour.map { "\(side) · \($0.id)" } ?? side
        let step: Double = Double(lengthStepCM) / 100
        return VStack(spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1)
            HStack(spacing: 6) {
                stepButton("minus") { perform(.extend(end, by: -step, followers: followers)) }
                stepButton("plus") { perform(.extend(end, by: step, followers: followers)) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(7)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Thickness and height

    private var thicknessPanel: some View {
        let step: Double = Double(sizeStepCM) / 100
        let linked: Binding<Bool> = Binding(
            get: { wall.followsBuildingThickness },
            set: { perform(.linkThickness($0, building: building.wallThickness)) })
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                stepButton("minus") { perform(.thickness(wall.thickness - step)) }
                bigValue(wall.thickness).frame(maxWidth: .infinity)
                stepButton("plus") { perform(.thickness(wall.thickness + step)) }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack {
                Text(tr("Step", "الخطوة")).font(.caption).foregroundStyle(.secondary)
                stepPicker([1, 2, 5], selection: $sizeStepCM)
            }
            linkRow(linked, value: building.wallThickness)
        }
    }

    private var heightPanel: some View {
        let step: Double = Double(heightStepCM) / 100
        let linked: Binding<Bool> = Binding(
            get: { wall.followsBuildingHeight },
            set: { perform(.linkHeight($0, building: building.wallHeight)) })
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                stepButton("minus") { perform(.height(wall.height - step)) }
                bigValue(wall.height).frame(maxWidth: .infinity)
                stepButton("plus") { perform(.height(wall.height + step)) }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack {
                Text(tr("Step", "الخطوة")).font(.caption).foregroundStyle(.secondary)
                stepPicker([1, 5, 10], selection: $heightStepCM)
            }
            linkRow(linked, value: building.wallHeight)
        }
    }

    private func linkRow(_ linked: Binding<Bool>, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: linked) {
                Text(tr("Linked to building settings (\(Fmt.mm(value)) mm)", "مرتبط بإعدادات المباني (\(Fmt.mm(value)) مم)"))
                    .font(.subheadline)
            }
            Text(tr("Changing it here unlinks this wall. The building values are in Settings.",
                    "التغيير من هنا يلغي ارتباط هذا الحائط. قيم المباني في الإعدادات."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Rotate

    private var pivot: WallEnd { WallEdit.end(left: pivotLeft, of: wall) }

    private var rotatePanel: some View {
        let offset: Double = rotateStepCM / 100
        let degrees: Double = atan2(offset, max(wall.length, 0.01)) * 180 / Double.pi
        return VStack(alignment: .leading, spacing: 8) {
            Picker(tr("Turns about", "يدور حول"), selection: $pivotLeft) {
                Text(tr("Left end", "الطرف الأيسر")).tag(true)
                Text(tr("Right end", "الطرف الأيمن")).tag(false)
            }
            .pickerStyle(.segmented)
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 8) {
                Text(tr("Step", "الخطوة")).font(.caption).foregroundStyle(.secondary)
                Slider(value: $rotateStepCM, in: 1...50, step: 1)
                Text(tr("\(Int(rotateStepCM)) cm", "\(Int(rotateStepCM)) سم"))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 44)
            }
            HStack(spacing: 8) {
                rotateButton(tr("Left", "لليسار"), icon: "arrow.counterclockwise") {
                    perform(.rotate(pivot: pivot, by: offset, followers: followers, snap: snap))
                }
                rotateButton(tr("Right", "لليمين"), icon: "arrow.clockwise") {
                    perform(.rotate(pivot: pivot, by: -offset, followers: followers, snap: snap))
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 8) {
                chipToggle(tr("Snap to angles", "التقاط الزوايا"), icon: "scope", isOn: $snap)
                chipToggle(tr("Joined walls follow", "الحوائط المتصلة تتبعه"), icon: "link", isOn: $followers)
                Spacer(minLength: 0)
            }
            Text(angleText + " · " + tr("one step ≈ \(String(format: "%.2f", degrees))°", "الخطوة ≈ \(String(format: "%.2f", degrees))°"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    /// The corner at the free end (or at the pivot), else how far the wall is off the plan's directions
    private var angleText: String {
        let free: WallEnd = pivot == .start ? .end : .start
        if let c = WallEdit.cornerAngle(wall, at: free, in: plan) ?? WallEdit.cornerAngle(wall, at: pivot, in: plan) {
            let value: String = String(format: "%.1f", c.degrees)
            return tr("Angle with \(c.wallId): \(value)°", "الزاوية مع \(c.wallId): \(value)°")
        }
        let skew: Double = WallEdit.skew(wall, in: plan)
        if abs(skew) < 0.05 { return tr("Square with the plan", "مستقيم مع المخطط") }
        let value: String = String(format: "%.1f", abs(skew))
        return tr("\(value)° off the plan", "مائل \(value)° عن المخطط")
    }

    // MARK: - Pieces

    private func bigValue(_ metres: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(Fmt.mm(metres)).font(.title2.monospacedDigit().weight(.semibold))
            Text(tr("mm", "مم")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func stepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .buttonRepeatBehavior(.enabled)
    }

    private func rotateButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .buttonRepeatBehavior(.enabled)
    }

    private func stepPicker(_ values: [Int], selection: Binding<Int>) -> some View {
        Picker(tr("Step", "الخطوة"), selection: selection) {
            ForEach(values, id: \.self) { cm in Text(tr("\(cm) cm", "\(cm) سم")).tag(cm) }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .environment(\.layoutDirection, .leftToRight)
    }

    private func chipToggle(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(title, systemImage: icon).font(.caption)
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
