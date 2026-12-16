import SwiftUI
import UIKit

extension Color {
    static let brand = Color(red: 0.16, green: 0.74, blue: 0.64)
    static let bg = Color(red: 0.06, green: 0.07, blue: 0.10)
    static let keyFill = Color.white.opacity(0.08)
}

func haptic() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }

@main
struct GrouhyRemoteApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Color.bg.ignoresSafeArea()
            if store.host == nil || store.state == .needsPairing {
                SetupView().environment(\.layoutDirection, .rightToLeft)
            } else {
                RemoteView().environment(\.layoutDirection, .leftToRight)
            }
        }
        .environmentObject(store)
        .preferredColorScheme(.dark)
        .tint(.brand)
        .onChange(of: phase) { p in
            if p == .active { store.resume() } else if p == .background { store.pause() }
        }
    }
}

// MARK: - Buttons

/// Button that fires once on tap and keeps repeating while held (for arrows / volume).
struct RepeatKey<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var timer: Timer?
    @State private var pressed = false

    var body: some View {
        label()
            .contentShape(Rectangle())
            .opacity(pressed ? 0.5 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        haptic(); action()
                        timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { _ in
                            timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in action() }
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        timer?.invalidate(); timer = nil
                    }
            )
    }
}

struct RoundKey: View {
    let icon: String
    var label: String? = nil
    var tint: Color = .white
    var size: CGFloat = 56
    let action: () -> Void

    var body: some View {
        Button { haptic(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(size > 50 ? .title3 : .body)
                    .foregroundStyle(tint)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.keyFill))
                if let label {
                    Text(label).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Remote screen

struct RemoteView: View {
    @EnvironmentObject var store: AppStore
    @State private var touchpad = false
    @State private var sheet: SheetKind?

    enum SheetKind: String, Identifiable {
        case keyboard, numbers, settings, add
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 16) {
            header

            Picker("", selection: $touchpad) {
                Text("أزرار").tag(false)
                Text("تاتش باد").tag(true)
            }
            .pickerStyle(.segmented)

            Group {
                if touchpad { TouchPad() } else { DPad() }
            }
            .frame(height: 250)

            HStack(spacing: 0) {
                RoundKey(icon: "arrow.uturn.backward", label: "رجوع") { store.key(.back) }
                Spacer()
                RoundKey(icon: "house.fill", label: "الرئيسية") { store.key(.home) }
                Spacer()
                RoundKey(icon: "keyboard", label: "كيبورد") { sheet = .keyboard }
                Spacer()
                RoundKey(icon: "magnifyingglass", label: "بحث") { store.key(.search) }
                Spacer()
                RoundKey(icon: "line.3.horizontal", label: "قائمة") { store.key(.menu) }
            }

            HStack(alignment: .center) {
                Rocker(up: .volUp, down: .volDown, upIcon: "plus", downIcon: "minus", title: "صوت")
                Spacer()
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        RoundKey(icon: "speaker.slash.fill", size: 46) { store.key(.mute) }
                        RoundKey(icon: "123.rectangle", size: 46) { sheet = .numbers }
                        RoundKey(icon: "gearshape", size: 46) { store.key(.settings) }
                    }
                    HStack(spacing: 14) {
                        RoundKey(icon: "backward.fill", size: 46) { store.key(.rewind) }
                        RoundKey(icon: "playpause.fill", size: 46) { store.key(.playPause) }
                        RoundKey(icon: "forward.fill", size: 46) { store.key(.forward) }
                    }
                }
                Spacer()
                Rocker(up: .chUp, down: .chDown, upIcon: "chevron.up", downIcon: "chevron.down", title: "قناة")
            }

            shortcutsBar
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .sheet(item: $sheet) { kind in
            Group {
                switch kind {
                case .keyboard: KeyboardSheet()
                case .numbers: NumberPadSheet()
                case .settings: SettingsSheet()
                case .add: AddShortcutSheet()
                }
            }
            .environmentObject(store)
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
        }
    }

    private var statusColor: Color {
        switch store.state {
        case .connected: return .green
        case .connecting: return .orange
        default: return .red
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Circle().fill(statusColor).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.tvName).font(.headline).lineLimit(1)
                Text(store.statusText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            RoundKey(icon: "rectangle.portrait.and.arrow.right", size: 42) { store.key(.input) }
            RoundKey(icon: "ellipsis", size: 42) { sheet = .settings }
            RoundKey(icon: "power", tint: .red, size: 42) { store.key(.power) }
        }
    }

    private var shortcutsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.shortcuts) { s in
                    Button { haptic(); store.open(s.link) } label: {
                        Text(s.name)
                            .font(.subheadline.bold())
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .background(Capsule().fill(Color.keyFill))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { store.remove(s) } label: {
                            Label("احذف الزرار", systemImage: "trash")
                        }
                    }
                }
                Button { sheet = .add } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.bold())
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color.brand.opacity(0.25)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct DPad: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                Circle().fill(Color.keyFill)
                VStack {
                    arrow("chevron.up", .up)
                    Spacer()
                    arrow("chevron.down", .down)
                }
                .padding(8)
                HStack {
                    arrow("chevron.left", .left)
                    Spacer()
                    arrow("chevron.right", .right)
                }
                .padding(8)
                Button { haptic(); store.key(.center) } label: {
                    Text("OK")
                        .font(.title2.bold())
                        .foregroundStyle(.black)
                        .frame(width: s * 0.36, height: s * 0.36)
                        .background(Circle().fill(Color.brand))
                }
                .buttonStyle(.plain)
            }
            .frame(width: s, height: s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func arrow(_ icon: String, _ key: Key) -> some View {
        RepeatKey(action: { store.key(key) }) {
            Image(systemName: icon)
                .font(.title.bold())
                .frame(width: 70, height: 70)
        }
    }
}

