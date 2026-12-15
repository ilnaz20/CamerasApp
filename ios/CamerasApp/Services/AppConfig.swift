import SwiftUI
import Combine

enum CameraType: String, Codable {
    case mjpeg
    case hls
}

enum CameraCategory: String, CaseIterable, Identifiable {
    case all = "Все"
    case intercom = "Домофоны"
    case printer = "3D Принтер"
    case closet = "Шкаф"
    case weather = "Погода"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .intercom: return "door.left.hand.open"
        case .printer: return "printer.fill"
        case .closet: return "server.rack"
        case .weather: return "cloud.sun.fill"
        }
    }
}

struct CameraItem: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let category: CameraCategory
    let streamURL: String
    let snapshotURL: String
    let type: CameraType
    let icon: String
    let badge: String
    let emergencyCode: String?
    let canOpenDoor: Bool
    let canToggleTorch: Bool
    let canToggleLight: Bool
}

struct PrinterTelemetry: Codable {
    var status: String = "idle"
    var progress: Int = 0
    var current_layer: Int = 0
    var total_layers: Int = 0
    var nozzle_temp: Double = 0.0
    var nozzle_target: Double = 0.0
    var bed_temp: Double = 0.0
    var bed_target: Double = 0.0
    var remaining_time: String = "—"
    var filename: String = "Нет файла"
}

struct TimelapseItem: Identifiable, Codable {
    let id: String
    let title: String
    let filename: String
    let start_time: String
    let end_time: String
    let print_duration: String
    let timelapse_duration: String
    let file_size: String
    let video_url: String
    let thumbnail_url: String
    let total_layers: Int
    let speedup: String
}

struct TimelapsesResponse: Codable {
    let timelapses: [TimelapseItem]
    let count: Int
}

struct DayItem: Identifiable, Hashable {
    let id: String
    let dateStr: String
    let weekday: String
    let shortName: String
    let dayNum: String
    let label: String
    let isToday: Bool
}

struct TimelineEvent: Identifiable, Codable {
    let id: Int
    let camera_id: String
    let camera_name: String
    let event_type: String
    let title: String
    let timestamp: String
    let date_str: String
    let time_str: String
    let thumbnail_file: String
    let thumbnail_url: String
    let video_chunk: String
    let video_url: String
    let confidence: Double
    
    var icon: String {
        switch event_type {
        case "person": return "figure.walk"
        case "dog": return "pawprint.fill"
        case "car": return "car.fill"
        default: return "waveform.path.ecg"
        }
    }
    
    var color: Color {
        switch event_type {
        case "person": return .green
        case "dog": return .orange
        case "car": return .cyan
        default: return .yellow
        }
    }
    
    // Calculates fractional position in 24 hours (0.0 to 1.0)
    var timeFraction: Double {
        let parts = time_str.split(separator: ":")
        if parts.count >= 2, let h = Double(parts[0]), let m = Double(parts[1]) {
            let s = parts.count > 2 ? (Double(parts[2]) ?? 0) : 0
            return (h * 3600 + m * 60 + s) / 86400.0
        }
        return 0.5
    }
}

struct TimelineResponse: Codable {
    let events: [TimelineEvent]
    let count: Int
}

struct VideoChunk: Identifiable, Codable {
    var id: String { file }
    let file: String
    let date: String
    let time: String
    let size_mb: Double
    let video_url: String
}

struct RecordingsResponse: Codable {
    let recordings: [VideoChunk]
    let camera: String
}

@MainActor
final class CameraService: ObservableObject {
    static let shared = CameraService()
    
