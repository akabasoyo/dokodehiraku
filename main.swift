// ドコデヒラク: リンクを開くたびに、Google Chromeのどのプロファイルで開くかを選べるmacOSアプリ
// Copyright (C) 2026 紅羽そよ
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ServiceManagement
import SwiftUI

/// 表示する名前。Info.plistを替えるだけで別の名前のアプリを作れる
let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "ドコデヒラク"

let chromeID = "com.google.Chrome"
let chromeData = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Google/Chrome")

let safariID = "@safari"
let incognitoID = "@incognito"

/// 一覧の1項目。Chromeのプロファイルのほか、Safariとシークレットウィンドウも同じように扱う
struct Profile: Identifiable {
    let id: String      // Chromeはディレクトリ名 ("Profile 2" など)
    let name: String
    let image: NSImage?
    var isChromeProfile: Bool { id != safariID && id != incognitoID }
}

func loadProfiles() -> [Profile] {
    var items = loadChromeProfiles()
    if items.isEmpty { items = [Profile(id: "Default", name: "Chrome", image: nil)] }
    items.append(Profile(id: incognitoID, name: "シークレットウィンドウ", image: nil))
    if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
        items.append(Profile(id: safariID, name: "Safari", image: NSWorkspace.shared.icon(forFile: safari.path)))
    }
    // 自分で並べ替えた順を優先し、まだ並べ替えていない新しい項目は最後に置く
    let custom = UserDefaults.standard.stringArray(forKey: "profileOrder") ?? []
    return custom.compactMap { id in items.first { $0.id == id } } + items.filter { !custom.contains($0.id) }
}

/// 表示のたびに読み直すので、Chrome側の追加・改名がそのまま反映される
func loadChromeProfiles() -> [Profile] {
    guard let data = try? Data(contentsOf: chromeData.appendingPathComponent("Local State")),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let section = root["profile"] as? [String: Any],
          let cache = section["info_cache"] as? [String: [String: Any]] else { return [] }
    var order = (section["profiles_order"] as? [String] ?? []).filter { cache[$0] != nil }
    order += cache.keys.filter { !order.contains($0) }.sorted()
    return order.map { dir in
        let info = cache[dir]!
        var image: NSImage?
        if let file = info["gaia_picture_file_name"] as? String, !file.isEmpty {
            image = NSImage(contentsOf: chromeData.appendingPathComponent(dir).appendingPathComponent(file))
        }
        return Profile(id: dir, name: info["name"] as? String ?? dir, image: image)
    }
}

/// 非表示のほうを保存するので、Chromeで新しく作ったプロファイルは最初から表示される
var hiddenProfiles: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "hiddenProfiles") ?? []) }
    set { UserDefaults.standard.set(newValue.sorted(), forKey: "hiddenProfiles") }
}

/// 未設定ならfalseになるので、最初はオフ
var showsMenuBarIcon: Bool {
    get { UserDefaults.standard.bool(forKey: "showMenuBarIcon") }
    set { UserDefaults.standard.set(newValue, forKey: "showMenuBarIcon") }
}

func visibleProfiles() -> [Profile] {
    let all = loadProfiles(), hidden = hiddenProfiles
    let visible = all.filter { !hidden.contains($0.id) }
    return visible.isEmpty ? all : visible
}

func openURLs(_ urls: [URL], with item: Profile) {
    switch item.id {
    case safariID:
        guard let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            showError("Safariが見つかりません。")
            return
        }
        NSWorkspace.shared.open(urls, withApplicationAt: safari, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { showError(error.localizedDescription) } }
        }
    case incognitoID:
        // シークレットもプロファイルに属するので、一覧で一番上のChromeプロファイルのものを使う
        let owner = visibleProfiles().first(where: \.isChromeProfile) ?? loadProfiles().first(where: \.isChromeProfile)
        openInChrome(urls, profile: owner?.id, incognito: true)
    default:
        openInChrome(urls, profile: item.id)
    }
}