struct TouchPad: View {
    @EnvironmentObject var store: AppStore
    @State private var last: CGPoint?
    private let step: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: 28)
            .fill(Color.keyFill)
            .overlay(
                VStack(spacing: 6) {
                    Image(systemName: "hand.draw").font(.title)
                    Text("اسحب للتنقل • دوسة = OK").font(.footnote)
                }
                .foregroundStyle(.secondary)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard let start = last else { last = v.location; return }
                        let dx = v.location.x - start.x
                        let dy = v.location.y - start.y
                        if abs(dx) >= step, abs(dx) > abs(dy) {
                            store.key(dx > 0 ? .right : .left); haptic(); last = v.location
                        } else if abs(dy) >= step {
                            store.key(dy > 0 ? .down : .up); haptic(); last = v.location
                        }
                    }
                    .onEnded { v in
                        if abs(v.translation.width) < 10, abs(v.translation.height) < 10 {
                            store.key(.center); haptic()
                        }
                        last = nil
                    }
            )
    }
}

struct Rocker: View {
    @EnvironmentObject var store: AppStore
    let up: Key
    let down: Key
    let upIcon: String
    let downIcon: String
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            RepeatKey(action: { store.key(up) }) {
                Image(systemName: upIcon).font(.title3.bold()).frame(width: 64, height: 58)
            }
            Text(title).font(.caption).foregroundStyle(.secondary)
            RepeatKey(action: { store.key(down) }) {
                Image(systemName: downIcon).font(.title3.bold()).frame(width: 64, height: 58)
            }
        }
        .background(Capsule().fill(Color.keyFill))
    }
}

// MARK: - Sheets

struct KeyboardSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                TextField("اكتب هنا... (عربي أو English)", text: $text)
                    .font(.title3)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.keyFill))
                    .focused($focused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.go)
                    .onSubmit { store.key(.enter) }
                    .onChange(of: text) { new in
                        // Live mirror: whatever is in this box shows in the TV's text field.
                        if !new.isEmpty { store.sendText(new) }
                    }

                HStack(spacing: 10) {
                    keyButton("مسح حرف", "delete.left") {
                        if !text.isEmpty { text.removeLast() }
                        store.key(.del)
                    }
                    keyButton("مسافة", "space") {
                        text += " "
                    }
                    keyButton("Enter", "return") { store.key(.enter) }
                }

                HStack(spacing: 10) {
                    keyButton("مسح الكل", "xmark.circle") {
                        for _ in 0..<max(text.count, 1) { store.key(.del) }
                        text = ""
                    }
                    keyButton("◀", "arrow.left") { store.key(.left) }
                    keyButton("▶", "arrow.right") { store.key(.right) }
                }

                Text("افتح أي خانة كتابة على الشاشة (بحث يوتيوب، نتفليكس، باسورد الواي فاي...)، واللي تكتبه هنا هيظهر هناك على طول.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Spacer()
            }
            .padding()
            .navigationTitle("كيبورد")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("تم") { dismiss() } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func keyButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { haptic(); action() } label: {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.keyFill))
        }
        .buttonStyle(.plain)
    }
}

struct NumberPadSheet: View {
    @EnvironmentObject var store: AppStore
    private let keys: [[Key]] = [[.num1, .num2, .num3], [.num4, .num5, .num6], [.num7, .num8, .num9]]

