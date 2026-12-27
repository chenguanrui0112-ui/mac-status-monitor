import SwiftUI

@main
struct EdisonApplication: App {
    @NSApplicationDelegateAdaptor(EdisonAppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }.commandsRemoved()
    }
}

@MainActor
final class EdisonAppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel(dependencies: .live, quotaCache: QuotaCache(defaults: .standard))
    let displays = DisplayController()
    let battery = BatteryMonitor()
    lazy var widgets = DesktopWidgetController(model: model, battery: battery)
    lazy var sidebar = SidebarController(model: model, battery: battery, widgets: widgets)

    private var menu: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        displays.start()
        battery.start()
        menu = MenuBarController(battery: battery) { [model, battery, displays, sidebar, widgets] in
            NSHostingView(rootView: DashboardView(model: model, battery: battery)
                .environmentObject(displays)
                .environmentObject(sidebar)
                .environmentObject(widgets))
        }
        sidebar.start()
        widgets.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        menu?.stop()
        menu = nil
        widgets.stop()
        sidebar.stop()
        displays.stop()
        battery.prepareForTermination()
    }
}
