import AppKit
import UserNotifications

/// 한도 알림을 macOS 알림으로도 보낸다. 기본은 꺼져 있고, 켤 때 macOS가 허용할지 묻는다.
enum Notify {
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "notify") }
        set { UserDefaults.standard.set(newValue, forKey: "notify") }
    }

    /// 앱 묶음 밖(테스트, 그림 저장)에서 쓰면 macOS가 프로그램을 끝내므로 앱일 때만 쓴다.
    private static var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let c = UNUserNotificationCenter.current(); c.delegate = front
        return c
    }

    /// 설정 창이 앞에 있을 때도 보이게 한다.
    private final class Front: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list]) }
    }
    private static let front = Front()

    static func ask(_ done: @escaping (Bool) -> Void) {
        guard let center else { return done(false) }
        center.requestAuthorization(options: [.alert]) { ok, _ in DispatchQueue.main.async { done(ok) } }
    }

    /// 켜 두었지만 시스템 설정에서 막혀 있는지
    static func blocked(_ done: @escaping (Bool) -> Void) {
        guard on, let center else { return done(false) }
        center.getNotificationSettings { s in let no = s.authorizationStatus == .denied; DispatchQueue.main.async { done(no) } }
    }

    /// 같은 한도의 알림은 새것이 옛것을 대신한다.
    static func send(_ id: String, _ text: (title: String, body: String)) {
        guard on, let center else { return }
        let c = UNMutableNotificationContent(); c.title = text.title; c.body = text.body
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=local.pixeldesk")!)
    }

    /// kind: Limit을 찾는 이름(5h, week, fable)
    static func text(_ e: LimitWatcher.Event, account: String, kind: String, _ l: Limit, now: Date = Date()) -> (title: String, body: String) {
        let name = kind == "5h" ? tr("5-hour limit", "5시간 한도") : kind == "fable" ? tr("Fable limit", "Fable 한도")
            : l.window.isEmpty || l.window == "WEEK" ? tr("weekly limit", "주간 한도")
            : l.window == "MONTH" ? tr("monthly limit", "월간 한도") : tr("\(l.window) limit", "\(l.window) 한도")
        if e == .reset { return (account, tr("The \(name) was reset.", "\(name)가 초기화되었습니다.")) }
        let left = l.resetsAt.map { max(0, Int($0.timeIntervalSince(now)) / 60) }.map { m -> String in
            let (d, h) = (m / 1440, m % 1440 / 60)
            let t = d > 0 ? tr("\(d)d \(h)h", "\(d)일 \(h)시간") : h > 0 ? tr("\(h)h \(m % 60)m", "\(h)시간 \(m % 60)분") : tr("\(m)m", "\(m)분")
            return tr(" Resets in \(t).", " \(t) 후 초기화됩니다.")
        } ?? ""
        let p = Int(l.percent.rounded())
        return (account, tr("\(p)% of the \(name) used.", "\(name)를 \(p)% 사용했습니다.") + left)
    }
}
