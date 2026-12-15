import SwiftUI
import AVKit

struct ContentView: View {
    @StateObject private var service = CameraService.shared
    @State private var selectedTab = 2 // Default directly to Intercoms tab (tab 2) as requested!
    @State private var selectedCategory: CameraCategory = .all
    @State private var activeFullScreenCamera: CameraItem?
    
    // Intercom Dedicated State
    @State private var selectedIntercomIndex = 2 // 2 for Подъезд №2, 4 for Подъезд №4
    @State private var isPlayingArchive = false
    @State private var currentArchiveVideoURL: URL?
    @State private var currentArchiveTitle: String = ""
    
    // Archive Dedicated State (Tab 3)
    @State private var selectedArchiveCamera: String = "domofon4"
    @State private var activeArchivePlayerURL: URL?
    @State private var activeArchivePlayerTitle: String = ""
    
    // Modal Sheet Video Player
    @State private var activeModalVideoURL: URL?
    @State private var isShowingModalVideoPlayer = false
    
    var body: some View {
        TabView(selection: $selectedTab) {
            // Tab 0: All Cameras Grid
            NavigationStack {
                allCamerasView
                    .navigationTitle("Мои Камеры")
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 8, height: 8)
                                Text("5 Онлайн")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(.green)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.12))
                            .clipShape(Capsule())
                        }
                    }
            }
            .tabItem {
                Label("Камеры", systemImage: "video.fill")
            }
            .tag(0)
            
            // Tab 1: 3D Printer Bambu Lab
            NavigationStack {
                printerDedicatedView
                    .navigationTitle("Bambu Lab A1")
            }
            .tabItem {
                Label("Принтер", systemImage: "printer.fill")
            }
            .tag(1)
            
            // Tab 2: Intercoms (with Days of Week & Letai Timeline)
            NavigationStack {
                intercomsDedicatedView
                    .navigationTitle("Домофоны Летай")
            }
            .tabItem {
                Label("Домофон", systemImage: "door.left.hand.open")
            }
            .tag(2)
            
            // Tab 3: AI Timeline & Archive
            NavigationStack {
                timelineArchiveView
                    .navigationTitle("Архив & AI")
            }
            .tabItem {
                Label("Архив & AI", systemImage: "clock.arrow.circlepath")
            }
            .tag(3)
        }
        .tint(.cyan)
        .fullScreenCover(item: $activeFullScreenCamera) { cam in
            FullScreenCameraSheet(camera: cam)
        }
        .sheet(isPresented: $isShowingModalVideoPlayer) {
            if let vUrl = activeModalVideoURL {
                VideoPlayerSheet(url: vUrl)
            }
        }
    }
    
    // MARK: - All Cameras Grid
    private var allCamerasView: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Category Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CameraCategory.allCases) { cat in
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedCategory = cat
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: cat.icon)
                                    Text(cat.rawValue)
                                }
                                .font(.subheadline)
                                .fontWeight(selectedCategory == cat ? .bold : .medium)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(selectedCategory == cat ? Color.cyan : Color(.secondarySystemGroupedBackground))
                                .foregroundColor(selectedCategory == cat ? .black : .primary)
                                .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
                
                // Toast notification
                if let msg = service.lastOpenedMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text(msg)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Color.green.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 16)
                }
                
                // Camera Cards List
                let filtered = service.cameras.filter {
                    selectedCategory == .all || $0.category == selectedCategory
                }
                
                LazyVStack(spacing: 16) {
                    ForEach(filtered) { cam in
                        cameraCard(cam)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .background(Color(.systemGroupedBackground))
    }
    
    // MARK: - Camera Card View
    private func cameraCard(_ cam: CameraItem) -> some View {
        VStack(spacing: 0) {
            // Video Thumbnail
            ZStack(alignment: .topTrailing) {
                Group {
                    if cam.type == .hls, let url = URL(string: cam.streamURL) {
                        NativeHLSPlayer(url: url)
                    } else {
                        MJPEGStreamView(
                            streamURL: cam.streamURL,
                            snapshotURL: cam.snapshotURL,
                            isLive: false
                        )
                    }
                }
                .frame(height: 200)
                .clipped()
                
                // Live Badge
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                    Text("LIVE")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.7))
                .clipShape(Capsule())
                .padding(10)
            }
            .onTapGesture {
                activeFullScreenCamera = cam
            }
            
            // Bottom Info Bar
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cam.name)
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(cam.subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button {
                    selectedArchiveCamera = (cam.id == "bambu" ? "printer" : cam.id)
                    selectedTab = 3
                    Task {
                        await service.fetchRecordings(camera: selectedArchiveCamera)
                        await service.fetchTimeline(camera: selectedArchiveCamera, date: service.selectedDateStr)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text("Архив")
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(.systemFill))
                    .foregroundColor(.primary)
                    .clipShape(Capsule())
                }
                
                // Quick Action Button
                if cam.canOpenDoor {
                    Button {
                        Task {
                            let entrance = cam.id == "domofon4" ? 4 : 2
                            await service.openDoor(entrance: entrance)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "door.left.hand.open")
                            Text("Открыть")
                                .fontWeight(.bold)
                        }
                        .font(.caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.green)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                    }
                    .disabled(service.isOpeningDoor)
                } else if cam.id == "closet" {
                    Button {
                        Task { await service.toggleTorch() }
                    } label: {
                        Image(systemName: service.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(service.isTorchOn ? Color.yellow : Color(.systemFill))
                            .foregroundColor(service.isTorchOn ? .black : .primary)
                            .clipShape(Capsule())
                    }
                } else {
                    Button {
                        activeFullScreenCamera = cam
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption)
                            .padding(8)
                            .background(Color(.systemFill))
                            .clipShape(Circle())
                    }
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
    }
    
    // MARK: - Dedicated 3D Printer View
    private var printerDedicatedView: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Large Live View
                ZStack(alignment: .topTrailing) {
                    MJPEGStreamView(
                        streamURL: "https://router.iloveputinnnn.ru/bambu/stream.mjpg",
                        snapshotURL: "https://router.iloveputinnnn.ru/bambu/frame.jpg",
                        isLive: true
                    )
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                        Text(service.telemetry.status.uppercased())
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.75))
                    .clipShape(Capsule())
                    .padding(12)
                }
                .padding(.horizontal, 16)
                
                // Printing Progress Bar
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Прогресс печати")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(service.telemetry.progress)%")
                            .font(.headline)
                            .fontWeight(.bold)
                            .foregroundColor(.cyan)
                    }
                    
                    ProgressView(value: Double(service.telemetry.progress), total: 100)
                        .tint(.cyan)
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
                
                // Telemetry 2x2 Grid
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    metricCard(
                        title: "Хотенд (Сопло)",
                        value: "\(Int(service.telemetry.nozzle_temp))°C",
                        sub: "Цель: \(Int(service.telemetry.nozzle_target))°C",
                        icon: "flame.fill",
                        color: .red
                    )
                    
                    metricCard(
                        title: "Стол (Heatbed)",
                        value: "\(Int(service.telemetry.bed_temp))°C",
                        sub: "Цель: \(Int(service.telemetry.bed_target))°C",
                        icon: "square.bottomhalf.filled",
                        color: .orange
                    )
                    
                    metricCard(
                        title: "Текущий Слой",
                        value: "\(service.telemetry.current_layer)",
                        sub: "Всего: \(service.telemetry.total_layers)",
                        icon: "square.3.layers.3d.down.right",
                        color: .cyan
                    )
                    
                    metricCard(
                        title: "Осталось",
                        value: service.telemetry.remaining_time,
                        sub: service.telemetry.filename,
                        icon: "clock.fill",
                        color: .blue
                    )
                }
                .padding(.horizontal, 16)
                
                // AI Timelapses Section
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Таймлапсы печати (AI)", systemImage: "sparkles.tv")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Spacer()
                        if service.isTimelapsesLoading {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Text("\(service.timelapses.count) видео")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    
                    if service.timelapses.isEmpty && !service.isTimelapsesLoading {
                        VStack(spacing: 8) {
                            Image(systemName: "film")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("Таймлапсы загружаются...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(service.timelapses) { item in
                                timelapseCard(item)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 8)
            }
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            Task {
                await service.fetchTimelapses()
            }
        }
    }
    
    // MARK: - Intercoms Dedicated View (With Days of Week & Letai Timeline)
    private var intercomsDedicatedView: some View {
        let currentCamId = selectedIntercomIndex == 2 ? "domofon2" : "domofon4"
        let currentCam = service.cameras.first(where: { $0.id == currentCamId })
        let code = selectedIntercomIndex == 2 ? "81392" : "15915"
        let apt = selectedIntercomIndex == 2 ? 26 : 129
        
        return ScrollView {
            VStack(spacing: 16) {
                // 1. Entrance Selector Tabs (Подъезд №2 / Подъезд №4)
                HStack(spacing: 8) {
                    Button {
                        withAnimation {
                            selectedIntercomIndex = 2
                            isPlayingArchive = false
                            currentArchiveVideoURL = nil
                            Task {
                                await service.fetchTimeline(camera: "domofon2", date: service.selectedDateStr)
                                await service.fetchRecordings(camera: "domofon2")
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "door.left.hand.open")
                            Text("Подъезд №2 (кв. 26)")
                                .fontWeight(selectedIntercomIndex == 2 ? .bold : .medium)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selectedIntercomIndex == 2 ? Color.cyan : Color(.secondarySystemGroupedBackground))
                        .foregroundColor(selectedIntercomIndex == 2 ? .black : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    
                    Button {
                        withAnimation {
                            selectedIntercomIndex = 4
                            isPlayingArchive = false
                            currentArchiveVideoURL = nil
                            Task {
                                await service.fetchTimeline(camera: "domofon4", date: service.selectedDateStr)
                                await service.fetchRecordings(camera: "domofon4")
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "door.left.hand.open")
                            Text("Подъезд №4 (кв. 129)")
                                .fontWeight(selectedIntercomIndex == 4 ? .bold : .medium)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selectedIntercomIndex == 4 ? Color.cyan : Color(.secondarySystemGroupedBackground))
                        .foregroundColor(selectedIntercomIndex == 4 ? .black : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                
                // 2. Video Player (Live or Archive)
                VStack(spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        if isPlayingArchive, let archiveURL = currentArchiveVideoURL {
                            NativeVideoPlayer(url: archiveURL, autoPlay: true)
                                .frame(height: 220)
                                .clipped()
                        } else if let streamStr = currentCam?.streamURL, let liveURL = URL(string: streamStr) {
                            NativeHLSPlayer(url: liveURL)
                                .frame(height: 220)
                                .clipped()
                                .id("live-intercom-\(selectedIntercomIndex)-\(currentCamId)")
                                .onTapGesture {
                                    activeFullScreenCamera = currentCam
                                }
                        }
                        
                        // Status Badge / Live vs Archive Mode
                        HStack(spacing: 8) {
                            if isPlayingArchive {
                                HStack(spacing: 4) {
                                    Image(systemName: "play.circle.fill")
                                    Text("АРХИВ ЗАПИСИ")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.orange.opacity(0.85))
                                .clipShape(Capsule())
                                
                                Button {
                                    withAnimation {
                                        isPlayingArchive = false
                                        currentArchiveVideoURL = nil
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.counterclockwise")
                                        Text("В эфир")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.blue)
                                    .clipShape(Capsule())
                                }
                            } else {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(Color.red)
                                        .frame(width: 7, height: 7)
                                    Text("ПРЯМОЙ ЭФИР")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.7))
                                .clipShape(Capsule())
                            }
                        }
                        .padding(10)
                    }
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 16)
                }
                
                // 3. Prominent Green Unlock Door Button & Code
                VStack(spacing: 10) {
                    Button {
                        Task { await service.openDoor(entrance: selectedIntercomIndex) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "door.left.hand.open")
                                .font(.headline)
                            Text(service.isOpeningDoor ? "Открываем дверь..." : "ОТКРЫТЬ ПОДЪЕЗД №\(selectedIntercomIndex)")
                                .font(.headline)
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.green)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: Color.green.opacity(0.35), radius: 8, x: 0, y: 4)
                    }
                    .disabled(service.isOpeningDoor)
                    
                    HStack {
                        Label("Код экстренного открытия:", systemImage: "key.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(code)
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.cyan)
                        Spacer()
                        Text("Квартира \(apt)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                
                // 4. Days of the Week Selector (Календарь дней как в официальном Летай)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("📅 Календарь архива")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundColor(.primary)
                        Spacer()
                        Text("Хранение 48 часов")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 16)
                    
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(service.weekDays) { day in
                                let isSelected = service.selectedDateStr == day.dateStr
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        service.selectedDateStr = day.dateStr
                                        Task {
                                            await service.fetchTimeline(camera: currentCamId, date: day.dateStr)
                                            await service.fetchRecordings(camera: currentCamId)
                                        }
                                    }
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(day.shortName)
                                            .font(.caption2)
                                            .fontWeight(.bold)
                                            .foregroundColor(isSelected ? .black : .secondary)
                                        
                                        Text(day.dayNum)
                                            .font(.headline)
                                            .fontWeight(.bold)
                                            .foregroundColor(isSelected ? .black : .primary)
                                        
                                        Text(day.label)
                                            .font(.system(size: 9))
                                            .foregroundColor(isSelected ? .black.opacity(0.8) : .secondary)
                                    }
                                    .padding(.vertical, 8)
                                    .padding(.horizontal, 12)
                                    .frame(minWidth: 62)
                                    .background(isSelected ? Color.cyan : Color(.secondarySystemGroupedBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(day.isToday && !isSelected ? Color.cyan.opacity(0.6) : Color.clear, lineWidth: 1.5)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                
                // 5. Visual Interactive Timeline (Шкала времени как в Летай домофонах)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("⏱️ Временная шкала (00:00 — 24:00)")
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.secondary)
                        Spacer()
                        HStack(spacing: 6) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text("Люди").font(.system(size: 10)).foregroundColor(.secondary)
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                            Text("Животные").font(.system(size: 10)).foregroundColor(.secondary)
                            Circle().fill(Color.cyan).frame(width: 6, height: 6)
                            Text("Авто").font(.system(size: 10)).foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    
                    // Timeline Bar with Event Markers
                    ZStack(alignment: .leading) {
                        // Background track
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.secondarySystemGroupedBackground))
                            .frame(height: 38)
                        
                        // Hour markers ticks
                        HStack {
                            ForEach(0..<9) { i in
                                VStack {
                                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1, height: 10)
                                    Text(String(format: "%02d:00", i * 3))
                                        .font(.system(size: 8))
                                        .foregroundColor(.secondary)
                                }
                                if i < 8 { Spacer() }
                            }
                        }
                        .padding(.horizontal, 8)
                        
                        // Render Event Marks along 24h timeline
                        GeometryReader { geo in
                            let width = geo.size.width
                            ForEach(service.timelineEvents) { event in
                                let xPos = width * event.timeFraction
                                Circle()
                                    .fill(event.color)
                                    .frame(width: 9, height: 9)
                                    .position(x: min(max(xPos, 8), width - 8), y: 19)
                                    .onTapGesture {
                                        if !event.video_url.isEmpty, let vUrl = URL(string: event.video_url) {
                                            withAnimation {
                                                currentArchiveVideoURL = vUrl
                                                isPlayingArchive = true
                                                currentArchiveTitle = event.title
                                            }
                                        }
                                    }
                            }
                        }
                        .frame(height: 38)
                    }
                    .padding(.horizontal, 16)
                }
                
                // 6. Day's Events List (AI Detections)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("🤖 События нейросети")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Spacer()
                        Text("\(service.timelineEvents.count) обнаружено")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 16)
                    
                    if service.timelineEvents.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "eye.slash")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("Событий не зафиксировано")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(service.timelineEvents) { event in
                                HStack(spacing: 12) {
                                    // Thumbnail
                                    if let thumbUrl = URL(string: event.thumbnail_url) {
                                        AsyncImage(url: thumbUrl) { phase in
                                            switch phase {
                                            case .success(let img):
                                                img
                                                    .resizable()
                                                    .aspectRatio(contentMode: .fill)
                                            default:
                                                Color.black.opacity(0.3)
                                            }
                                        }
                                        .frame(width: 80, height: 60)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    
                                    // Event details
                                    VStack(alignment: .leading, spacing: 4) {
                                        Label(event.title, systemImage: event.icon)
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(event.color)
                                            .lineLimit(1)
                                        
                                        HStack(spacing: 6) {
                                            Text(event.time_str)
                                                .font(.caption)
                                                .fontWeight(.bold)
                                                .foregroundColor(.primary)
                                            Text("•")
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                            Text(event.camera_name)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    // Play Button
                                    if !event.video_url.isEmpty, let vUrl = URL(string: event.video_url) {
                                        Button {
                                            withAnimation {
                                                currentArchiveVideoURL = vUrl
                                                isPlayingArchive = true
                                                currentArchiveTitle = event.title
                                            }
                                        } label: {
                                            Image(systemName: "play.circle.fill")
                                                .font(.title2)
                                                .foregroundColor(.cyan)
                                        }
                                    }
                                }
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                
                // 7. Full 10-minute Archive Chunks List
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("📼 Непрерывный архив (HDD)")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Spacer()
                        Button {
                            Task { await service.fetchRecordings(camera: currentCamId) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                                .foregroundColor(.cyan)
                        }
                    }
                    .padding(.horizontal, 16)
                    
                    if service.videoChunks.isEmpty {
                        Text("Записи за этот день загружаются...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(service.videoChunks) { chunk in
                                Button {
                                    if let vUrl = URL(string: chunk.video_url) {
                                        withAnimation {
                                            currentArchiveVideoURL = vUrl
                                            isPlayingArchive = true
                                            currentArchiveTitle = "Запись \(chunk.time)"
                                        }
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "video.badge.waveform")
                                            .foregroundColor(.cyan)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Отрезок \(chunk.time)")
                                                .font(.subheadline)
                                                .fontWeight(.semibold)
                                                .foregroundColor(.primary)
                                            Text("\(chunk.date) • \(String(format: "%.1f", chunk.size_mb)) МБ")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "play.fill")
                                            .font(.caption)
                                            .foregroundColor(.cyan)
                                    }
                                    .padding(12)
                                    .background(Color(.secondarySystemGroupedBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            Task {
                await service.fetchIntercomStreams()
                await service.fetchTimeline(camera: currentCamId, date: service.selectedDateStr)
                await service.fetchRecordings(camera: currentCamId)
            }
        }
    }
    
    // MARK: - Timeline & AI Archive View (Tab 3)
    private var timelineArchiveView: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Header Banner
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("🤖 Нейросеть YOLOv8 • Архив Камер")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Text("Анализ людей, авто, животных и архивы 48-96ч")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        Task {
                            await service.fetchTimeline(camera: selectedArchiveCamera, date: service.selectedDateStr)
                            if selectedArchiveCamera != "all" {
                                await service.fetchRecordings(camera: selectedArchiveCamera)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline)
                            .padding(8)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                
                // Camera Selector Filter
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        let filterOptions: [(id: String, name: String, icon: String)] = [
                            ("all", "Все камеры", "sparkles"),
                            ("domofon2", "Подъезд №2", "door.left.hand.open"),
                            ("domofon4", "Подъезд №4", "door.left.hand.open"),
                            ("closet", "Samsung (Шкаф)", "server.rack"),
                            ("honor", "Honor 9 Lite", "cloud.sun.fill"),
                            ("printer", "3D Принтер", "printer.fill")
                        ]
                        ForEach(filterOptions, id: \.id) { opt in
                            let isSel = selectedArchiveCamera == opt.id
                            Button {
                                withAnimation {
                                    selectedArchiveCamera = opt.id
                                    activeArchivePlayerURL = nil
                                    Task {
                                        await service.fetchTimeline(camera: opt.id, date: service.selectedDateStr)
                                        if opt.id != "all" {
                                            await service.fetchRecordings(camera: opt.id)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: opt.icon)
                                    Text(opt.name)
                                }
                                .font(.caption)
                                .fontWeight(isSel ? .bold : .medium)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(isSel ? Color.cyan : Color(.secondarySystemGroupedBackground))
                                .foregroundColor(isSel ? .black : .primary)
                                .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                
                // Days selector
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(service.weekDays) { day in
                            let isSelected = service.selectedDateStr == day.dateStr
                            Button {
                                service.selectedDateStr = day.dateStr
                                Task {
                                    await service.fetchTimeline(camera: selectedArchiveCamera, date: day.dateStr)
                                    if selectedArchiveCamera != "all" {
                                        await service.fetchRecordings(camera: selectedArchiveCamera)
                                    }
                                }
                            } label: {
                                Text("\(day.shortName) \(day.dayNum)")
                                    .font(.subheadline)
                                    .fontWeight(isSelected ? .bold : .medium)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(isSelected ? Color.cyan : Color(.secondarySystemGroupedBackground))
                                    .foregroundColor(isSelected ? .black : .primary)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                
                // Embedded Player if an archive item is selected
                if let vUrl = activeArchivePlayerURL {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(activeArchivePlayerTitle.isEmpty ? "Воспроизведение архива" : activeArchivePlayerTitle, systemImage: "play.circle.fill")
                                .font(.caption)
                                .fontWeight(.bold)
                                .foregroundColor(.cyan)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                withAnimation { activeArchivePlayerURL = nil }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(.secondary)
                            }
                        }
                        NativeVideoPlayer(url: vUrl, autoPlay: true)
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .id(vUrl.absoluteString)
                    }
                    .padding(.horizontal, 16)
                }
                
                // 24h Interactive Timeline Bar
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("⏱️ Временная шкала (00:00 — 24:00)")
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.secondary)
                        Spacer()
                        HStack(spacing: 6) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text("Люди").font(.system(size: 10)).foregroundColor(.secondary)
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                            Text("Животные").font(.system(size: 10)).foregroundColor(.secondary)
                            Circle().fill(Color.cyan).frame(width: 6, height: 6)
                            Text("Авто").font(.system(size: 10)).foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.secondarySystemGroupedBackground))
                            .frame(height: 36)
                        
                        HStack {
                            ForEach(0..<9) { i in
                                VStack {
                                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1, height: 8)
                                    Text(String(format: "%02d:00", i * 3))
                                        .font(.system(size: 8))
                                        .foregroundColor(.secondary)
                                }
                                if i < 8 { Spacer() }
                            }
                        }
                        .padding(.horizontal, 8)
                        
                        GeometryReader { geo in
                            let width = geo.size.width
                            ForEach(service.timelineEvents) { event in
                                let xPos = width * event.timeFraction
                                Circle()
                                    .fill(event.color)
                                    .frame(width: 9, height: 9)
                                    .position(x: min(max(xPos, 8), width - 8), y: 18)
                                    .onTapGesture {
                                        if !event.video_url.isEmpty, let vUrl = URL(string: event.video_url) {
                                            withAnimation {
                                                activeArchivePlayerURL = vUrl
                                                activeArchivePlayerTitle = event.title
                                            }
                                        }
                                    }
                            }
                        }
                        .frame(height: 36)
                    }
                    .padding(.horizontal, 16)
                }
                
                // Continuous Recordings List for selected camera
                if selectedArchiveCamera != "all" && !service.videoChunks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("🎞 Непрерывный архив (MP4)")
                                .font(.headline)
                                .foregroundColor(.primary)
                            Spacer()
                            Text("\(service.videoChunks.count) записей")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 16)
                        
                        LazyVStack(spacing: 8) {
                            ForEach(service.videoChunks) { chunk in
                                HStack {
                                    Image(systemName: "film.fill")
                                        .font(.title3)
                                        .foregroundColor(.cyan)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(chunk.file)
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        HStack(spacing: 8) {
                                            Text(chunk.date)
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                            Text(chunk.time)
                                                .font(.caption2)
                                                .fontWeight(.bold)
                                                .foregroundColor(.cyan)
                                            Text("\(String(format: "%.1f", chunk.size_mb)) МБ")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button {
                                        if let vUrl = URL(string: chunk.video_url) {
                                            withAnimation {
                                                activeArchivePlayerURL = vUrl
                                                activeArchivePlayerTitle = "\(chunk.date) \(chunk.time)"
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundColor(.cyan)
                                    }
                                }
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                
                // Events List
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("🤖 События нейросети")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Spacer()
                        Text("\(service.timelineEvents.count) зафиксировано")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 16)
                    
                    if service.timelineEvents.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "eye.slash")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("Событий не зафиксировано")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(service.timelineEvents) { event in
                                timelineEventCard(event)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            Task {
                await service.fetchTimeline(camera: selectedArchiveCamera, date: service.selectedDateStr)
                if selectedArchiveCamera != "all" {
                    await service.fetchRecordings(camera: selectedArchiveCamera)
                }
            }
        }
    }
    
    private func timelineEventCard(_ event: TimelineEvent) -> some View {
        HStack(spacing: 12) {
            if let thumbUrl = URL(string: event.thumbnail_url) {
                AsyncImage(url: thumbUrl) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().aspectRatio(contentMode: .fill)
                    default:
                        Color.black.opacity(0.3)
                    }
                }
                .frame(width: 84, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Label(event.title, systemImage: event.icon)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(event.color)
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    Text(event.camera_name)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("•")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(event.time_str)
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.primary)
                }
                
                Text(event.date_str)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            if !event.video_url.isEmpty, let vUrl = URL(string: event.video_url) {
                Button {
                    activeModalVideoURL = vUrl
                    isShowingModalVideoPlayer = true
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundColor(.cyan)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    
    private func metricCard(title: String, value: String, sub: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundColor(color)
            }
            
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
                .foregroundColor(.primary)
            
            Text(sub)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    
    private func timelapseCard(_ item: TimelapseItem) -> some View {
        Button {
            if let url = URL(string: item.video_url) {
                activeModalVideoURL = url
                isShowingModalVideoPlayer = true
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    if let thUrl = URL(string: item.thumbnail_url) {
                        AsyncImage(url: thUrl) { phase in
                            switch phase {
                            case .success(let img):
                                img.resizable().aspectRatio(contentMode: .fill)
                            default:
                                Color.black.opacity(0.4)
                            }
                        }
                    } else {
                        Color.black.opacity(0.4)
                    }
                    
                    Circle()
                        .fill(Color.black.opacity(0.6))
                        .frame(width: 32, height: 32)
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundColor(.white)
                    
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text(item.timelapse_duration)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.75))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .padding(4)
                        }
                    }
                }
                .frame(width: 100, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    
                    HStack(spacing: 6) {
                        Label(item.print_duration, systemImage: "clock")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text("•")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text("\(item.total_layers) сл.")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    
                    HStack(spacing: 6) {
                        Text(item.speedup)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.15))
                            .clipShape(Capsule())
                        
                        Text(item.file_size)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        
                        Spacer()
                        
                        Text(item.start_time.prefix(10))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.6))
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Video Player Sheet
struct VideoPlayerSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            NativeVideoPlayer(url: url, autoPlay: true)
                .navigationTitle("Архивная запись")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Закрыть") {
                            dismiss()
                        }
                    }
                }
        }
    }
}
