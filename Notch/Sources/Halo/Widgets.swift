import AppKit
import EventKit
import SwiftUI

struct Weather: Equatable {
    var temperature: Int, code: Int, day: Bool
    var high: Int?, low: Int?, rain: Date?  // rain = the next hour that is likely wet

    init?(json: Data, now: Date = Date()) {
        struct Reply: Decodable { struct Now: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
            struct Hours: Decodable { let time: [Double]; let precipitation_probability: [Int?] }
            struct Days: Decodable { let temperature_2m_max, temperature_2m_min: [Double?] }
            let current: Now, hourly: Hours?, daily: Days? }
        guard let r = try? JSONDecoder().decode(Reply.self, from: json) else { return nil }
        temperature = Int(r.current.temperature_2m.rounded()); code = r.current.weather_code; day = r.current.is_day == 1
        high = r.daily?.temperature_2m_max.first.flatMap { $0 }.map { Int($0.rounded()) }
        low = r.daily?.temperature_2m_min.first.flatMap { $0 }.map { Int($0.rounded()) }
        if let h = r.hourly { rain = zip(h.time, h.precipitation_probability).first { $0 > now.timeIntervalSince1970 && ($1 ?? 0) >= 60 }.map { Date(timeIntervalSince1970: $0.0) } }
    }

    var symbol: String {  // WMO weather codes
        switch code {
        case 0, 1: day ? "sun.max.fill" : "moon.stars.fill"
        case 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
}

/// open-meteo.com: free, no account. Only the city typed in Settings is sent.
enum WeatherService {
    static func fetch(city: String) async -> Weather? {
        struct Places: Decodable { struct Place: Decodable { let latitude, longitude: Double }; let results: [Place]? }
        guard !city.isEmpty, let search = url("geocoding-api.open-meteo.com", "/v1/search", ["name": city, "count": "1"]),
              let (a, _) = try? await URLSession.shared.data(from: search),
              let place = (try? JSONDecoder().decode(Places.self, from: a))?.results?.first,
              let now = url("api.open-meteo.com", "/v1/forecast", ["latitude": "\(place.latitude)", "longitude": "\(place.longitude)", "current": "temperature_2m,weather_code,is_day",
                  "hourly": "precipitation_probability", "forecast_hours": "12", "daily": "temperature_2m_max,temperature_2m_min", "forecast_days": "1", "timeformat": "unixtime", "timezone": "auto"]),
              let (b, _) = try? await URLSession.shared.data(from: now) else { return nil }
        return Weather(json: b)
    }

    static func url(_ host: String, _ path: String, _ query: [String: String]) -> URL? {
        var c = URLComponents()
        c.scheme = "https"; c.host = host; c.path = path
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url
    }
}

struct BatteryRing: View {
    let battery: Battery, tint: Color
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: 5)
            Circle().trim(from: 0, to: Double(battery.percent) / 100)
                .stroke(battery.percent <= 20 && !battery.plugged ? .red : tint, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if battery.plugged { Image(systemName: "bolt.fill").font(.system(size: 9)) }
                Text("\(battery.percent)").font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
            }.foregroundStyle(.white)
        }
        .accessibilityElement().accessibilityLabel("Battery \(battery.percent) percent\(battery.plugged ? ", plugged in" : "")")
    }
}

struct GadgetRing: View {
    let gadget: Gadget, tint: Color
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 3)
                Circle().trim(from: 0, to: Double(gadget.percent) / 100)
                    .stroke(gadget.percent <= 20 ? .red : tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: gadget.symbol).font(.system(size: 13, weight: .medium))
            }.frame(width: 36, height: 36)
            Text("\(gadget.percent)%").font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(gadget.percent <= 20 ? .red : .white.opacity(0.88)).fixedSize()
        }
        .foregroundStyle(.white).frame(width: 37)
        .accessibilityElement().accessibilityLabel("\(gadget.name) \(gadget.part) battery \(gadget.percent) percent")
    }
}

struct NextEvent: Equatable {
    var title: String, start: Date, link: URL?

