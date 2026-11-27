import SwiftUI
import AppKit

enum Ink {
    static let text = Color(red: 0.09, green: 0.18, blue: 0.20)
    static let muted = Color(red: 0.29, green: 0.39, blue: 0.40)
    static let teal = Color(red: 0.03, green: 0.39, blue: 0.38)
    static let mint = Color(red: 0.84, green: 0.94, blue: 0.90)
    static let line = Color(red: 0.84, green: 0.88, blue: 0.87)
    static let paper = Color(red: 0.975, green: 0.982, blue: 0.975)
}

struct RelayMark: View {
    var body: some View {
        Canvas { context, size in
            context.withCGContext { RelayIcon.draw(in: $0, side: min(size.width, size.height)) }
        }.accessibilityHidden(true)
    }
}

struct WindowDragRegion: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.toolTip = "拖动窗口"
        handle.setAccessibilityElement(false)
        return handle
    }
    func updateNSView(_ nsView: Handle, context: Context) {}
}

struct RouteDrawing: View {
    let official: Bool
    var body: some View {
        Canvas { ctx, size in
            let start = CGPoint(x:4,y:size.height/2), junction = CGPoint(x:27,y:size.height/2)
            func trace(_ y: CGFloat, active: Bool) {
                var p = Path(); p.move(to:start); p.addLine(to:junction)
                p.addCurve(to:CGPoint(x:53,y:y),control1:CGPoint(x:39,y:junction.y),control2:CGPoint(x:39,y:y))
                p.addLine(to:CGPoint(x:75,y:y))
                let color = active ? Ink.teal : Color(red:0.62,green:0.77,blue:0.72)
                ctx.stroke(p,with:.color(color),style:StrokeStyle(lineWidth:active ? 2.5 : 1.5,lineCap:.round))
                let dot = Path(ellipseIn:CGRect(x:71,y:y-4,width:8,height:8))
                ctx.fill(dot,with:.color(active ? Ink.teal : Ink.mint))
                ctx.stroke(dot,with:.color(color),lineWidth:1.4)
            }
            trace(official ? 38 : 7,active:false); trace(official ? 7 : 38,active:true)
            ctx.fill(Path(ellipseIn:CGRect(x:0,y:start.y-4,width:8,height:8)),with:.color(Ink.teal))
        }.frame(width:80,height:45).accessibilityHidden(true)
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.semibold))
            .foregroundStyle(.white).padding(.horizontal,15).frame(height:33)
            .background(Ink.teal.opacity(configuration.isPressed ? 0.76 : 1),in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
            .handCursor()
    }
}
struct ActionButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:13,weight:.medium)).frame(width:29,height:29)
                .background(over ? Ink.line.opacity(0.55) : .clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).handCursor().foregroundStyle(Ink.muted).help(label).accessibilityLabel(label).onHover { over = $0 }
    }
}

@MainActor final class Panel: ObservableObject {
    let settings: Settings
    @Published var book = Library()
    @Published var config: ParsedConfig?
    @Published var apiLogin = false
    @Published var notice = ""
    @Published var problem: String?
    init(settings: Settings = .live) { self.settings = settings; refresh() }
    func refresh() {
        do {
            book = try settings.readLibrary()
            let parsed = try settings.readConfig().2
            apiLogin = settings.usesAPIKeyFile(parsed)
            config = parsed
        }
        catch { config = nil; problem = error.localizedDescription }
    }
    var active: Provider? {
        book.providers.first { $0.route == config?.values["model_provider"] }
    }
    var official: Bool { config?.isOfficial == true && (!apiLogin || config?.values["forced_login_method"] == "chatgpt") }
    func switchTo(_ p: Provider?) {
        do {
            try settings.activate(id:p?.id)
            notice = "配置已更新。完全退出并重开 Codex 后生效。"
        } catch { problem = error.localizedDescription }
        refresh()
    }
}

private struct EditorTarget: Identifiable { var id = UUID(); var provider: Provider? }

struct Dashboard: View {
    @ObservedObject var panel: Panel
    @State private var editor: EditorTarget?
    @State private var deletion: Provider?
    @State private var overAdd = false

    private var title: String {
        if panel.config == nil { return "配置待检查" }
        if panel.official { return "ChatGPT 默认账号" }
        if panel.config?.isOfficial == true && panel.apiLogin { return "API Key 登录" }
        return panel.active?.name ?? "外部配置"
    }
    var body: some View {
        Group {
            if let editor {
                Editor(panel: panel, original: editor.provider) { self.editor = nil }
                    .id(editor.id)
            } else {
                overview
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.paper)
        .preferredColorScheme(.light)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in panel.refresh() }
    }

