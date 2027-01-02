import CoreImage.CIFilterBuiltins
import SwiftUI

/// 通用设置里的「副屏」节(phone-view/01)。页面规格:开关 + 明文提示;开着时依次是
/// 监听状态、配对二维码(边长 180,最近邻放大保持方块锐利)、重新生成令牌、
/// Claude 状态开关(开关 + 一句说明,失败时多一句原因)。
struct PhoneViewSettingsSection: View {
    let feature: PhoneViewFeature

    var body: some View {
        Section("副屏") {
            Toggle("在安卓设备上显示读数", isOn: Binding(
                get: { feature.isEnabled },
                set: { feature.setEnabled($0) }
            ))
            note("只能看,不能操作本机。纯局域网下是明文,同一网络的人能看到进程名、项目名和令牌。")
            if feature.isEnabled {
                note(feature.statusText)
                if let code = feature.pairingCode, let image = Self.qrImage(code) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 180, height: 180)
                        .accessibilityLabel("副屏配对二维码")
                }
                LabeledContent("配对") {
                    Button("重新生成令牌") { feature.regenerateToken() }
                }
                note("重新生成后,以前扫过码的设备需要重新扫码。")
                Toggle("显示 Claude 正在做什么", isOn: Binding(
                    get: { feature.showsActivity },
                    set: { feature.setShowsActivity($0) }
                ))
                note("开启会在 ~/.claude/settings.json 里添加状态钩子(原文件另存为 .pulse-backup),关掉即删除。只传状态词,不传命令和文件内容。")
                if let problem = feature.activityError {
                    note(problem)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }

    private static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}