    var body: some View {
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: 14) {
                    ForEach(keys[r], id: \.rawValue) { k in digit(k) }
                }
            }
            HStack(spacing: 14) {
                RoundKey(icon: "delete.left", size: 64) { store.key(.del) }
                digit(.num0)
                RoundKey(icon: "checkmark", tint: .brand, size: 64) { store.key(.center) }
            }
        }
        .padding(.top, 24)
        .environment(\.layoutDirection, .leftToRight)
        .presentationDetents([.medium])
    }

    private func digit(_ k: Key) -> some View {
        Button { haptic(); store.key(k) } label: {
            Text("\(k.rawValue - 7)")
                .font(.title.bold())
                .frame(width: 64, height: 64)
                .background(Circle().fill(Color.keyFill))
        }
        .buttonStyle(.plain)
    }
}

struct AddShortcutSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = "https://"

    var body: some View {
        NavigationStack {
            Form {
                TextField("الاسم (مثلاً يوتيوب)", text: $name)
                TextField("اللينك", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Section {
                    Text("الزرار بيفتح التطبيق اللي بيفتح اللينك ده على الشاشة. مثال: https://www.youtube.com")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("زرار تطبيق جديد")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        store.addShortcut(name: name, link: link)
                        dismiss()
                    }
                    .disabled(name.isEmpty || link.count < 8)
                }
            }
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("الشاشة") {
                    LabeledContent("الاسم", value: store.tvName)
                    LabeledContent("IP", value: store.host ?? "-")
                    LabeledContent("الحالة", value: store.statusText)
                }
                Section {
                    Button("إعادة الاتصال") { store.connect(); dismiss() }
                    Button("انسى الشاشة واعمل اقتران من جديد", role: .destructive) {
                        store.forget(); dismiss()
                    }
                }
            }
            .navigationTitle("الإعدادات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("تم") { dismiss() } }
        }
    }
}

// MARK: - Setup / pairing

struct SetupView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var discovery = TVDiscovery()
    @State private var manualIP = ""
    @State private var phase: Phase = .pick
    @State private var code = ""
    @State private var errorText: String?
    @State private var pairing: PairingSession?

    enum Phase { case pick, connecting, code, verifying }

    var body: some View {
        NavigationStack {
            Form {
                switch phase {
                case .pick:
                    pickSections
                case .connecting:
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("بيتوصل بالشاشة...")
                        }
                    }
                case .code, .verifying:
                    codeSections
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red) }
                }
            }
            .navigationTitle("توصيل الشاشة")
        }
        .onAppear {
            discovery.start()
            if let h = store.host { manualIP = h }
        }
        .onDisappear { discovery.stop() }
    }

    @ViewBuilder private var pickSections: some View {
        Section {
            if discovery.found.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("بيدوّر على الشاشة...").foregroundStyle(.secondary)
                }
            }
            ForEach(discovery.found) { tv in
                Button { begin(name: tv.name, host: tv.host) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tv.name)
                        Text(tv.host).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("الشاشات اللي على نفس الواي فاي")
        }

        Section {
            TextField("مثلاً 192.168.1.20", text: $manualIP)
                .keyboardType(.decimalPad)
            Button("اتصل بالـIP ده") {
                begin(name: "شاشة جروهي", host: manualIP.trimmingCharacters(in: .whitespaces))
            }
            .disabled(manualIP.isEmpty)
        } header: {
            Text("أو اكتب IP الشاشة بإيدك")
        } footer: {
            Text("هتلاقيه في الشاشة: الإعدادات ← الشبكة والإنترنت ← اسم الواي فاي.")
        }
    }

    @ViewBuilder private var codeSections: some View {
        Section {
            TextField("الكود اللي ظاهر على الشاشة", text: $code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.title2.monospaced())
            Button(phase == .verifying ? "بيتأكد..." : "تأكيد") {
                errorText = nil
                phase = .verifying
                pairing?.submit(code: code)
            }
            .disabled(code.count != 6 || phase == .verifying)
        } header: {
            Text("اكتب الكود (6 حروف/أرقام)")
        }
        Section {
            Button("إلغاء", role: .cancel) {
                pairing?.cancel()
                pairing = nil
                phase = .pick
            }
        }
    }

    private func begin(name: String, host: String) {
        guard !host.isEmpty else { return }
        errorText = nil
        code = ""
        do {
            let id = try CertManager.shared.identity()
            let p = PairingSession(host: host, identity: id)
            p.onNeedCode = { phase = .code }
            p.onCodeRejected = { msg in errorText = msg; phase = .code }
            p.onFailed = { msg in errorText = msg; phase = .pick; pairing = nil }
            p.onSuccess = {
                pairing = nil
                store.paired(host: host, name: name)
            }
            pairing = p
            phase = .connecting
            p.start()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