    @Published var cameras: [CameraItem] = [
        CameraItem(
            id: "bambu",
            name: "Bambu Lab A1",
            subtitle: "3D Принтер • Рабочая камера",
            category: .printer,
            streamURL: "https://router.iloveputinnnn.ru/bambu/stream.mjpg",
            snapshotURL: "https://router.iloveputinnnn.ru/bambu/frame.jpg",
            type: .mjpeg,
            icon: "printer.fill",
            badge: "Live 3DP",
            emergencyCode: nil,
            canOpenDoor: false,
            canToggleTorch: false,
            canToggleLight: true
        ),
        CameraItem(
            id: "domofon4",
            name: "Подъезд №4",
            subtitle: "Летай Домофон • кв. 129",
            category: .intercom,
            streamURL: "https://streamer108.tattelecom.ru/intercom_2490/index.m3u8?token=YOUR_INTERCOM_TOKEN",
            snapshotURL: "https://streamer108.tattelecom.ru/intercom_2490/index.m3u8?token=YOUR_INTERCOM_TOKEN",
            type: .hls,
            icon: "door.left.hand.open",
            badge: "Летай Онлайн",
            emergencyCode: "15915",
            canOpenDoor: true,
            canToggleTorch: false,
            canToggleLight: false
        ),
        CameraItem(
            id: "domofon2",
            name: "Подъезд №2",
            subtitle: "Летай Домофон • кв. 26",
            category: .intercom,
            streamURL: "https://streamer137.tattelecom.ru/intercom_6151/index.m3u8?token=YOUR_INTERCOM_TOKEN",
            snapshotURL: "https://streamer137.tattelecom.ru/intercom_6151/index.m3u8?token=YOUR_INTERCOM_TOKEN",
            type: .hls,
            icon: "door.left.hand.open",
            badge: "Летай Онлайн",
            emergencyCode: "81392",
            canOpenDoor: true,
            canToggleTorch: false,
            canToggleLight: false
        ),
        CameraItem(
            id: "closet",
            name: "Камера Шкафа",
            subtitle: "Samsung M12 • Серверный шкаф",
            category: .closet,
            streamURL: "https://router.iloveputinnnn.ru/api/cctv/snapshot",
            snapshotURL: "https://router.iloveputinnnn.ru/api/cctv/snapshot",
            type: .mjpeg,
            icon: "server.rack",
            badge: "Серверная",
            emergencyCode: nil,
            canOpenDoor: false,
            canToggleTorch: true,
            canToggleLight: false
        ),
        CameraItem(
            id: "honor",
            name: "Метеокамера",
            subtitle: "Honor 9 Lite • Улица / Двор",
            category: .weather,
            streamURL: "https://router.iloveputinnnn.ru/api/cctv/snapshot?camera=honor",
            snapshotURL: "https://router.iloveputinnnn.ru/api/cctv/snapshot?camera=honor",
            type: .mjpeg,
            icon: "cloud.sun.fill",
            badge: "Метео",
            emergencyCode: nil,
            canOpenDoor: false,
            canToggleTorch: false,
            canToggleLight: false
        )
    ]
    
    @Published var telemetry = PrinterTelemetry()
    @Published var timelineEvents: [TimelineEvent] = []
    @Published var videoChunks: [VideoChunk] = []
    @Published var timelapses: [TimelapseItem] = []
    @Published var isTimelapsesLoading: Bool = false
    @Published var weekDays: [DayItem] = []
    @Published var selectedDateStr: String = ""
    @Published var isTimelineLoading = false
    @Published var isOpeningDoor = false
    @Published var lastOpenedMessage: String?
    @Published var isTorchOn = false
    
    private var telemetryTimer: Timer?
    private var timelineTimer: Timer?
    
    private init() {
        self.weekDays = generateWeekDays()
        if let today = weekDays.first(where: { $0.isToday }) {
            self.selectedDateStr = today.dateStr
        } else if let last = weekDays.last {
            self.selectedDateStr = last.dateStr
        }
        
        startTelemetryPolling()
        startTimelinePolling()
        Task {
            await fetchTimelapses()
            await fetchIntercomStreams()
        }
    }
    
