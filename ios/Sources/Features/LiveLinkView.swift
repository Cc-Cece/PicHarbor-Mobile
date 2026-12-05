import SwiftUI
import Photos
import PhotosUI
import AVFoundation
import UIKit

struct LiveLinkView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @ObservedObject private var link = LiveLinkController.shared
    @ObservedObject private var localScanner = LocalAvailabilityScanner.shared
    @State private var scan = false
    @State private var manual = false
    @State private var scopePicker = false
    @State private var changeComputerDialog = false
    @State private var forget = false
    @State private var showTemporaryBindForm = false
    @State private var serialInput = ""
    @State private var host = ""
    @State private var port = ""
    @State private var fingerprint = ""
    @State private var code = ""
    @State private var scanned = ""
    @State private var scannedHost = ""
    @State private var altHosts: [String] = []
    @State private var filling = false
    @State private var selectedImage: PhotosPickerItem?
    @State private var readingImage = false
    @State private var all = true
    @State private var albums = Set<String>()
    @State private var initializedScope = false
    @FocusState private var focused: String?

    private var assets: [PHAsset] {
        if all { return model.library.assets }
        if albums.isEmpty { return [] }
        var draft = model.settings; draft.selectedAlbums = Array(albums)
        return model.library.scope(draft)
    }

    private var manualReady: Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LiveLinkCheck.isIPv4(h), LiveLinkCheck.port(port) != nil,
              (pin.count == 16 || pin.count == 64), LiveLinkCheck.isHex(pin) else { return false }
        if !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return LiveLinkCheck.pairingCode(code) != nil }
        return link.saved.map { $0.host == h && String($0.port) == port && $0.fingerprint.hasPrefix(pin) } ?? false
    }

    var body: some View {
        Form {
            stepOneSection
            stepTwoSection
            if link.busy || link.started || !link.message.isEmpty {
                Section(L10n.text("传输状态")) {
                    if link.busy { ProgressView(value: link.fraction) { Text(link.status) } }
                    else if !link.status.isEmpty { Text(link.status) }
                    if !link.currentFile.isEmpty { Text(link.currentFile).font(.caption).lineLimit(1).truncationMode(.middle) }
                    if link.started {
                        Text(L10n.text("已发送 {0}，电脑已有 {1}，跳过 {2}。", [String(link.sentCount), String(link.hadCount), String(link.skipped)]))
                            .font(.footnote).foregroundStyle(.secondary)
                        if link.failedCount > 0 { Text(L10n.text("未能发送 {0} 项。", [String(link.failedCount)])).font(.footnote) }
                    }
                    if !link.message.isEmpty { Text(link.message).font(.footnote) }
                }
            }
        }
        .navigationTitle(L10n.text("传输到电脑")).navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(L10n.text("完成")) { focused = nil } } }
        .onAppear {
            link.autoConnectIfSaved()
            localScanner.scheduleScan(assets: model.library.assets, revision: model.library.revision)
            if !initializedScope { albums = Set(model.settings.selectedAlbums); all = albums.isEmpty; initializedScope = true }
        }
        .onDisappear { if !scan { link.stop() } }
        .onChange(of: fingerprint) { _, value in
            guard !filling else { return }
            let prefix = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !scanned.isEmpty, !scanned.lowercased().hasPrefix(prefix) { scanned = "" }
        }
        .sheet(isPresented: $scan) { LiveLinkScanner(onCode: fillAndConnect) }
        .sheet(isPresented: $scopePicker) {
            NavigationStack {
                Form {
                    Section {
                        Toggle(L10n.text("全部可访问照片与视频"), isOn: $all)
                        ForEach(model.library.albums) { album in
                            Button {
                                if all { albums = []; all = false }
                                if albums.contains(album.id) { albums.remove(album.id) } else { albums.insert(album.id) }
                            } label: {
                                HStack { Text(album.title).foregroundStyle(.primary); Spacer(); Text(album.count.formatted()).foregroundStyle(.secondary); if !all && albums.contains(album.id) { Image(systemName: "checkmark") } }
                            }
                        }
                    } footer: { Label(L10n.text("仅用于本次传输，不改变自动备份。无需 Google 账号。"), systemImage: "info.circle") }
                }.navigationTitle(L10n.text("发送范围")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("完成")) { scopePicker = false } } }
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .confirmationDialog(L10n.text("更换电脑或断开连接？"), isPresented: $changeComputerDialog, titleVisibility: .visible) {
            Button(L10n.text("断开并重新扫码")) {
                link.disconnect()
                scan = true
            }
            Button(L10n.text("断开连接")) {
                link.disconnect()
            }
            Button(L10n.text("忘记这台电脑"), role: .destructive) {
                clearFormIfMatchesSaved()
                link.forget()
            }
        } message: { Text(L10n.text("断开后可重新扫码连接其他电脑，已发送的文件会保留。")) }
        .confirmationDialog(L10n.text("忘记这台电脑？"), isPresented: $forget, titleVisibility: .visible) {
            Button(L10n.text("忘记这台电脑"), role: .destructive) {
                clearFormIfMatchesSaved()
                link.forget()
            }
        } message: { Text(L10n.text("下次连接需要重新扫码配对，已发送的文件会保留。")) }
        .onChange(of: selectedImage) { _, image in
            guard let image else { return }
            readingImage = true
            Task { @MainActor in
                defer { readingImage = false; selectedImage = nil }
                do {
                    guard let data = try await image.loadTransferable(type: Data.self) else { throw HarborError("QR_IMAGE_UNAVAILABLE") }
                    let values = try await Task.detached(priority: .userInitiated) { try SubscriptionQRCode.messages(in: data) }.value
                    guard let target = values.compactMap(LiveLinkCheck.parseQR).first else { throw LiveLinkFailure.qr }
                    fillAndConnect(target)
                } catch { link.message = (error as? LocalizedError)?.errorDescription ?? L10n.text("未能识别图片，请换一张清晰的二维码图片。") }
            }
        }
    }

    @ViewBuilder
    private var stepOneSection: some View {
        Section {
            switch link.connectionPhase {
            case .connecting(let name, let hostAddr, let portNum, let discovering):
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(discovering ? L10n.text("正在局域网查找电脑…") : L10n.text("正在连接电脑…"))
                                .font(.headline)
                            Text("\(name) (\(hostAddr):\(portNum))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button(L10n.text("取消连接"), role: .cancel) { link.disconnect() }
                }.padding(.vertical, 4)

            case .connected(let peer, let identity):
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(L10n.text("已连接"), systemImage: "checkmark.circle.fill")
                            .font(.headline).foregroundStyle(.green)
                        Spacer()
                        identityBadge(identity)
                    }
                    LabeledContent(L10n.text("电脑"), value: peer.name)
                    LabeledContent(L10n.text("地址"), value: "\(peer.host):\(peer.port)")
                    identitySection(identity)
                    Button(role: .destructive) { changeComputerDialog = true } label: {
                        Label(L10n.text("更换电脑 / 断开"), systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(.primary)
                    }.buttonStyle(.bordered).disabled(link.busy)
                }.padding(.vertical, 4)

            case .failed(let reason, let savedComputer):
                VStack(alignment: .leading, spacing: 12) {
                    if link.disconnectedDuringTransfer {
                        Label(L10n.text("传输中断开连接，已返回连接步骤。"), systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    Label(failureTitle(reason), systemImage: "wifi.exclamationmark")
                        .font(.headline).foregroundStyle(.red)
                    Text(failureDetail(reason))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let savedComputer {
                        LabeledContent(L10n.text("电脑"), value: savedComputer.name)
                        LabeledContent(L10n.text("地址"), value: "\(savedComputer.host):\(savedComputer.port)")
                    }
                    HStack(spacing: 10) {
                        if savedComputer != nil {
                            Button { link.retrySavedConnection() } label: {
                                Label(L10n.text("重试"), systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).disabled(link.busy)
                        }
                        Button { focused = nil; scan = true } label: {
                            Label(L10n.text("重新扫码"), systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity).foregroundStyle(.primary)
                        }.buttonStyle(.bordered).disabled(link.busy)
                    }
                    if savedComputer != nil {
                        Button(L10n.text("忘记这台电脑"), role: .destructive) { forget = true }.disabled(link.busy)
                    }
                }.padding(.vertical, 4)
                manualPairingGroup

            case .unpaired:
                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.text("打开电脑版的接收页面，让手机和电脑连接同一局域网。"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button { focused = nil; scan = true } label: {
                        Label(L10n.text("扫描电脑二维码"), systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 32)
                    }.buttonStyle(.borderedProminent).disabled(link.busy || readingImage)
                    PhotosPicker(selection: $selectedImage, matching: .images) {
                        Label(L10n.text("从图片识别"), systemImage: "photo").frame(maxWidth: .infinity, minHeight: 32).foregroundStyle(.primary)
                    }.buttonStyle(.bordered).disabled(link.busy || readingImage)
                    if readingImage { ProgressView(L10n.text("正在识别二维码")) }
                }.padding(.vertical, 4)
                manualPairingGroup
            }
        } header: {
            Text(L10n.text("第一步 · 连接电脑"))
        }
    }

    @ViewBuilder
    private var manualPairingGroup: some View {
        DisclosureGroup(L10n.text("手动输入连接信息"), isExpanded: $manual) {
            TextField(L10n.text("地址"), text: $host).keyboardType(.numbersAndPunctuation).focused($focused, equals: "host")
            TextField(L10n.text("端口"), text: $port).keyboardType(.numberPad).focused($focused, equals: "port")
            TextField(L10n.text("证书前 16 位或完整指纹"), text: $fingerprint).keyboardType(.asciiCapable).focused($focused, equals: "pin")
            TextField(L10n.text("配对码"), text: $code).keyboardType(.numberPad).focused($focused, equals: "code")
            Button {
                focused = nil
                connectManual()
            } label: {
                Label(L10n.text("连接电脑"), systemImage: "link").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).disabled(!manualReady || link.busy)
            Text(L10n.text("连接信息可在电脑版的接收页面查看。已配对的电脑无需再次填写配对码。"))
                .font(.footnote).foregroundStyle(.secondary)
        }.textInputAutocapitalization(.never).autocorrectionDisabled().disabled(link.busy)
    }

    @ViewBuilder
    private func identityBadge(_ identity: LiveLinkIdentityBinding) -> some View {
        switch identity {
        case .bound(let code):
            Text(L10n.text("已绑定 · {0}", [code]))
                .font(.caption).fontWeight(.medium)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.green.opacity(0.25)).foregroundStyle(.primary)
                .clipShape(Capsule())
        case .temporary:
            Text(L10n.text("临时设备"))
                .font(.caption).fontWeight(.medium)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.orange.opacity(0.25)).foregroundStyle(.primary)
                .clipShape(Capsule())
        case .unbound:
            Text(L10n.text("身份未绑定"))
                .font(.caption).fontWeight(.medium)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.orange.opacity(0.25)).foregroundStyle(.primary)
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private func identitySection(_ identity: LiveLinkIdentityBinding) -> some View {
        switch identity {
        case .bound:
            EmptyView()
        case .unbound(let conflict, _):
            VStack(alignment: .leading, spacing: 10) {
                if conflict {
                    Text(L10n.text("这台手机的身份和电脑上的记录不一致。请确认是不是连错了设备。"))
                        .font(.footnote).foregroundStyle(.red)
                }
                serialBindingForm
                Button {
                    focused = nil
                    link.continueAsTemporary()
                } label: {
                    Text(L10n.text("以临时设备继续传输")).frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).disabled(link.bindingBusy || link.busy)
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        case .temporary(_, let conflict):
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text("当前处于临时设备模式，传输的照片将存入临时设备目录。绑定设备身份后将自动切换为已绑定状态。"))
                    .font(.footnote).foregroundStyle(.orange)
                if conflict {
                    Text(L10n.text("这台手机的身份和电脑上的记录不一致。请确认是不是连错了设备。"))
                        .font(.footnote).foregroundStyle(.red)
                }
                DisclosureGroup(L10n.text("立即绑定设备身份"), isExpanded: $showTemporaryBindForm) {
                    serialBindingForm.padding(.top, 6)
                }
            }
            .padding(10)
            .background(Color.orange.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder
    private var serialBindingForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("请前往 iPhone「设置 → 通用 → 关于本机」长按复制序列号，粘贴到下方即可绑定设备身份。"))
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField(L10n.text("粘贴本机序列号"), text: $serialInput)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($focused, equals: "serial")
                Button(L10n.text("粘贴")) {
                    if let pasted = UIPasteboard.general.string {
                        serialInput = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }.buttonStyle(.bordered)
            }
            if !link.bindingError.isEmpty {
                Text(link.bindingError).font(.footnote).foregroundStyle(.red)
            }
            Button {
                focused = nil
                link.bindSerial(serialInput)
            } label: {
                if link.bindingBusy {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text(L10n.text("绑定设备身份")).frame(maxWidth: .infinity)
                }
            }.buttonStyle(.borderedProminent).disabled(serialInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || link.bindingBusy || link.busy)
        }
    }

    @ViewBuilder
    private var stepTwoSection: some View {
        Section {
            if !link.canTransfer {
                Text(link.isConnected
                     ? L10n.text("请先完成设备身份绑定，或选择「以临时设备继续传输」以启用传输。")
                     : L10n.text("请先完成第一步连接电脑，连接成功后即可选择范围并开始传输。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LabeledContent(L10n.text("将发送"), value: L10n.text("{0} 项", [String(assets.count)]))
            Button { scopePicker = true } label: {
                HStack { Text(L10n.text("选择照片与视频")); Spacer(); Image(systemName: "chevron.down").font(.caption) }
            }.disabled(!link.canTransfer || link.busy)
            if localScanner.totalCount > 0 {
                let scopeCloudOnly = localScanner.cloudOnlyCount(in: assets)
                Text(L10n.text("图库 {0} · 本地原图 {1} · iCloud 未下载 {2}", [
                    String(localScanner.totalCount),
                    String(localScanner.localOriginalCount),
                    String(localScanner.cloudOnlyCount)
                ])).font(.footnote).foregroundStyle(.secondary)
                if scopeCloudOnly > 0 {
                    Text(L10n.text("无线传输仅发送本地原图，当前范围将跳过约 {0} 个 iCloud 未下载项。", [String(scopeCloudOnly)]))
                        .font(.footnote).foregroundStyle(.orange)
                    NavigationLink { CloudFetchView() } label: {
                        Label(L10n.text("先拉取 iCloud 原图到本地"), systemImage: "icloud.and.arrow.down")
                    }
                }
            }
            if model.library.status != .authorized && model.library.status != .limited {
                Button(L10n.text("允许访问相册")) { Task { await model.library.authorize() } }
            }
            if link.skipped > 0 {
                Text(L10n.text("已跳过 {0} 项仅保存在 iCloud 的原件", [String(link.skipped)]))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if link.busy {
                Button(L10n.text("停止发送"), role: .cancel) { link.stop() }.frame(maxWidth: .infinity)
            } else {
                Button {
                    focused = nil
                    link.sendConnected(assets: assets)
                } label: {
                    Label(L10n.text("开始发送"), systemImage: "paperplane.fill").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.borderedProminent).disabled(!link.canTransfer || assets.isEmpty || readingImage).accessibilityIdentifier("link.send")
            }
        } header: {
            Text(L10n.text("第二步 · 传输"))
        } footer: {
            Label(L10n.text("仅在局域网内直接传输。发送前需电脑确认；请保持应用在前台，锁屏后传输停止。"), systemImage: "info.circle")
        }
    }

    private func failureTitle(_ reason: LiveLinkFailureReason) -> String {
        switch reason {
        case .offline: return L10n.text("电脑不在线")
        case .ipChanged: return L10n.text("电脑不在线或 IP 已变更")
        case .pairingInvalid: return L10n.text("配对已失效")
        case .certificateMismatch: return L10n.text("电脑证书不符")
        case .protocolIncompatible: return L10n.text("电脑端版本不兼容")
        case .network: return L10n.text("连接失败")
        }
    }

    private func failureDetail(_ reason: LiveLinkFailureReason) -> String {
        switch reason {
        case .offline: return L10n.text("请确认电脑端 PicHarbor 已打开无线传输页面，且与手机在同一局域网。")
        case .ipChanged: return L10n.text("未能通过原地址或局域网发现找到电脑，请重试或重新扫码连接。")
        case .pairingInvalid: return L10n.text("电脑已重置配对记录，请重新扫描电脑二维码配对。")
        case .certificateMismatch: return L10n.text("目标电脑的证书指纹与已保存记录不一致，请重新扫码确认。")
        case .protocolIncompatible: return L10n.text("请将电脑端和手机端 PicHarbor 更新到最新版本。")
        case .network: return L10n.text("网络请求失败，请检查网络后重试。")
        }
    }

    private func clearFormIfMatchesSaved() {
        if let saved = link.saved, host == saved.host, port == String(saved.port) {
            host = ""; port = ""; fingerprint = ""; code = ""; scanned = ""
        }
    }

    private func fillAndConnect(_ target: LiveLinkTarget) {
        filling = true; host = target.host; port = String(target.port); code = target.code
        scannedHost = target.host; altHosts = target.alts
        if case .full(let value) = target.pin { scanned = value; fingerprint = value }
        manual = false; filling = false
        link.connectManualOrScanned(host: target.host, port: String(target.port), prefix: fingerprint, code: target.code,
                                    scanned: scanned.isEmpty ? nil : scanned, alts: target.alts)
    }

    private func connectManual() {
        let extras = host.trimmingCharacters(in: .whitespacesAndNewlines) == scannedHost ? altHosts : []
        link.connectManualOrScanned(host: host, port: port, prefix: fingerprint, code: code,
                                    scanned: scanned.isEmpty ? nil : scanned, alts: extras)
    }
}

private struct LiveLinkScanner: View {
    let onCode: (LiveLinkTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var cameraAllowed = false
    @State private var checkedPermission = false
    @State private var cameraID = UUID()
    @State private var scanning = true
    @State private var message = ""
    @State private var selectedImage: PhotosPickerItem?
    @State private var readingImage = false
    @State private var active = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if cameraAllowed && scanning && scenePhase == .active && !readingImage {
                        QRCodeCamera(onCode: received, onFailure: {
                            message = L10n.text("相机暂不可用，可从相册选择二维码。")
                            scanning = false
                        })
                        .id(cameraID).frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 20))
                        .accessibilityLabel(L10n.text("将电脑上的连接二维码放入取景框"))
                    } else {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 80)).foregroundStyle(.secondary).frame(height: 200)
                    }
                    Text(L10n.text("扫描电脑上的二维码，或手动输入地址和配对码。"))
                        .font(.footnote).foregroundStyle(.secondary)
                    if !message.isEmpty { Text(message).font(.callout) }
                    if readingImage { ProgressView(L10n.text("正在识别二维码…")) }
                    PhotosPicker(selection: $selectedImage, matching: .images, photoLibrary: .shared()) {
                        Label(L10n.text("从相册选择二维码"), systemImage: "photo")
                    }.disabled(readingImage)
                    if cameraAllowed && !scanning {
                        Button(L10n.text("继续扫描")) { message = ""; cameraID = UUID(); scanning = true }
                    } else if checkedPermission && !cameraAllowed {
                        Button(L10n.text("前往系统设置")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }.padding()
            }
            .navigationTitle(L10n.text("扫描电脑二维码"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("关闭")) { dismiss() } } }
        }
        .task {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: cameraAllowed = true
            case .notDetermined: cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)
            default: cameraAllowed = false
            }
            checkedPermission = true
            if !cameraAllowed { message = L10n.text("未获得相机权限，仍可从相册选择二维码。") }
        }
        .onAppear { active = true }
        .onDisappear { active = false }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && checkedPermission {
                cameraAllowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
                if cameraAllowed && scanning { message = "" }
            }
        }
        .onChange(of: selectedImage) { _, item in
            guard let item else { return }
            readingImage = true
            scanning = false
            message = ""
            Task { @MainActor in
                defer { readingImage = false; selectedImage = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw HarborError("QR_IMAGE_UNAVAILABLE") }
                    let payloads = try await Task.detached(priority: .userInitiated) { try SubscriptionQRCode.messages(in: data) }.value
                    guard !payloads.isEmpty else { throw HarborError("QR_NOT_FOUND") }
                    guard let target = payloads.compactMap(LiveLinkCheck.parseQR).first else { throw LiveLinkFailure.qr }
                    complete(target)
                } catch {
                    message = (error as? LocalizedError)?.errorDescription ?? L10n.text("未能识别图片，请换一张清晰的二维码图片。")
                }
            }
        }
    }

    private func received(_ value: String) {
        scanning = false
        guard let target = LiveLinkCheck.parseQR(value) else {
            message = L10n.text("这不是连接电脑的二维码。")
            return
        }
        complete(target)
    }

    private func complete(_ target: LiveLinkTarget) {
        guard active else { return }
        scanning = false
        onCode(target)
        dismiss()
    }
}