    private static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com"]
    /// The first video call link in an event's own fields. Only known call services count.
    static func call(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            for m in text.matches(of: #/https://[^\s<>"]+/#) {
                if let url = URL(string: String(m.0)), let host = url.host()?.lowercased(), hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
    static func away(_ start: Date, now: Date) -> String {
        let m = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        return m <= 0 ? "now" : m < 60 ? "in \(m) min" : start.formatted(date: .omitted, time: .shortened)
    }
}

struct WidgetsView: View {
    let store: Store
    static let width: CGFloat = 330, rows = 4

    static func size(_ store: Store) -> CGSize {
        let tasks = min(store.todos.count, rows)
        var h: CGFloat = 116
        if store.weather != nil || store.timerEnd != nil { h += 28 }
        if store.nextEvent != nil { h += 32 }
        if !store.dues.isEmpty { h += CGFloat(min(store.dues.count, 3)) * (DueRow.height + 4) + 6 }
        if tasks > 0 { h += CGFloat(tasks) * 24 + 8 }
        if !store.runs.isEmpty { h += CGFloat(min(store.runs.count, 3)) * 24 + 8 }
        if !store.gadgets.isEmpty { h += 68 }
        return CGSize(width: width, height: h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                TimelineView(.everyMinute) { now in
                    VStack(alignment: .leading, spacing: -2) {
                        Text(now.date, format: .dateTime.hour().minute())
                            .font(.system(size: 54, weight: .semibold, design: .rounded)).monospacedDigit().kerning(-1.5)
                        Text(now.date, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(store.accent)
                    }
                }
                Spacer()
                if let b = store.battery { BatteryRing(battery: b, tint: store.accent).frame(width: 50, height: 50) }
            }
            if store.weather != nil || store.timerEnd != nil {
                HStack(spacing: 12) {
                    if let w = store.weather {
                        Label("\(w.temperature)°", systemImage: w.symbol).symbolRenderingMode(.hierarchical).fixedSize()
                        if let rain = w.rain { Label("Rain \(rain.formatted(date: .omitted, time: .shortened))", systemImage: "umbrella.fill").lineLimit(1) }
                        else if let high = w.high, let low = w.low { Text("H \(high)°  L \(low)°").foregroundStyle(.white.opacity(0.65)).fixedSize() }
                    }
                    Spacer(minLength: 0)
                    if let end = store.timerEnd {
                        Image(systemName: "timer").foregroundStyle(store.accent)
                        if !store.timerLabel.isEmpty { Text(store.timerLabel).lineLimit(1) }
                        Countdown(end: end).monospacedDigit().fixedSize()
                    }
                }.frame(height: 18)
            }
            if let e = store.nextEvent {
                HStack(spacing: 8) {
                    Image(systemName: "calendar").foregroundStyle(store.accent)
                    Text(e.title).lineLimit(1)
                    Spacer(minLength: 0)
                    TimelineView(.everyMinute) { now in Text(NextEvent.away(e.start, now: now.date)).foregroundStyle(.white.opacity(0.65)).fixedSize() }
                    if let link = e.link { Button { NSWorkspace.shared.open(link) } label: { Text("Join").modifier(Chip()) }.buttonStyle(Press()) }
                }.frame(height: 22)
            }
            if !store.runs.isEmpty {
                VStack(spacing: 4) {
                    ForEach(store.runs.prefix(3)) { run in
                        HStack(spacing: 8) {
                            Image(systemName: "sparkle").foregroundStyle(store.accent)
                            Text("Claude in \(run.project)").lineLimit(1)
                            Spacer(minLength: 0)
                            Text(run.start, style: .timer).monospacedDigit().foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.trailing).fixedSize()
                        }.frame(height: 20)
                    }
                }
            }
            if !store.dues.isEmpty { VStack(spacing: 4) { ForEach(store.dues.prefix(3)) { DueRow(due: $0, store: store) } } }
            if !store.todos.isEmpty {
                VStack(alignment: .leading, spacing: 4) { ForEach(store.sortedTodos.prefix(Self.rows)) { TodoRow(todo: $0, store: store) } }
            }
            if !store.gadgets.isEmpty {
                Spacer(minLength: 0)
                HStack(spacing: 14) { ForEach(store.gadgets.prefix(6)) { GadgetRing(gadget: $0, tint: store.accent) } }
            }
        }
        .font(.system(size: 13, weight: .medium, design: .rounded))
        .foregroundStyle(.white)
        .padding(18)
        .frame(width: Self.width, height: Self.size(store).height, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.black.opacity(0.46))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(LinearGradient(colors: [store.accent.opacity(0.22), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.14)))
        }
        .environment(\.colorScheme, .dark)
    }
}

