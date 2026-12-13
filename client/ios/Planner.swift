import UIKit
import WebKit
import UserNotifications

@main
final class PlannerApp: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let screen = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: screen)
        window.rootViewController = PlannerController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

private struct Alarm: Decodable {
    let title: String
    let at: Double
}

private actor LocalStore {
    private let file = URL.applicationSupportDirectory.appending(path: "planner.json")

    func load() throws -> String {
        guard FileManager.default.fileExists(atPath: file.path) else { return "" }
        return try String(contentsOf: file, encoding: .utf8)
    }

    func save(_ data: String) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(data.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

final class PlannerController: UIViewController, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    private let store = LocalStore()
    private var schedule: Task<Void, Never>?
    private var browser: WKWebView!
    private let folder = Bundle.main.bundleURL.appendingPathComponent("www", isDirectory: true)

    override func viewDidLoad() {
        super.viewDidLoad()
        let config = WKWebViewConfiguration()
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "planner")
        browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = self
        browser.scrollView.contentInsetAdjustmentBehavior = .never
        browser.scrollView.bounces = false
        browser.isOpaque = false
        view.backgroundColor = UIColor(red: 245/255, green: 247/255, blue: 251/255, alpha: 1)
        browser.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(browser)
        NSLayoutConstraint.activate([
            browser.topAnchor.constraint(equalTo: view.topAnchor),
            browser.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            browser.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
        browser.loadFileURL(folder.appendingPathComponent("index.html"), allowingReadAccessTo: folder)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url == folder.appendingPathComponent("index.html") ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    private func reminders(_ alarms: [Alarm]) {
        let old = schedule
        old?.cancel()
        schedule = Task {
            await old?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            center.removeAllPendingNotificationRequests()
            for (index, item) in alarms.prefix(48).enumerated() {
                guard !Task.isCancelled else { return }
                let interval = Date(timeIntervalSince1970: item.at / 1000).timeIntervalSinceNow
                guard interval > 0 else { continue }
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = "Напоминание о задаче"
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                do {
                    try await center.add(UNNotificationRequest(identifier: "task-\(index)", content: content, trigger: trigger))
                } catch {
                    let alert = UIAlertController(title: "Напоминание", message: error.localizedDescription, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    present(alert, animated: true)
                    return
                }
            }
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true,
              let request = message.body as? [String: String], let data = request["data"] else {
            replyHandler(nil, "Запрос недоступен.")
            return
        }
        Task {
            do {
                switch request["name"] {
                case "load":
                    replyHandler(try await store.load(), nil)
                    return
                case "save": try await store.save(data)
                case "theme":
                    let dark = data == "dark"
                    overrideUserInterfaceStyle = dark ? .dark : .light
                    view.backgroundColor = dark
                        ? UIColor(red: 20/255, green: 25/255, blue: 35/255, alpha: 1)
                        : UIColor(red: 245/255, green: 247/255, blue: 251/255, alpha: 1)
                    setNeedsStatusBarAppearanceUpdate()
                case "permission":
                    let result = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    replyHandler(result ? "ok" : "denied", nil)
                    return
                case "reminders": reminders(try JSONDecoder().decode([Alarm].self, from: Data(data.utf8)))
                case "copy": UIPasteboard.general.string = data
                case "export":
                    let url = URL.temporaryDirectory.appending(path: "Poryadok.json")
                    try data.write(to: url, atomically: true, encoding: .utf8)
                    let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                    present(picker, animated: true)
                default:
                    replyHandler(nil, "Неизвестная команда.")
                    return
                }
                replyHandler("ok", nil)
            } catch { replyHandler(nil, error.localizedDescription) }
        }
    }
}