func openInChrome(_ urls: [URL], profile: String?, incognito: Bool = false) {
    guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeID) else {
        showError("Google Chromeが見つかりません。")
        return
    }
    let arguments = (profile.map { ["--profile-directory=\($0)"] } ?? [])
        + (incognito ? ["--incognito"] : []) + urls.map(\.absoluteString)
    // Chromeの応答を待つ間、画面を止めない
    DispatchQueue.global(qos: .userInitiated).async {
        let sent = sendToRunningChrome(chrome, arguments: arguments)
        DispatchQueue.main.async {
            if sent {
                bringChromeForward()
            } else {
                launchChrome(chrome, arguments: arguments)
            }
        }
    }
}

/// 起動済みのChromeへ引数を直接渡す。渡せたらtrue。
/// Chromeは二重起動を防ぐための受け口（ソケット）を持っていて、あとから起動したChromeはここへ引数を渡して終了する。
/// それと同じことをこのアプリから行う。新しいプロセスを起動しないので、Chromeの更新後などに
/// macOSの起動時チェックで数秒待たされることがない。
/// Chromeが動いていない、受け口が見つからない、仕様が変わったなどのときはfalseを返し、launchChromeに任せる
func sendToRunningChrome(_ chrome: URL, arguments: [String]) -> Bool {
    let link = chromeData.appendingPathComponent("SingletonSocket")
    guard var path = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return false }
    if !path.hasPrefix("/") { path = chromeData.appendingPathComponent(path).path }

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8)
    guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }

    let executable = chrome.appendingPathComponent("Contents/MacOS/Google Chrome").path
    // 形式: START、作業フォルダ、コマンドライン引数を、0のバイトで区切って並べる
    let message = Array((["START", NSHomeDirectory(), executable] + arguments).joined(separator: "\0").utf8)
    guard message.count < 30_000 else { return false }  // Chromeが受け取れる長さに上限がある

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connected == 0 else { return false }

    var sent = 0
    while sent < message.count {
        let n = message[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard n > 0 else { return false }
        sent += n
    }
    shutdown(fd, SHUT_WR)

    var reply = [UInt8](repeating: 0, count: 16)
    let n = read(fd, &reply, reply.count)
    // 全部送ったあとで返事が時間切れになったときは、Chromeが忙しいだけなので渡せたものとして扱う。
    // ここで起動し直すと、同じページが2回開いてしまう
    if n < 0 { return errno == EAGAIN || errno == EWOULDBLOCK }
    return String(decoding: reply.prefix(n), as: UTF8.self).hasPrefix("ACK")
}

/// 直接渡したときは、Chromeを自分で前面に出す
func bringChromeForward() {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: chromeID)
        .first(where: { !$0.isTerminated }) else { return }
    NSApp.yieldActivation(to: app)
    app.activate(from: .current, options: [])
}

/// Chromeを起動して開く。Chromeが動いていないときと、直接渡せなかったときに使う
func launchChrome(_ chrome: URL, arguments: [String]) {
    let config = NSWorkspace.OpenConfiguration()
    // 起動済みのChromeにも引数を渡すため。新プロセスは既存のChromeへURLを渡してすぐ終了する
    config.createsNewApplicationInstance = true
    config.arguments = arguments
    NSWorkspace.shared.openApplication(at: chrome, configuration: config) { _, error in
        if let error { DispatchQueue.main.async { showError(error.localizedDescription) } }
    }
}

func showError(_ text: String, title: String = "リンクを開けませんでした") {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.runModal()
}

final class Model: ObservableObject {
    @Published var urls: [URL] = []
    @Published var profiles: [Profile] = []
    @Published var selected = 0
}

struct PickerView: View {
    @ObservedObject var model: Model
    let choose: (Int) -> Void
    let openSettings: () -> Void

