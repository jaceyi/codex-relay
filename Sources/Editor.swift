import SwiftUI
import AppKit

struct Editor: View {
    @ObservedObject var panel: Panel
    let original: Provider?
    let close: () -> Void
    private let pasteboard: NSPasteboard
    private enum Section { case connection, models }
    private enum KeyAction { case refresh, copy }
    @State private var inProgress: KeyAction?
    @State private var needsAuthorization: KeyAction?
    @State private var sessionKey: String?
    @State private var section: Section
    @State private var name: String
    @State private var base: String
    @State private var key = ""
    @State private var lastCopy: UUID?
    @State private var models: [String]
    @State private var selected: Set<String>
    @State private var filter = ""
    @State private var verified: Bool
    @State private var issue = ""
    private var loading: Bool { inProgress == .refresh }
    @State private var request: Task<Void, Never>?
    @State private var generation = UUID()

    init(panel: Panel, original: Provider?, pasteboard: NSPasteboard = .general, close: @escaping () -> Void) {
        self.panel = panel; self.original = original; self.close = close
        self.pasteboard = pasteboard
        _section = State(initialValue: original == nil ? .connection : .models)
        _name = State(initialValue: original?.name ?? "")
        _base = State(initialValue: original?.base ?? "")
        _models = State(initialValue: original?.models ?? [])
        _selected = State(initialValue: Set(original?.selected ?? []))
        _verified = State(initialValue: original != nil)
    }
    private var cleanKey: String { key.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var cleanName: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var canSave: Bool { verified && inProgress == nil && !selected.isEmpty && !cleanName.isEmpty }
    private var canReuseKey: Bool {
        guard let original, let url = try? Endpoint.normalize(base) else { return false }
        return original.base == url.absoluteString
    }
    private func copyToClipboard(_ secret: String) throws {
        let item = NSPasteboardItem()
        guard item.setString(secret, forType: .string) else { throw SwitchError("无法准备要复制的密钥。") }
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.writeObjects([item]) else { throw SwitchError("复制失败，请再试一次。") }
        lastCopy = UUID()
    }

    private func endKeySession() {
        generation = UUID()
        request?.cancel()
        request = nil
        inProgress = nil
        needsAuthorization = nil
        sessionKey = nil
    }

    private func invalidate() {
        endKeySession()
        lastCopy = nil; verified = false; issue = ""; section = .connection
    }

    private func perform(_ action: KeyAction, authorize: Bool = false) {
        guard inProgress == nil, !authorize || needsAuthorization == action else { return }
        let typed = cleanKey
        let credential = canReuseKey ? original?.credential : nil
        let cached = credential == nil ? nil : sessionKey
        let address = base
        let ticket = UUID()
        generation = ticket
        inProgress = action
        needsAuthorization = nil
        issue = ""
        request = Task { @MainActor in
            defer { if generation == ticket { inProgress = nil } }
            guard !Task.isCancelled, generation == ticket else { return }
            do {
                let secret: String
                if !typed.isEmpty { secret = typed }
                else if let cached { secret = cached }
                else if let credential {
                    secret = try await Vault.readForEditor(credential, authorize: authorize)
                    guard !Task.isCancelled, generation == ticket else { return }
                    sessionKey = secret
                } else { throw SwitchError("请填写这个 API 地址对应的 API Key。") }
                guard !secret.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                    throw SwitchError("API Key 中不能包含换行或控制字符。")
                }
                switch action {
                case .copy:
                    try copyToClipboard(secret)
                case .refresh:
                    let result = try await Discovery.load(base: Endpoint.normalize(address), key: secret)
                    guard !Task.isCancelled, generation == ticket else { return }
                    models = result
                    selected.formIntersection(result)
                    verified = true; filter = ""; section = .models
                }
            } catch {
                guard !Task.isCancelled, generation == ticket else { return }
                lastCopy = nil
                if error is VaultError { needsAuthorization = action }
                else { issue = error.localizedDescription }
            }
        }
    }
    private func save() {
        do {
            let endpoint = try Endpoint.normalize(base)
            guard canSave else { throw SwitchError("请加载模型并勾选至少一项。") }
            guard cleanName.count <= 80, !cleanName.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }) else {
                throw SwitchError("厂商名称最多 80 个字符，且不能包含换行。")
            }
            guard !cleanKey.isEmpty || canReuseKey else { throw SwitchError("请重新输入密钥。") }
            var ids = models.filter(selected.contains)
            if let preferred = original?.selected.first, let i = ids.firstIndex(of:preferred) {
                ids.remove(at:i); ids.insert(preferred,at:0)
            }
            var p = original ?? Provider(name:cleanName,base:endpoint.absoluteString,credential:UUID(),models:[],selected:[])
            p.name=cleanName; p.base=endpoint.absoluteString; p.models=models; p.selected=ids
            try panel.settings.save(p,key:cleanKey.isEmpty ? nil : cleanKey,previous:original)
            panel.notice = "配置已更新。完全退出并重开 Codex 后生效。"
            panel.refresh(); close()
        } catch { issue=error.localizedDescription; panel.refresh() }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ActionButton(icon: "chevron.left", label: "返回主页") { close() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("back-home")
                VStack(alignment: .leading, spacing: 3) {
                    Text(original == nil ? "添加厂商" : "编辑厂商").font(.system(size: 20, weight: .semibold))
                    Text("使用兼容 OpenAI Responses API 的服务。").font(.system(size: 11)).foregroundStyle(Ink.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(WindowDragRegion())
            }.padding(.bottom, 13)

            HStack(spacing: 2) {
                tab("连接设置", .connection)
                tab("模型列表", .models)
            }
            .padding(3)
            .background(Ink.line.opacity(0.52), in: RoundedRectangle(cornerRadius: 8))
            .padding(.bottom, 12)

            if section == .connection {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        field("厂商名称") { TextField("例如：工作网关", text: $name) }
                        field("API 地址") {
                            TextField("https://api.example.com/v1", text: $base)
                                .onChange(of: base) { _ in invalidate() }
                        }
                        field("API Key") {
                            HStack(spacing: 7) {
                                SecureField(canReuseKey ? "已存入钥匙串，留空沿用" : "填写厂商密钥", text: $key)
                                    .onChange(of: key) { _ in invalidate() }
                                Button { perform(.copy) } label: {
                                    Label(lastCopy == nil ? "复制" : "已复制",
                                          systemImage: lastCopy == nil ? "doc.on.doc" : "checkmark")
                                        .font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 5).frame(height: 26).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).foregroundStyle(Ink.teal).handCursor()
                                .disabled(inProgress != nil || (cleanKey.isEmpty && !canReuseKey))
                                .help(cleanKey.isEmpty ? "复制上次保存的 API Key" : "复制当前填写的 API Key")
                                .accessibilityLabel("复制 API Key")
                            }
                        }
                    }.padding(1)
                }
            } else {
                modelList
            }

            if let action = needsAuthorization {
                HStack(spacing: 6) {
                    Text("这项密钥需要钥匙串授权。").font(.system(size: 11)).foregroundStyle(Ink.muted)
                    Spacer()
                    Button(action == .refresh ? "授权并刷新" : "授权并复制") { perform(action, authorize: true) }
                        .controlSize(.small).handCursor()
                }.padding(.top, 6)
            }
            if !issue.isEmpty {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11)).foregroundStyle(Color(red: 0.60, green: 0.20, blue: 0.13))
                    .lineLimit(3).textSelection(.enabled).padding(.top, 5)
            }
            Divider().overlay(Ink.line).padding(.top, 8).padding(.bottom, 9)
            HStack(spacing: 5) {
                if loading {
                    ProgressView().controlSize(.small)
                    Text("正在读取模型…")
                } else if section == .connection {
                    Label("密钥保存在系统钥匙串", systemImage: "lock")
                } else {
                    Text("已选 " + String(selected.count) + " / " + String(models.count) + " 个模型")
                }
                Spacer()
                if section == .connection {
                    let ready = inProgress == nil && !cleanName.isEmpty && !base.isEmpty && (!cleanKey.isEmpty || canReuseKey)
                    Button(verified ? "查看模型" : "加载模型") {
                        if verified { section = .models } else { perform(.refresh) }
                    }
                    .buttonStyle(PrimaryButton()).disabled(!ready).opacity(ready ? 1 : 0.44)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("保存并启用") { save() }.buttonStyle(PrimaryButton()).disabled(!canSave)
                        .opacity(canSave ? 1 : 0.44).keyboardShortcut(.defaultAction)
                }
            }.font(.system(size: 11)).foregroundStyle(Ink.muted)
        }
        .padding(.horizontal, 21).padding(.top, 5).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Ink.text).background(Ink.paper).preferredColorScheme(.light)
        .task(id: lastCopy) {
            guard lastCopy != nil else { return }
            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            lastCopy = nil
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in endKeySession() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in endKeySession() }
        .onDisappear { endKeySession() }
    }

    private func tab(_ title: String, _ destination: Section) -> some View {
        let enabled = destination == .connection || verified
        return Button {
            section = destination
        } label: {
            Text(title).font(.system(size: 12, weight: section == destination ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 25)
                .background(section == destination ? .white : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).handCursor().disabled(!enabled).opacity(enabled ? 1 : 0.5)
        .accessibilityAddTraits(section == destination ? .isSelected : [])
    }

    private var modelList: some View {
        let matches = filter.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(filter) }
        let checked = matches.filter(selected.contains)
        let unchecked = matches.filter { !selected.contains($0) }

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                    TextField("搜索模型", text: $filter).textFieldStyle(.plain)
                    if !filter.isEmpty { ActionButton(icon: "xmark.circle.fill", label: "清除搜索") { filter = "" } }
                }
                .font(.system(size: 12)).padding(.horizontal, 9).frame(height: 30)
                .background(.white, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line).allowsHitTesting(false))
                ActionButton(icon: "arrow.clockwise", label: "重新加载模型") { perform(.refresh) }.disabled(inProgress != nil)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(checked + unchecked, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 0) {
                            if !checked.isEmpty && id == unchecked.first {
                                Divider().padding(.vertical, 5).allowsHitTesting(false).accessibilityHidden(true)
                            }
                            Toggle(isOn: Binding(get: { selected.contains(id) }, set: { checked in
                                if checked { selected.insert(id) } else { selected.remove(id) }
                            })) {
                                Text(id).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                                    .truncationMode(.middle).help(id)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.toggleStyle(.checkbox).tint(Ink.teal).handCursor().frame(height: 29)
                        }
                    }
                    if matches.isEmpty { Text("未找到匹配模型").font(.caption).foregroundStyle(Ink.muted).padding(.vertical, 8) }
                }.padding(.horizontal, 4)
            }.clipHandCursors()
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.muted)
            content().textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9)
                .frame(height: 30).background(.white, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.line).allowsHitTesting(false))
                .accessibilityLabel(label)
        }
    }
}
