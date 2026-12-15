#!/usr/bin/env python3
import os
import sys
import time
import subprocess
import threading
import sqlite3
import datetime
import urllib.request
import cv2
import numpy as np

RECORD_BASE = "/media/ilnaz/disk4/intercom_recordings"
THUMBS_DIR = os.path.join(RECORD_BASE, "thumbnails")
DB_PATH = os.path.join(RECORD_BASE, "events.db")

CAMERAS = {
    "domofon4": {
        "name": "Подъезд №4",
        "url": "https://streamer108.tattelecom.ru/intercom_2490/index.m3u8?token=YOUR_INTERCOM_TOKEN",
        "type": "hls_record",
        "vault_dir": "/media/ilnaz/disk4/intercom_recordings/domofon4",
        "retention_hours": 48
    },
    "domofon2": {
        "name": "Подъезд №2",
        "url": "https://streamer137.tattelecom.ru/intercom_6151/index.m3u8?token=YOUR_INTERCOM_TOKEN",
        "type": "hls_record",
        "vault_dir": "/media/ilnaz/disk4/intercom_recordings/domofon2",
        "retention_hours": 48
    },
    "closet": {
        "name": "Samsung M12 (Шкаф)",
        "snapshot_url": "http://192.168.0.106:8080/shot.jpg",
        "type": "pull_snapshot",
        "vault_dir": "/media/ilnaz/disk4/server_cctv/recordings",
        "retention_hours": 96
    },
    "honor": {
        "name": "Honor 9 Lite",
        "snapshot_url": "http://192.168.0.106:8080/shot.jpg",
        "type": "pull_snapshot",
        "vault_dir": "/media/ilnaz/disk4/honor_cctv/recordings",
        "retention_hours": 96
    },
    "printer": {
        "name": "3D Принтер Bambu",
        "snapshot_url": "http://127.0.0.1:18095/frame.jpg",
        "type": "pull_snapshot",
        "vault_dir": "/media/ilnaz/disk4/printer_recordings",
        "retention_hours": 96
    }
}

running = True
last_event_time = {}
current_chunks = {}

# Load YOLO model
yolo_model = None
try:
    from ultralytics import YOLO
    print("[AI] Loading YOLOv8n model...")
    yolo_model = YOLO("yolov8n.pt")
    print("[AI] YOLOv8n model ready for object detection.")
except Exception as e:
    print(f"[AI] YOLO initialization error: {e}. Will use background subtraction.")

def init_db():
    os.makedirs(RECORD_BASE, exist_ok=True)
    os.makedirs(THUMBS_DIR, exist_ok=True)
    for cam_id in CAMERAS:
        os.makedirs(os.path.join(RECORD_BASE, cam_id), exist_ok=True)
        
    conn = sqlite3.connect(DB_PATH)
    c = conn.cursor()
    c.execute('''
        CREATE TABLE IF NOT EXISTS timeline_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            camera_id TEXT,
            camera_name TEXT,
            event_type TEXT,
            title TEXT,
            timestamp TEXT,
            date_str TEXT,
            time_str TEXT,
            thumbnail_file TEXT,
            video_chunk TEXT,
            confidence REAL
        )
    ''')
    c.execute('CREATE INDEX IF NOT EXISTS idx_cam_date ON timeline_events (camera_id, date_str)')
    c.execute('CREATE INDEX IF NOT EXISTS idx_ts ON timeline_events (timestamp)')
    conn.commit()
    conn.close()

def log_event(cam_id, cam_name, event_type, title, frame, conf=0.85, video_chunk=None):
    now = time.time()
    # Cooldown 15s per camera to avoid spam
    if now - last_event_time.get(cam_id, 0) < 15:
        return
    last_event_time[cam_id] = now

    ts_dt = datetime.datetime.now()
    ts_str = ts_dt.strftime("%Y-%m-%d %H:%M:%S")
    date_str = ts_dt.strftime("%Y-%m-%d")
    time_str = ts_dt.strftime("%H:%M:%S")

    thumb_filename = f"{cam_id}_{int(now)}.jpg"
    thumb_path = os.path.join(THUMBS_DIR, thumb_filename)
    try:
        cv2.imwrite(thumb_path, frame, [int(cv2.IMWRITE_JPEG_QUALITY), 82])
    except Exception as e:
        print(f"[DB] Error saving thumbnail: {e}")
        return

    # Find closest active or recent chunk if not given
    if not video_chunk:
        video_chunk = current_chunks.get(cam_id)
        if not video_chunk:
            vault_dir = CAMERAS.get(cam_id, {}).get("vault_dir", os.path.join(RECORD_BASE, cam_id))
            if os.path.exists(vault_dir):
                files = sorted([f for f in os.listdir(vault_dir) if f.endswith(".mp4")])
                if files:
                    video_chunk = files[-1]

    try:
        conn = sqlite3.connect(DB_PATH)
        c = conn.cursor()
        c.execute('''
            INSERT INTO timeline_events 
            (camera_id, camera_name, event_type, title, timestamp, date_str, time_str, thumbnail_file, video_chunk, confidence)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''', (cam_id, cam_name, event_type, title, ts_str, date_str, time_str, thumb_filename, video_chunk, conf))
        conn.commit()
        conn.close()
        print(f"[EVENT] Logged: [{cam_name}] {title} at {time_str}")
    except Exception as e:
        print(f"[DB] Error logging event: {e}")

