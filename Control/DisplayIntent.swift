import AppIntents
#if !WFD_CONTROL
import AppKit
#endif

@available(macOS 26.0, *)
struct OpenDisplayIntent: AppIntent {
    static let title: LocalizedStringResource = "打开无线显示"
    static let description = IntentDescription("选择电视或投影仪，镜像窗口或扩展桌面。")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
#if !WFD_CONTROL
        NSApp.activate(ignoringOtherApps: true)
        (NSApp.delegate as? DisplayApp)?.window.makeKeyAndOrderFront(nil)
#endif
        return .result()
    }
}