    private var overview: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                HStack(spacing:9) {
                    RelayMark().frame(width:43,height:43)
                    VStack(alignment:.leading,spacing:1) {
                        Text("Relay").font(.system(size:25,weight:.semibold)).tracking(-1)
                        Text("Codex 模型切换器").font(.system(size:11)).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength:0)
                }
                .overlay(WindowDragRegion())
                ActionButton(icon:"folder",label:"打开 Codex 配置目录") {
                    let dir = panel.settings.codex
                    if FileManager.default.fileExists(atPath:dir.path) { NSWorkspace.shared.open(dir) }
                    else { panel.problem = "Codex 尚未创建配置目录，请先打开 Codex。" }
                }
            }.padding(.bottom,15)
            HStack {
                VStack(alignment:.leading,spacing:7) {
                    HStack(spacing:6) {
                        Circle().fill(Ink.teal).frame(width:6,height:6)
                        Text("当前配置").font(.system(size:11,weight:.semibold)).foregroundStyle(Ink.teal)
                    }
                    Text(title).font(.system(size:21,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(panel.official ? (panel.apiLogin ? "请在 Codex 中登录 ChatGPT" : "使用 ChatGPT 登录") : (panel.active.map { "\($0.selected.count) 个模型已启用" } ?? "检查或切换下方配置"))
                        .font(.system(size:11)).foregroundStyle(Ink.muted)
                }
                Spacer(minLength:12)
                RouteDrawing(official:panel.official)
            }.padding(.horizontal,17).frame(maxWidth:.infinity).frame(height:99)
                .background(Ink.mint,in:RoundedRectangle(cornerRadius:13))
            Text("账号与厂商").font(.system(size:13,weight:.semibold))
                .padding(.top,19).padding(.bottom,10)
            ScrollView {
                VStack(spacing:0) {
                    row(name:"ChatGPT 默认账号", subtitle:"OpenAI",icon:"person.crop.circle", active:panel.official, provider:nil)
                    ForEach(panel.book.providers) { p in
                        Divider().overlay(Ink.line).padding(.leading,53)
                        row(name:p.name,subtitle:"\(URL(string:p.base)?.host ?? p.base)  ·  \(p.selected.count) 个模型",
                            icon:"server.rack",active:panel.active?.id == p.id,provider:p)
                    }
                }.background(.white,in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Ink.line,lineWidth:0.8))
                Button { editor = EditorTarget() } label: {
                    HStack(spacing:10) {
                        Image(systemName:"plus.circle").font(.system(size:18))
                        Text("添加自定义厂商").font(.system(size:12,weight:.medium))
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                    }
                    .padding(.horizontal,15)
                    .frame(maxWidth:.infinity, minHeight:44)
                    .foregroundStyle(overAdd ? Ink.teal : Ink.muted)
                    .background(overAdd ? Ink.mint.opacity(0.45) : .clear, in:RoundedRectangle(cornerRadius:9))
                    .overlay {
                        RoundedRectangle(cornerRadius:9)
                            .strokeBorder(overAdd ? Ink.teal : Ink.line, style:StrokeStyle(lineWidth:1,dash:[3,3]))
                            .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .handCursor()
                .onHover { overAdd = $0 }
                .accessibilityIdentifier("add-provider")
                .padding(.top,3)
            }.clipHandCursors().frame(maxWidth:.infinity, maxHeight:.infinity)
            Divider().overlay(Ink.line).padding(.top,10)
            HStack(spacing:7) {
                Image(systemName:panel.notice.isEmpty ? "externaldrive" : "checkmark.circle")
                Text(panel.notice.isEmpty ? panel.settings.codex.path.replacingOccurrences(of:FileManager.default.homeDirectoryForCurrentUser.path + "/",with:"~/") + "/config.toml" : panel.notice)
                    .lineLimit(2)
                Spacer()
                ActionButton(icon:"arrow.clockwise",label:"重新读取配置") { panel.refresh() }
            }.font(.system(size:10.5)).foregroundStyle(Ink.muted).padding(.top,4)
        }.padding(.horizontal,21).padding(.top,5).padding(.bottom,8)
            .foregroundStyle(Ink.text).background(Ink.paper).preferredColorScheme(.light)
            .alert("配置提示",isPresented:Binding(get:{ panel.problem != nil && editor == nil },set:{ if !$0 {panel.problem=nil} })) {
                Button("知道了") { panel.problem=nil }
            } message:{ Text(panel.problem ?? "") }
            .alert("移除「\(deletion?.name ?? "")」？",isPresented:Binding(get:{deletion != nil},set:{if !$0 {deletion=nil}}),presenting:deletion) { p in
                Button("取消",role:.cancel) {}
                Button("移除厂商",role:.destructive) {
                    do { try panel.settings.delete(p); panel.notice = "厂商已移除。" }
                    catch { panel.problem = error.localizedDescription }
                    panel.refresh()
                }
            } message:{ p in Text(panel.active?.id == p.id ? "将切回 ChatGPT 并移除该厂商的密钥。重开 Codex 后生效。" : "已保存的模型选择和该厂商的密钥将一并移除。") }
    }
    private func row(name:String,subtitle:String,icon:String,active:Bool,provider:Provider?) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).font(.system(size:18,weight:.regular)).foregroundStyle(active ? Ink.teal : Ink.muted)
                .frame(width:32,height:32).background(active ? Ink.mint.opacity(0.65) : Ink.paper,in:RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:3) {
                Text(name).font(.system(size:13,weight:.semibold)).lineLimit(1)
                Text(subtitle).font(.system(size:10.5)).foregroundStyle(Ink.muted).lineLimit(1)
            }
            Spacer(minLength:4)
            if let provider, !panel.settings.hasKey(provider.credential) {
                Button("填写密钥") { editor = EditorTarget(provider: provider) }
                    .buttonStyle(.bordered).controlSize(.small).handCursor()
            } else if active {
                Label("使用中",systemImage:"checkmark").font(.system(size:10,weight:.semibold)).foregroundStyle(Ink.teal)
            } else {
                Button("切换") { panel.switchTo(provider) }.buttonStyle(.bordered).controlSize(.small).handCursor()
            }
            if let provider {
                Menu {
                    Button("编辑厂商与模型") { editor=EditorTarget(provider:provider) }
                    Button("移除厂商",role:.destructive) { deletion=provider }
                } label:{ Image(systemName:"ellipsis").frame(width:20,height:25) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().handCursor().accessibilityLabel("管理" + provider.name)
            }
        }.padding(.horizontal,12).frame(height:56)
    }
}