def recorder_worker(cam_id, stream_url):
    """Captures HLS stream and segments into MP4 with moov atom at beginning."""
    cam_dir = os.path.join(RECORD_BASE, cam_id)
    latest_jpg = os.path.join(RECORD_BASE, f"{cam_id}_latest.jpg")
    
    while running:
        out_pattern = os.path.join(cam_dir, "%Y%m%d_%H%M%S.mp4")
        cmd = [
            "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-reconnect", "1", "-reconnect_at_eof", "1", "-reconnect_streamed", "1",
            "-reconnect_delay_max", "5",
            "-i", stream_url,
            "-c", "copy",
            "-bsf:a", "aac_adtstoasc",
            "-f", "segment", "-segment_time", "600", "-reset_timestamps", "1",
            "-segment_format", "mp4",
            "-segment_format_options", "movflags=frag_keyframe+empty_moov+default_base_moof",
            "-strftime", "1", out_pattern,
            "-vf", "fps=1", "-update", "1", "-y", latest_jpg
        ]
        try:
            print(f"[RECORDER] Starting capture for {cam_id}...")
            proc = subprocess.Popen(cmd)
            while running:
                if proc.poll() is not None:
                    print(f"[RECORDER] FFmpeg stream disconnected for {cam_id}. Reconnecting in 3s...")
                    break
                try:
                    files = sorted([f for f in os.listdir(cam_dir) if f.endswith(".mp4")])
                    if files:
                        current_chunks[cam_id] = files[-1]
                except Exception:
                    pass
                time.sleep(3)
        except Exception as e:
            print(f"[RECORDER] Error on {cam_id}: {e}")
            time.sleep(4)

def snapshot_puller_worker(cam_id, snap_url):
    """Pulls snapshot from local camera endpoint every 2.5 seconds for AI analysis."""
    latest_jpg = os.path.join(RECORD_BASE, f"{cam_id}_latest.jpg")
    vault_dir = CAMERAS[cam_id]["vault_dir"]
    
    while running:
        try:
            req = urllib.request.Request(snap_url, headers={"User-Agent": "CCTV-AI/1.0"})
            with urllib.request.urlopen(req, timeout=2.0) as resp:
                data = resp.read()
                if len(data) > 1000:
                    with open(latest_jpg, "wb") as f:
                        f.write(data)
            # Update newest chunk reference
            if os.path.exists(vault_dir):
                files = sorted([f for f in os.listdir(vault_dir) if f.endswith(".mp4")])
                if files:
                    current_chunks[cam_id] = files[-1]
        except Exception:
            pass
        time.sleep(2.5)

