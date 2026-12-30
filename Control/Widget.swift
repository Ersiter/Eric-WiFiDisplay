import AppIntents
import SwiftUI
import WidgetKit

@main
struct WirelessDisplayControls: WidgetBundle {
    var body: some Widget { WirelessDisplayControl() }
}

struct WirelessDisplayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.ersiter.WiFiDisplay.control") {
            ControlWidgetButton(action: OpenDisplayIntent()) {
                Label("无线显示", systemImage: "tv.and.mediabox")
            }
        }
        .displayName("无线显示")
        .description("连接 Miracast 电视，镜像或扩展 Mac 桌面。")
    }
}
