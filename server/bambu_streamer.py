#!/usr/bin/env python3
import socket
import ssl
import struct
import threading
import time
import json
import sqlite3
import http.server
import socketserver
import subprocess
import os

BAMBU_IP = "192.168.0.103"
BAMBU_PORT = 6000
BAMBU_USER = "bblp"
BAMBU_CODES = ["YOUR_BAMBU_ACCESS_CODE"]
HTTP_PORT = 18095
HA_DB = "/root/homeassistant/config/home-assistant_v2.db"
RECORD_DIR = "/media/ilnaz/disk4/printer_recordings"
RETENTION_DAYS = 4

latest_frame = None
frame_lock = threading.Lock()
frame_event = threading.Event()
running = True

def get_telemetry():
    telemetry = {
        "status": "idle",
        "progress": 0,
        "current_layer": 0,
        "total_layers": 0,
        "nozzle_temp": 0,
        "nozzle_target": 0,
        "bed_temp": 0,
        "bed_target": 0,
        "remaining_time": "—",
        "filename": "Нет файла",
        "speed": "standard"
    }
    try:
        conn = sqlite3.connect(HA_DB, timeout=2.0)
        c = conn.cursor()
        c.execute('''
            SELECT sm.entity_id, s.state
            FROM states s
            JOIN states_meta sm ON s.metadata_id = sm.metadata_id
            WHERE sm.entity_id LIKE 'sensor.a1_%'
            AND s.state_id IN (
                SELECT MAX(state_id) FROM states GROUP BY metadata_id
            )
        ''')
        rows = dict(c.fetchall())
        conn.close()

        def safe_int(v, default=0):
            try: return int(float(v))
            except: return default

        def safe_float(v, default=0.0):
            try: return round(float(v), 1)
            except: return default

        telemetry["status"] = rows.get("sensor.a1_03900d680602613_print_status", "idle")
        telemetry["progress"] = safe_int(rows.get("sensor.a1_03900d680602613_print_progress", 0))
        telemetry["current_layer"] = safe_int(rows.get("sensor.a1_03900d680602613_current_layer", 0))
        telemetry["total_layers"] = safe_int(rows.get("sensor.a1_03900d680602613_total_layer_count", 0))
        telemetry["nozzle_temp"] = safe_float(rows.get("sensor.a1_03900d680602613_nozzle_temperature", 0))
        telemetry["nozzle_target"] = safe_float(rows.get("sensor.a1_03900d680602613_nozzle_target_temperature", 0))
        telemetry["bed_temp"] = safe_float(rows.get("sensor.a1_03900d680602613_bed_temperature", 0))
        telemetry["bed_target"] = safe_float(rows.get("sensor.a1_03900d680602613_bed_target_temperature", 0))
        telemetry["filename"] = rows.get("sensor.a1_03900d680602613_gcode_filename", "Untitled.3mf")
        telemetry["speed"] = rows.get("sensor.a1_03900d680602613_speed_profile", "standard")

        raw_rem = safe_float(rows.get("sensor.a1_03900d680602613_remaining_time", 0))
        if raw_rem > 0:
            hrs = int(raw_rem)
            mins = int((raw_rem - hrs) * 60)
            telemetry["remaining_time"] = f"{hrs} ч {mins} мин" if hrs > 0 else f"{mins} мин"
    except Exception:
        pass
    return telemetry

def bambu_worker():
    global latest_frame, running
    read_chunk_size = 4096

    while running:
        for code in BAMBU_CODES:
            auth_data = bytearray()
            auth_data += struct.pack("<I", 0x40)
            auth_data += struct.pack("<I", 0x3000)
            auth_data += struct.pack("<I", 0)
            auth_data += struct.pack("<I", 0)
            for c in BAMBU_USER: auth_data += struct.pack("<c", c.encode("ascii"))
            for _ in range(32 - len(BAMBU_USER)): auth_data += struct.pack("<x")
            for c in code: auth_data += struct.pack("<c", c.encode("ascii"))
            for _ in range(32 - len(code)): auth_data += struct.pack("<x")

            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE

            try:
                with socket.create_connection((BAMBU_IP, BAMBU_PORT), timeout=5) as raw_sock:
                    with ctx.wrap_socket(raw_sock, server_hostname=BAMBU_IP) as sock:
                        sock.write(auth_data)
                        sock.settimeout(6.0)
                        while running:
                            hdr = bytearray()
                            while len(hdr) < 16:
                                chunk = sock.recv(16 - len(hdr))
                                if not chunk: break
                                hdr += chunk
                            if len(hdr) < 16: break
                            
                            payload_size = struct.unpack("<I", hdr[0:4])[0]
                            if payload_size <= 0 or payload_size > 5_000_000:
                                break
                                
                            img = bytearray()
                            while len(img) < payload_size:
                                chunk = sock.recv(min(read_chunk_size, payload_size - len(img)))
                                if not chunk: break
                                img += chunk
                            if len(img) == payload_size:
                                with frame_lock:
                                    latest_frame = bytes(img)
                                    frame_event.set()
                                    frame_event.clear()
            except Exception:
                time.sleep(2)
        time.sleep(2)