def ai_analyzer_worker(cam_id):
    """Reads latest.jpg and runs YOLOv8 object & motion detection."""
    global yolo_model
    fgbg = cv2.createBackgroundSubtractorMOG2(history=300, varThreshold=32, detectShadows=False)
    cam_name = CAMERAS[cam_id]["name"]
    latest_jpg = os.path.join(RECORD_BASE, f"{cam_id}_latest.jpg")
    
    time.sleep(4)
    last_processed_mtime = 0
    
    while running:
        try:
            if not os.path.exists(latest_jpg):
                time.sleep(2)
                continue
                
            mtime = os.path.getmtime(latest_jpg)
            if mtime == last_processed_mtime:
                time.sleep(1)
                continue
            last_processed_mtime = mtime

            frame = cv2.imread(latest_jpg)
            if frame is None:
                time.sleep(1)
                continue

            h, w = frame.shape[:2]
            detected = False

            # 1. AI YOLO Detection
            if yolo_model is not None:
                try:
                    results = yolo_model(frame, verbose=False, conf=0.35, classes=[0, 15, 16, 2, 7])
                    for r in results:
                        for box in r.boxes:
                            cls_id = int(box.cls[0])
                            conf = float(box.conf[0])
                            x1, y1, x2, y2 = map(int, box.xyxy[0])
                            
                            label = "Объект"
                            event_type = "motion"
                            color = (0, 255, 0)
                            
                            if cls_id == 0:  # Person
                                label = f"Человек ({int(conf*100)}%)"
                                event_type = "person"
                                color = (0, 220, 0)
                            elif cls_id in [15, 16]:  # Cat / Dog
                                label = f"Животное / Собака ({int(conf*100)}%)"
                                event_type = "dog"
                                color = (255, 165, 0)
                            elif cls_id in [2, 7]:  # Car / Truck
                                label = f"Автомобиль ({int(conf*100)}%)"
                                event_type = "car"
                                color = (56, 189, 248)

                            cv2.rectangle(frame, (x1, y1), (x2, y2), color, 2)
                            cv2.putText(frame, label, (x1, max(24, y1 - 8)), cv2.FONT_HERSHEY_SIMPLEX, 0.65, color, 2)
                            
                            title = f"{label} у {cam_name}"
                            log_event(cam_id, cam_name, event_type, title, frame, conf=conf)
                            detected = True
                            break
                        if detected: break
                except Exception as ex:
                    print(f"[AI] YOLO error on {cam_id}: {ex}")

            # 2. Motion Fallback
            if not detected:
                fgmask = fgbg.apply(frame)
                motion_pixels = cv2.countNonZero(fgmask)
                total_pixels = w * h
                motion_ratio = motion_pixels / total_pixels
                
                if motion_ratio > 0.04:  # >4% movement
                    contours, _ = cv2.findContours(fgmask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
                    for cnt in contours:
                        if cv2.contourArea(cnt) > 3000:
                            x, y, cw, ch = cv2.boundingRect(cnt)
                            aspect = ch / float(cw) if cw > 0 else 1
                            
                            event_type = "motion"
                            title = f"Движение у {cam_name}"
                            color = (0, 200, 255)
                            
                            if aspect > 1.8 and ch > h * 0.25:
                                event_type = "person"
                                title = f"Человек у {cam_name}"
                                color = (0, 255, 0)
                            elif 0.7 < aspect < 1.4 and cw > w * 0.15:
                                event_type = "dog"
                                title = f"Животное у {cam_name}"
                                color = (255, 140, 0)
                                
                            cv2.rectangle(frame, (x, y), (x + cw, y + ch), color, 2)
                            cv2.putText(frame, title, (x, max(20, y - 6)), cv2.FONT_HERSHEY_SIMPLEX, 0.6, color, 2)
                            log_event(cam_id, cam_name, event_type, title, frame, conf=0.75)
                            break

            time.sleep(1.5)
        except Exception as e:
            time.sleep(2)

def retention_worker():
    """Removes recordings older than retention_hours (48h for intercoms, 96h / 4 days for other cameras)."""
    while running:
        try:
            now = time.time()
            for cam_id, cfg in CAMERAS.items():
                hours = cfg.get("retention_hours", 48)
                cutoff = now - (hours * 3600)
                vault_dir = cfg.get("vault_dir", os.path.join(RECORD_BASE, cam_id))
                if os.path.exists(vault_dir):
                    for fname in os.listdir(vault_dir):
                        if fname.endswith(".mp4"):
                            fpath = os.path.join(vault_dir, fname)
                            try:
                                if os.path.getmtime(fpath) < cutoff:
                                    os.remove(fpath)
                                    print(f"[RETENTION] Deleted old {cam_id} recording: {fname}")
                            except Exception:
                                pass

            # Clean Thumbnails and DB records older than 4 days
            if os.path.exists(DB_PATH):
                cutoff_dt = datetime.datetime.fromtimestamp(now - 345600).strftime("%Y-%m-%d %H:%M:%S")
                conn = sqlite3.connect(DB_PATH)
                c = conn.cursor()
                c.execute("SELECT thumbnail_file FROM timeline_events WHERE timestamp < ?", (cutoff_dt,))
                old_thumbs = c.fetchall()
                for row in old_thumbs:
                    if row[0]:
                        tpath = os.path.join(THUMBS_DIR, row[0])
                        if os.path.exists(tpath):
                            try:
                                os.remove(tpath)
                            except Exception:
                                pass
                c.execute("DELETE FROM timeline_events WHERE timestamp < ?", (cutoff_dt,))
                conn.commit()
                conn.close()
        except Exception as e:
            print(f"[RETENTION] Error: {e}")
        time.sleep(1800)

def main():
    print("[INIT] Starting CCTV AI Recorder & Unified Camera Vision Engine...")
    init_db()

    threads = []
    for cam_id, cfg in CAMERAS.items():
        if cfg.get("type") == "hls_record":
            t_rec = threading.Thread(target=recorder_worker, args=(cam_id, cfg["url"]), daemon=True)
            t_rec.start()
            threads.append(t_rec)
        elif cfg.get("type") == "pull_snapshot":
            t_pull = threading.Thread(target=snapshot_puller_worker, args=(cam_id, cfg["snapshot_url"]), daemon=True)
            t_pull.start()
            threads.append(t_pull)

        t_ai = threading.Thread(target=ai_analyzer_worker, args=(cam_id,), daemon=True)
        t_ai.start()
        threads.append(t_ai)

    t_ret = threading.Thread(target=retention_worker, daemon=True)
    t_ret.start()
    threads.append(t_ret)

    print("[SYSTEM] All camera workers and neural pipelines active. Running...")
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        global running
        running = False
        print("[SYSTEM] Exiting gracefully...")

if __name__ == "__main__":
    main()
