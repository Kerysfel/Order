import SwiftUI
import UserNotifications

final class PlannerAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct PoryadokApp: App {
    @NSApplicationDelegateAdaptor(PlannerAppDelegate.self) private var delegate
    @StateObject private var store = PlannerStore(url: Self.databasePath())

    var body: some Scene {
        Window("Порядок", id: "planner") {
            PlannerHome(store: store)
                .environment(\.locale, Locale(identifier: "ru_RU"))
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Новая задача в списке") { PlannerCommand.new.send() }
                    .keyboardShortcut("n")
                Button("Новая задача…") { PlannerCommand.details.send() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Новый проект…") { PlannerCommand.project.send() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Импорт из SingularityApp…") { PlannerCommand.importLocal.send() }
                Button("Открыть резервную копию…") { PlannerCommand.importFile.send() }
                Button("Сохранить резервную копию…") { PlannerCommand.export.send() }
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Поиск задач") { PlannerCommand.search.send() }.keyboardShortcut("f")
            }
            CommandMenu("Разделы") {
                Button("Сегодня") { PlannerCommand.today.send() }.keyboardShortcut("1")
                Button("Завтра") { PlannerCommand.tomorrow.send() }.keyboardShortcut("3")
                Button("Календарь") { PlannerCommand.calendar.send() }.keyboardShortcut("2")
            }
        }
    }

    private static func databasePath() -> URL {
        #if PLANNER_VERIFY
        if let location = Bundle.main.object(forInfoDictionaryKey: "PoryadokTestDatabase") as? String {
            return URL(fileURLWithPath: location)
        }
        #endif
        return PlannerDatabase.standardURL()
    }
}