@MainActor
final class WidgetsController {
    private let store = Store.shared
    private let events = EKEventStore()
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: WidgetsView.width, height: 116), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var weatherTimer: Timer?
    private var soon: Task<Void, Never>?
    private var lastCity: String?, lastEventsOn = false

    init() {
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.contentView = FirstClickHost(rootView: WidgetsView(store: store))
        if !panel.setFrameUsingName("widgets") { reset() }
        panel.setFrameAutosaveName("widgets")
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadEvent() }
        }
    }

    func reset() {
        guard let v = NSScreen.screens.first?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: v.minX + 28, y: v.maxY - panel.frame.height - 28))
    }

    /// Grows downwards: the clock stays where it is when a device row appears.
    private func fit() {
        let size = WidgetsView.size(store), f = panel.frame
        if f.size != size { panel.setFrame(NSRect(x: f.minX, y: f.maxY - size.height, width: size.width, height: size.height), display: true) }
    }

    func keepOnScreen() { if !NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) { reset() } }

    func refresh() {
        guard store.widgetsOn, !store.away else {
            panel.orderOut(nil)
            Devices.stop()
            weatherTimer?.invalidate(); weatherTimer = nil; lastCity = nil
            return
        }
        fit()
        Devices.start()
        if !panel.isVisible { panel.orderFrontRegardless(); loadEvent() }
        if store.city != lastCity { lastCity = store.city; loadWeather() }
        if store.eventsOn != lastEventsOn { lastEventsOn = store.eventsOn; loadEvent() }
        if weatherTimer == nil {
            let t = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.loadWeather(); self?.loadEvent() } }
            t.tolerance = 300
            RunLoop.main.add(t, forMode: .common)
            weatherTimer = t
        }
    }

    private func loadWeather() {
        let city = store.city
        guard !city.isEmpty else { store.weather = nil; return }
        Task {
            let new = await WeatherService.fetch(city: city)
            if city == store.city { store.weather = new ?? store.weather }
        }
    }

    private func loadEvent() {
        guard store.eventsOn else { store.nextEvent = nil; soon?.cancel(); return }
        Task {
            guard (try? await events.requestFullAccessToEvents()) == true else { store.eventsOn = false; return }
            let now = Date()
            let day = events.predicateForEvents(withStart: now, end: now.addingTimeInterval(86400), calendars: nil)
            let next = events.events(matching: day).filter { !$0.isAllDay && $0.startDate > now }.min { $0.startDate < $1.startDate }
            store.nextEvent = next.map { NextEvent(title: $0.title ?? "Event", start: $0.startDate, link: NextEvent.call(in: [$0.url?.absoluteString, $0.location, $0.notes])) }
            announce()
        }
    }

    /// Shows the event under the notch 10 minutes before and when it starts, then looks up the next one.
    private func announce() {
        soon?.cancel()
        guard let e = store.nextEvent else { return }
        soon = Task {
            for early in [600.0, 0] {
                let wait = e.start.timeIntervalSinceNow - early
                guard wait > 0 else { continue }
                try? await Task.sleep(for: .seconds(wait), clock: .continuous)
                guard !Task.isCancelled else { return }
                store.flash(e.title, detail: early > 0 ? "in 10 min" : "now", seconds: 6, model: .bell)
            }
            loadEvent()
        }
    }
}