def recorder_worker():
    """Records video stream in 15-minute MP4 segments on disk4 when stream is alive."""
    os.makedirs(RECORD_DIR, exist_ok=True)
    time.sleep(5)
    while running:
        if latest_frame is None:
            time.sleep(4)
            continue
        
        out_pattern = os.path.join(RECORD_DIR, "bambu_%Y%m%d_%H%M%S.mp4")
        cmd = [
            "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-use_wallclock_as_timestamps", "1",
            "-f", "mjpeg",
            "-i", f"http://127.0.0.1:{HTTP_PORT}/stream.mjpg",
            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "28",
            "-pix_fmt", "yuv420p",
            "-f", "segment", "-segment_time", "900", "-reset_timestamps", "1",
            "-strftime", "1", out_pattern
        ]
        try:
            proc = subprocess.Popen(cmd)
            while running:
                if proc.poll() is not None:
                    break
                time.sleep(2)
        except Exception:
            time.sleep(5)

def retention_worker():
    """Scans recordings directory every 30 minutes and deletes files older than 4 days."""
    max_age_seconds = RETENTION_DAYS * 86400
    while running:
        try:
            if os.path.exists(RECORD_DIR):
                now = time.time()
                for fname in os.listdir(RECORD_DIR):
                    if fname.endswith(".mp4"):
                        fpath = os.path.join(RECORD_DIR, fname)
                        try:
                            if now - os.path.getmtime(fpath) > max_age_seconds:
                                os.remove(fpath)
                                print(f"[Retention] Deleted expired recording: {fname}")
                        except Exception:
                            pass
        except Exception:
            pass
        time.sleep(1800)

class StreamingHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_HEAD(self):
        clean_path = self.path.split('?')[0]
        if clean_path in ("/stream.mjpg", "/frame.jpg", "/telemetry.json", "/health"):
            self.send_response(200)
            if clean_path == "/stream.mjpg":
                self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
            elif clean_path in ["/frame.jpg", "/snapshot.jpg", "/shot.jpg"]:
                self.send_header("Content-Type", "image/jpeg")
            elif clean_path == "/telemetry.json":
                self.send_header("Content-Type", "application/json; charset=utf-8")
            else:
                self.send_header("Content-Type", "text/plain")
            self.send_header("Cache-Control", "no-cache, private, no-store, must-revalidate")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
        else:
            self.send_error(404)

    def do_GET(self):
        global latest_frame
        clean_path = self.path.split('?')[0]
        if clean_path == "/stream.mjpg":
            self.send_response(200)
            self.send_header("Age", "0")
            self.send_header("Cache-Control", "no-cache, private, no-store, must-revalidate")
            self.send_header("Pragma", "no-cache")
            self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            try:
                while running:
                    frame = None
                    with frame_lock:
                        if latest_frame: frame = latest_frame
                    if frame:
                        part = (
                            b"--frame\r\n"
                            b"Content-Type: image/jpeg\r\n"
                            b"Content-Length: " + str(len(frame)).encode('ascii') + b"\r\n\r\n" +
                            frame + b"\r\n"
                        )
                        self.wfile.write(part)
                    frame_event.wait(timeout=0.8)
            except (BrokenPipeError, ConnectionResetError):
                pass
            except Exception:
                pass
        elif clean_path in ["/frame.jpg", "/snapshot.jpg", "/shot.jpg"]:
            frame = None
            with frame_lock:
                if latest_frame: frame = latest_frame
            if frame:
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("Content-Length", str(len(frame)))
                self.send_header("Cache-Control", "no-cache, no-store, must-revalidate")
                self.send_header("Access-Control-Allow-Origin", "*")
                self.end_headers()
                self.wfile.write(frame)
            else:
                self.send_error(503, "Camera initializing...")
        elif clean_path == "/telemetry.json":
            data = json.dumps(get_telemetry(), ensure_ascii=False).encode('utf-8')
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-cache, no-store, must-revalidate")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(data)
        elif clean_path == "/health":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(b"OK")
        else:
            self.send_error(404)

class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True

def main():
    t_cam = threading.Thread(target=bambu_worker, daemon=True)
    t_cam.start()
    
    t_rec = threading.Thread(target=recorder_worker, daemon=True)
    t_rec.start()
    
    t_ret = threading.Thread(target=retention_worker, daemon=True)
    t_ret.start()

    server = ThreadingHTTPServer(("0.0.0.0", HTTP_PORT), StreamingHandler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass

if __name__ == "__main__":
    main()
