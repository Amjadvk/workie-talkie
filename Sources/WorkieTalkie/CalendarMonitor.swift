import Foundation
import EventKit

/// Watches the user's calendars and reports whether a timed event is happening
/// right now, so the app can auto-enable "require approval" during meetings.
final class CalendarMonitor {
    /// Called (on main) whenever the "in a meeting" state changes.
    var onMeetingStateChanged: ((Bool) -> Void)?
    /// Called (on main) after an access request resolves.
    var onAuthorizationChanged: ((Bool) -> Void)?

    private let store = EKEventStore()
    private var timer: Timer?
    private(set) var meetingActive = false
    private(set) var authorized = false

    /// Ask for calendar access and, if granted, begin monitoring.
    func connect() {
        let handler: (Bool, Error?) -> Void = { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.authorized = granted
                self?.onAuthorizationChanged?(granted)
                if granted { self?.beginMonitoring() }
            }
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents(completion: handler)
        } else {
            store.requestAccess(to: .event, completion: handler)
        }
    }

    /// Resume monitoring if access was already granted in a previous run.
    func resumeIfAuthorized() {
        let status = EKEventStore.authorizationStatus(for: .event)
        let ok: Bool
        if #available(macOS 14.0, *) { ok = (status == .fullAccess) }
        else { ok = (status == .authorized) }
        if ok {
            authorized = true
            beginMonitoring()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if meetingActive {
            meetingActive = false
            onMeetingStateChanged?(false)
        }
    }

    private func beginMonitoring() {
        checkNow()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkNow()
        }
    }

    private func checkNow() {
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-60),
                                                 end: now.addingTimeInterval(60),
                                                 calendars: nil)
        let inMeeting = store.events(matching: predicate).contains { event in
            guard !event.isAllDay, event.status != .canceled else { return false }
            return event.startDate <= now && event.endDate > now
        }
        if inMeeting != meetingActive {
            meetingActive = inMeeting
            onMeetingStateChanged?(inMeeting)
        }
    }
}