    var title: String {
        guard let first = model.urls.first else { return "" }
        let host = first.isFileURL ? first.lastPathComponent : (first.host ?? first.absoluteString)
        return model.urls.count > 1 ? "\(host) ほか\(model.urls.count - 1)件" : host
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(model.urls.first?.absoluteString ?? "")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 8).padding(.bottom, 6)
            ForEach(Array(model.profiles.enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 10) {
                    Avatar(profile: p)
                    Text(p.name).lineLimit(1)
                    Spacer()
                    if i < 10 { Text("\((i + 1) % 10)").font(.callout.monospacedDigit()).opacity(0.6) }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .foregroundStyle(i == model.selected ? Color.white : Color.primary)
                .background(i == model.selected ? Color.accentColor : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
                .onHover { if $0 { model.selected = i } }
                .onTapGesture { choose(i) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(p.name)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { choose(i) }
            }
            HStack {
                Text("数字キーで選択 ・ ↑↓ + Return ・ Escで取消")
                Spacer()
                Button(action: openSettings) { Image(systemName: "gearshape").font(.callout) }
                    .buttonStyle(.plain).help("一覧の項目と順番を設定").accessibilityLabel("設定")
            }
            .font(.caption2).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 6)
        }
        .padding(10)
        .frame(width: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct Avatar: View {
    let profile: Profile
    var body: some View {
        if profile.id == safariID, let image = profile.image {
            Image(nsImage: image).resizable().frame(width: 28, height: 28).frame(width: 26, height: 26)
        } else if profile.id == incognitoID {
            Image(systemName: "eyeglasses").font(.callout.bold()).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Color(white: 0.3), in: Circle())
        } else if let image = profile.image {
            Image(nsImage: image).resizable().frame(width: 26, height: 26).clipShape(Circle())
        } else {
            Text(String(profile.name.prefix(1))).font(.callout.bold()).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Color.gray, in: Circle())
        }
    }
}

final class PickerPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    // 日本語入力がオンでもキーを受け取れるよう、入力処理より先に拾う
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

struct SetupView: View {
    let onChange: () -> Void
    let onMenuBarChange: () -> Void
    @State var menuBarIcon = showsMenuBarIcon
    @State var profiles = loadProfiles()
    @State var hidden = hiddenProfiles
    @State var draggingID: String?
    @State var dragStart = 0
    @State var dragOffset: CGFloat = 0
    @State var isDefault = AppDelegate.isDefaultBrowser
    @State var loginStatus = SMAppService.mainApp.status
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var loginToggle: Binding<Bool> {
        Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                showError(error.localizedDescription, title: "自動起動の設定を変更できませんでした")
            }
            loginStatus = SMAppService.mainApp.status
        })
    }

    var visibleCount: Int { profiles.filter { !hidden.contains($0.id) }.count }

    static let rowHeight: CGFloat = 36

    func dragReorder(_ p: Profile) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("profiles"))
            .onChanged { value in
                guard let index = profiles.firstIndex(where: { $0.id == p.id }) else { return }
                if draggingID != p.id { draggingID = p.id; dragStart = index }
                let moved = Int((value.translation.height / Self.rowHeight).rounded())
                let target = max(0, min(profiles.count - 1, dragStart + moved))
                if target != index {
                    withAnimation(.easeOut(duration: 0.15)) { profiles.insert(profiles.remove(at: index), at: target) }
                }
                dragOffset = value.translation.height - CGFloat(target - dragStart) * Self.rowHeight
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.15)) { draggingID = nil; dragOffset = 0 }
                UserDefaults.standard.set(profiles.map(\.id), forKey: "profileOrder")
                onChange()
            }
    }

    func toggle(_ p: Profile) -> Binding<Bool> {
        Binding(get: { !hidden.contains(p.id) }, set: { on in
            if on { hidden.remove(p.id) } else { hidden.insert(p.id) }
            hiddenProfiles = hidden
            onChange()
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(appName).font(.title2.bold())
            Text(isDefault
                 ? "設定済みです。リンクをクリックすると、どこで開くかを選ぶ画面が出ます。"
                 : "既定のブラウザに設定すると、リンクをクリックするたびに、どこで開くかを選べます。")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("一覧に表示する項目").font(.headline)
            VStack(spacing: 0) {
                ForEach(profiles) { p in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Avatar(profile: p)
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Toggle(p.name, isOn: toggle(p)).labelsHidden().toggleStyle(.switch)
                            // 最後の1つはオフにできない
                            .disabled(!hidden.contains(p.id) && visibleCount <= 1)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: Self.rowHeight)
                    .background(draggingID == p.id ? Color.primary.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                    .offset(y: draggingID == p.id ? dragOffset : 0)
                    .zIndex(draggingID == p.id ? 1 : 0)
                    .gesture(dragReorder(p))
                }
            }
            .coordinateSpace(name: "profiles")
            Text("ドラッグで順番を入れ替えられます。1つだけ表示にすると、選択画面を出さずに直接開きます。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ログイン時に自動で起動")
                    Text("ウィンドウは出さずに、裏で起動します。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("ログイン時に自動で起動", isOn: loginToggle).labelsHidden().toggleStyle(.switch)
            }
            if loginStatus == .requiresApproval {
                Button("システム設定で許可する") { SMAppService.openSystemSettingsLoginItems() }
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("メニューバーにアイコンを表示")
                    Text("アイコンから、設定を開いたりアプリを終了したりできます。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("メニューバーにアイコンを表示", isOn: $menuBarIcon).labelsHidden().toggleStyle(.switch)
                    .onChange(of: menuBarIcon) { _, on in
                        showsMenuBarIcon = on
                        onMenuBarChange()
                    }
            }
            Divider()
            HStack {
                if isDefault {
                    Button("Chromeに戻す") {
                        if let c = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeID) {
                            AppDelegate.setDefault(c)
                        }
                    }
                } else {
                    Button("既定のブラウザに設定") { AppDelegate.setDefault(Bundle.main.bundleURL) }
                        .keyboardShortcut(.defaultAction)
                }
                Spacer()
                Button("アプリを終了") { NSApp.terminate(nil) }
            }
        }
        .padding(20).frame(width: 420)
        .onReceive(timer) { _ in
            isDefault = AppDelegate.isDefaultBrowser
            loginStatus = SMAppService.mainApp.status
            guard draggingID == nil else { return }
            let latest = loadProfiles()
            if latest.map(\.id) != profiles.map(\.id) || latest.map(\.name) != profiles.map(\.name) {
                profiles = latest
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model()
    var panel: PickerPanel?
    var setup: NSWindow?
    var statusItem: NSStatusItem?
    var receivedURL = false

    static var isDefaultBrowser: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    static func setDefault(_ app: URL) {
        // macOSが確認ダイアログを出す。httpを変更するとhttpsも一緒に変わる
        NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http") { _ in }
    }

    /// ログイン項目として起動されたとき、macOSは起動イベントに印を付ける
    static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // 「再ログイン時にウィンドウを再度開く」による起動では印が付かないので、対象から外す
        NSApp.disableRelaunchOnLogin()
        updateStatusItem()
        if Self.launchedAtLogin { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if !self.receivedURL { self.showSetup() }
        }
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if panel == nil { showSetup() }
        return false
    }

    func application(_ app: NSApplication, open urls: [URL]) { receive(urls) }

    func application(_ app: NSApplication, continue activity: NSUserActivity,
                     restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
        guard let url = activity.webpageURL else { return false }
        receive([url])
        return true
    }

    func receive(_ urls: [URL]) {
        receivedURL = true
        let ok = urls.filter { ["http", "https", "file"].contains($0.scheme?.lowercased() ?? "") }
        guard !ok.isEmpty else { return }
        model.urls += ok
        if panel == nil { showPicker() }
    }

    func showPicker() {
        model.profiles = visibleProfiles()
        guard model.profiles.count > 1 else {
            let urls = model.urls
            model.urls = []
            if let only = model.profiles.first { openURLs(urls, with: only) }
            return
        }
        let last = UserDefaults.standard.string(forKey: "lastProfile")
        model.selected = model.profiles.firstIndex { $0.id == last } ?? 0

        let host = NSHostingView(rootView: PickerView(
            model: model,
            choose: { [weak self] in self?.choose($0) },
            openSettings: { [weak self] in self?.showSetup() }))
        let size = host.fittingSize
        let p = PickerPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.onKey = { [weak self] in self?.handleKey($0) ?? false }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let area = (screen?.visibleFrame ?? .zero).insetBy(dx: 8, dy: 8)
        p.setFrameOrigin(NSPoint(
            x: max(area.minX, min(mouse.x - size.width / 2, area.maxX - size.width)),
            y: max(area.minY, min(mouse.y - size.height + 30, area.maxY - size.height))))
        panel = p
        p.makeKeyAndOrderFront(nil)
    }

    /// 選択画面を開いたまま設定を変えたとき、一覧と大きさを合わせる
    func refreshPicker() {
        guard let p = panel, let host = p.contentView else { return }
        let current = model.profiles.indices.contains(model.selected) ? model.profiles[model.selected].id : nil
        model.profiles = visibleProfiles()
        model.selected = model.profiles.firstIndex { $0.id == current } ?? 0
        DispatchQueue.main.async {
            let size = host.fittingSize
            let bottom = p.screen?.visibleFrame.minY ?? 0
            p.setFrame(NSRect(x: p.frame.minX, y: max(bottom + 8, p.frame.maxY - size.height),
                              width: size.width, height: size.height), display: true)
            p.invalidateShadow()
        }
    }

    func handleKey(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let digits: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8, 29: 9,
                                     83: 0, 84: 1, 85: 2, 86: 3, 87: 4, 88: 5, 89: 6, 91: 7, 92: 8, 82: 9]
        let count = model.profiles.count
        switch e.keyCode {
        case 53: close()
        case 36, 76: if !e.isARepeat { choose(model.selected) }
        case 125: model.selected = (model.selected + 1) % count
        case 126: model.selected = (model.selected + count - 1) % count
        default:
            guard let i = digits[e.keyCode], !e.isARepeat else { return false }
            choose(i)
        }
        return true
    }

    func choose(_ i: Int) {
        guard panel != nil, model.profiles.indices.contains(i) else { return }
        let item = model.profiles[i], urls = model.urls
        UserDefaults.standard.set(item.id, forKey: "lastProfile")
        close()
        openURLs(urls, with: item)
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        model.urls = []
    }

    func updateStatusItem() {
        guard showsMenuBarIcon else {
            if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "person.crop.circle",
                                     accessibilityDescription: appName)
        item.button?.toolTip = appName
        let menu = NSMenu()
        menu.addItem(withTitle: "設定を開く…", action: #selector(openSetup), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "\(appName)を終了", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "").target = NSApp
        item.menu = menu
        statusItem = item
    }

    /// 設定画面は1秒ごとに状態を読み直すので、閉じたら中身ごと破棄して止める
    func windowWillClose(_ notification: Notification) {
        guard let w = setup, notification.object as? NSWindow === w else { return }
        setup = nil
        DispatchQueue.main.async { w.contentViewController = nil }
    }

    @objc func openSetup() { showSetup() }

    func showSetup() {
        if setup == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(
                onChange: { [weak self] in self?.refreshPicker() },
                onMenuBarChange: { [weak self] in self?.updateStatusItem() })))
            w.title = appName
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            setup = w
        }
        NSApp.activate(ignoringOtherApps: true)
        setup?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
