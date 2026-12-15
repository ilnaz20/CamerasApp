import SwiftUI

struct FullScreenCameraSheet: View {
    let camera: CameraItem
    @ObservedObject var service = CameraService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isAspectFit = true
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            // Video Player
            Group {
                if camera.type == .hls, let url = URL(string: camera.streamURL) {
                    NativeHLSPlayer(url: url)
                } else {
                    MJPEGStreamView(
                        streamURL: camera.streamURL,
                        snapshotURL: camera.snapshotURL,
                        isLive: true
                    )
                }
            }
            .aspectRatio(contentMode: isAspectFit ? .fit : .fill)
            .ignoresSafeArea()
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isAspectFit.toggle()
                }
            }
            
            // Top Controls Bar
            VStack {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(camera.name)
                                .font(.headline)
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                            
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                Text("REC")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.8))
                            .clipShape(Capsule())
                        }
                        
                        Text(camera.subtitle)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.8))
                    }
                    
                    Spacer()
                    
                    Button {
                        isAspectFit.toggle()
                    } label: {
                        Image(systemName: isAspectFit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(10)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                    
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(10)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                }
                .padding()
                .background(
                    LinearGradient(
                        colors: [Color.black.opacity(0.8), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                
                Spacer()
                
                // Bottom Quick Actions Dock
                VStack(spacing: 12) {
                    if let msg = service.lastOpenedMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(msg)
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.85))
                        .clipShape(Capsule())
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    
                    // 3D Printer Telemetry Pill (if bambu)
                    if camera.id == "bambu" {
                        HStack(spacing: 16) {
                            HStack(spacing: 4) {
                                Text("Прогресс:")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                Text("\(service.telemetry.progress)%")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(.cyan)
                            }
                            
                            HStack(spacing: 4) {
                                Text("Сопло:")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                Text("\(Int(service.telemetry.nozzle_temp))°C")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(.red)
                            }
                            
                            HStack(spacing: 4) {
                                Text("Стол:")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                Text("\(Int(service.telemetry.bed_temp))°C")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(.orange)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                    }
                    
                    // Controls
                    HStack(spacing: 14) {
                        if camera.canOpenDoor {
                            Button {
                                Task {
                                    let entrance = camera.id == "domofon4" ? 4 : 2
                                    await service.openDoor(entrance: entrance)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "door.left.hand.open")
                                    Text(service.isOpeningDoor ? "Открываем..." : "Открыть Подъезд")
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.green)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .disabled(service.isOpeningDoor)
                        }
                        
                        if camera.canToggleTorch {
                            Button {
                                Task { await service.toggleTorch() }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: service.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                    Text(service.isTorchOn ? "Фонарик ВКЛ" : "Фонарик ВЫКЛ")
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(service.isTorchOn ? Color.yellow : Color.white.opacity(0.2))
                                .foregroundColor(service.isTorchOn ? .black : .white)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }
                        
                        if let code = camera.emergencyCode {
                            VStack(spacing: 2) {
                                Text("Код двери:")
                                    .font(.system(size: 10))
                                    .foregroundColor(.gray)
                                Text(code)
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 24)
            }
        }
    }
}