    func generateWeekDays() -> [DayItem] {
        let calendar = Calendar.current
        let today = Date()
        var list: [DayItem] = []
        
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        
        // 7 days up to today
        for offset in (0..<7).reversed() {
            if let d = calendar.date(byAdding: .day, value: -offset, to: today) {
                df.dateFormat = "yyyy-MM-dd"
                let dStr = df.string(from: d)
                
                df.dateFormat = "EEEE"
                let wFull = df.string(from: d).capitalized
                
                df.dateFormat = "EE"
                let sName = df.string(from: d).capitalized
                
                df.dateFormat = "d"
                let num = df.string(from: d)
                
                df.dateFormat = "d MMM"
                let lbl = offset == 0 ? "Сегодня" : (offset == 1 ? "Вчера" : df.string(from: d))
                
                list.append(DayItem(
                    id: dStr,
                    dateStr: dStr,
                    weekday: wFull,
                    shortName: sName,
                    dayNum: num,
                    label: lbl,
                    isToday: offset == 0
                ))
            }
        }
        return list
    }
    
    func startTelemetryPolling() {
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.fetchTelemetry()
            }
        }
        Task { await fetchTelemetry() }
    }
    
    func startTimelinePolling() {
        timelineTimer?.invalidate()
        timelineTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                await self.fetchTimeline(camera: "domofon2", date: self.selectedDateStr)
            }
        }
        Task { await fetchTimeline(camera: "domofon2", date: selectedDateStr) }
    }
    
    func fetchTelemetry() async {
        let urls = [
            "https://router.iloveputinnnn.ru/bambu/telemetry.json",
            "http://192.168.0.115:18095/telemetry.json"
        ]
        
        for urlStr in urls {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 3.0
            if let (data, _) = try? await URLSession.shared.data(for: req) {
                if let decoded = try? JSONDecoder().decode(PrinterTelemetry.self, from: data) {
                    self.telemetry = decoded
                    return
                }
            }
        }
    }
    
    func fetchTimeline(camera: String = "domofon2", date: String = "") async {
        isTimelineLoading = true
        var components = URLComponents(string: "https://router.iloveputinnnn.ru/api/cctv/timeline")
        var queryItems: [URLQueryItem] = [URLQueryItem(name: "limit", value: "80")]
        if camera != "all" {
            queryItems.append(URLQueryItem(name: "camera", value: camera))
        }
        let targetDate = date.isEmpty ? self.selectedDateStr : date
        if !targetDate.isEmpty {
            queryItems.append(URLQueryItem(name: "date", value: targetDate))
        }
        components?.queryItems = queryItems
        
        guard let url = components?.url else {
            isTimelineLoading = false
            return
        }
        
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        
        if let (data, _) = try? await URLSession.shared.data(for: req) {
            if let decoded = try? JSONDecoder().decode(TimelineResponse.self, from: data) {
                self.timelineEvents = decoded.events
            }
        }
        isTimelineLoading = false
    }
    
    func fetchRecordings(camera: String = "domofon2") async {
        guard let url = URL(string: "https://router.iloveputinnnn.ru/api/cctv/recordings?camera=\(camera)") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        if let (data, _) = try? await URLSession.shared.data(for: req) {
            if let decoded = try? JSONDecoder().decode(RecordingsResponse.self, from: data) {
                self.videoChunks = decoded.recordings
            }
        }
    }
    
    func fetchTimelapses() async {
        isTimelapsesLoading = true
        guard let url = URL(string: "https://router.iloveputinnnn.ru/api/printer/timelapses") else {
            isTimelapsesLoading = false
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5.0
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if let (data, _) = try? await URLSession.shared.data(for: req) {
            if let decoded = try? JSONDecoder().decode(TimelapsesResponse.self, from: data) {
                self.timelapses = decoded.timelapses
            }
        }
        isTimelapsesLoading = false
    }
    
    func fetchIntercomStreams() async {
        let urls = [
            "https://router.iloveputinnnn.ru/api/intercom/streams",
            "http://192.168.0.115/api/intercom/streams"
        ]
        struct StreamsResponse: Codable {
            let success: Bool?
            let streams: [String: String]?
        }
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 4.0
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let res = try? JSONDecoder().decode(StreamsResponse.self, from: data),
               let streams = res.streams {
                if let s4 = streams["domofon4"], !s4.isEmpty,
                   let idx4 = self.cameras.firstIndex(where: { $0.id == "domofon4" }) {
                    let old = self.cameras[idx4]
                    self.cameras[idx4] = CameraItem(
                        id: old.id, name: old.name, subtitle: old.subtitle,
                        category: old.category, streamURL: s4, snapshotURL: s4,
                        type: old.type, icon: old.icon, badge: old.badge,
                        emergencyCode: old.emergencyCode, canOpenDoor: old.canOpenDoor,
                        canToggleTorch: old.canToggleTorch, canToggleLight: old.canToggleLight
                    )
                }
                if let s2 = streams["domofon2"], !s2.isEmpty,
                   let idx2 = self.cameras.firstIndex(where: { $0.id == "domofon2" }) {
                    let old = self.cameras[idx2]
                    self.cameras[idx2] = CameraItem(
                        id: old.id, name: old.name, subtitle: old.subtitle,
                        category: old.category, streamURL: s2, snapshotURL: s2,
                        type: old.type, icon: old.icon, badge: old.badge,
                        emergencyCode: old.emergencyCode, canOpenDoor: old.canOpenDoor,
                        canToggleTorch: old.canToggleTorch, canToggleLight: old.canToggleLight
                    )
                }
                return
            }
        }
    }
    
    func openDoor(entrance: Int) async {
        isOpeningDoor = true
        let haptic = UINotificationFeedbackGenerator()
        haptic.prepare()
        
        let gateId = (entrance == 4) ? 2695 : 6197
        let urls = [
            "https://router.iloveputinnnn.ru/api/domofon/open?gate=\(gateId)",
            "http://192.168.0.115/api/domofon/open?gate=\(gateId)"
        ]
        
        var succeeded = false
        for urlStr in urls {
            guard let url = URL(string: urlStr) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 5.0
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["gate": gateId, "gate_id": gateId])
            
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                if let httpRes = response as? HTTPURLResponse, (httpRes.statusCode == 200 || httpRes.statusCode == 204) {
                    succeeded = true
                    break
                }
                var getReq = URLRequest(url: url)
                getReq.httpMethod = "GET"
                getReq.timeoutInterval = 5.0
                let (_, getRes) = try await URLSession.shared.data(for: getReq)
                if let getHttp = getRes as? HTTPURLResponse, getHttp.statusCode == 200 {
                    succeeded = true
                    break
                }
            } catch {
                // Try fallback
            }
        }
        
        if succeeded {
            haptic.notificationOccurred(.success)
            self.lastOpenedMessage = "Подъезд №\(entrance) успешно открыт! 🚪"
        } else {
            haptic.notificationOccurred(.error)
            self.lastOpenedMessage = "Ошибка подключения к домофону"
        }
        
        self.isOpeningDoor = false
        
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        self.lastOpenedMessage = nil
    }
    
    func toggleTorch() async {
        let haptic = UIImpactFeedbackGenerator(style: .medium)
        haptic.impactOccurred()
        
        let newState = !isTorchOn
        let urls = [
            "https://router.iloveputinnnn.ru/api/cctv/torch",
            "http://192.168.0.115/api/cctv/torch"
        ]
        
        for urlStr in urls {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 4.0
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["torch": newState])
            if let (_, res) = try? await URLSession.shared.data(for: req) {
                if let http = res as? HTTPURLResponse, http.statusCode == 200 {
                    self.isTorchOn = newState
                    return
                }
            }
        }
    }
}
