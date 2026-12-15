#!/usr/bin/env python3
"""
honor_cctv_manager.py - Honor 9 Lite Smart Station CCTV & 10-Day Retention
Location: /usr/local/bin/honor_cctv_manager.py
"""

import os
import sys
import time
import json
import glob
import subprocess
import threading
import urllib.request

# Configuration
STORAGE_ROOT = "/media/ilnaz/disk4/honor_cctv"
RECORDINGS_DIR = os.path.join(STORAGE_ROOT, "recordings")
EVENTS_DIR = os.path.join(STORAGE_ROOT, "events")
TELEMETRY_JSON = os.path.join(STORAGE_ROOT, "phone_telemetry.json")

RETENTION_DAYS = 4
SEGMENT_SECONDS = 900  # 15 minutes per video segment

CAM_URL = "http://192.168.0.106:8080"
ADB_DEV = "192.168.0.106:5555"

STATE = {
    "recording_active": False,
    "camera_online": False,
    "storage_used_mb": 0,
    "recordings_count": 0,
    "battery": 0,
    "temp": 0.0,
    "charging": "usb",
    "updated_at": ""
}

def check_and_revive_camera():
    """Verify camera stream is online; if dead, auto-launch IP Webcam in background via ADB."""
    try:
        req = urllib.request.Request(f"{CAM_URL}/status.json")
        with urllib.request.urlopen(req, timeout=2.5) as r:
            if r.status == 200:
                STATE["camera_online"] = True
                return True
    except Exception:
        pass

    STATE["camera_online"] = False
    print("[Honor CCTV] Camera offline, attempting auto-launch via ADB...")
    try:
        # Check adb connection
        subprocess.run(["adb", "connect", ADB_DEV], capture_output=True, timeout=3)
        # Launch Configuration
        subprocess.run(["adb", "-s", ADB_DEV, "shell", "am start -n com.pas.webcam/.Configuration"], capture_output=True, timeout=3)
        time.sleep(2)
        # Tap Start server
        subprocess.run(["adb", "-s", ADB_DEV, "shell", "input tap 500 1700"], capture_output=True, timeout=2)
        time.sleep(2)
        # Tap Actions menu
        subprocess.run(["adb", "-s", ADB_DEV, "shell", "input tap 1000 168"], capture_output=True, timeout=2)
        time.sleep(1)
        # Tap Run in background
        subprocess.run(["adb", "-s", ADB_DEV, "shell", "input tap 500 830"], capture_output=True, timeout=2)
        time.sleep(1)
        # Bring Kiosk display back to front
        subprocess.run(["adb", "-s", ADB_DEV, "shell", "am start -n de.ozerov.fully/.MainActivity"], capture_output=True, timeout=3)
        time.sleep(2)
        
        # Test again
        req = urllib.request.Request(f"{CAM_URL}/status.json")
        with urllib.request.urlopen(req, timeout=2.5) as r:
            if r.status == 200:
                STATE["camera_online"] = True
                print("[Honor CCTV] Successfully revived camera in background!")
                return True
    except Exception as e:
        print(f"[Honor CCTV] Revive failed: {e}")

    return False

def calculate_storage():
    """Calculate total size of Honor recordings."""
    total = 0
    try:
        recs = glob.glob(os.path.join(RECORDINGS_DIR, "*.mp4"))
        for f in recs:
            total += os.path.getsize(f)
        STATE["storage_used_mb"] = round(total / (1024 * 1024), 2)
        STATE["recordings_count"] = len(recs)
    except Exception:
        pass

def retention_cleaner():
    """Remove segments older than RETENTION_DAYS."""
    now = time.time()
    cutoff = now - (RETENTION_DAYS * 86400)
    deleted = 0
    for f in glob.glob(os.path.join(RECORDINGS_DIR, "*.mp4")):
        try:
            if os.path.getmtime(f) < cutoff:
                os.remove(f)
                deleted += 1
        except Exception as e:
            print(f"[Cleaner] Error deleting {f}: {e}")
    calculate_storage()
    if deleted > 0:
        print(f"[Cleaner] Removed {deleted} segments older than {RETENTION_DAYS} days.")

def cleaner_worker():
    while True:
        try:
            retention_cleaner()
        except Exception:
            pass
        time.sleep(3600)

def telemetry_worker():
    while True:
        try:
            calculate_storage()
            data_collected = False
            try:
                req = urllib.request.Request(f"{CAM_URL}/status.json")
                with urllib.request.urlopen(req, timeout=2.0) as r:
                    ipw = json.loads(r.read().decode())
                    dev_info = ipw.get("deviceInfo", {})
                    cap = int(dev_info.get("batteryPercent", 0))
                    volt = round(float(dev_info.get("batteryVoltage", 3.7)), 2)
                    temp = round(float(dev_info.get("batteryTemperatureC", 25.0)), 1)
                    charging = dev_info.get("batteryCharging", "ac")
                    data = {
                        "online": True,
                        "recording": STATE["recording_active"],
                        "battery": cap,
                        "voltage_v": volt,
                        "temp": temp,
                        "charging": "Заряжается" if charging != "none" else "От батареи",
                        "storage_used_mb": STATE["storage_used_mb"],
                        "recordings_count": STATE["recordings_count"],
                        "retention_days": RETENTION_DAYS,
                        "updated_at": time.strftime("%H:%M:%S")
                    }
                    tmp = TELEMETRY_JSON + ".tmp"
                    with open(tmp, "w", encoding="utf-8") as f:
                        json.dump(data, f, ensure_ascii=False, indent=2)
                    os.replace(tmp, TELEMETRY_JSON)
                    data_collected = True
            except Exception:
                pass

            if not data_collected:
                data = {
                    "online": False,
                    "recording": STATE["recording_active"],
                    "battery": 0,
                    "voltage_v": 0,
                    "temp": 0,
                    "charging": "Оффлайн",
                    "storage_used_mb": STATE["storage_used_mb"],
                    "recordings_count": STATE["recordings_count"],
                    "retention_days": RETENTION_DAYS,
                    "updated_at": time.strftime("%H:%M:%S")
                }
                tmp = TELEMETRY_JSON + ".tmp"
                with open(tmp, "w", encoding="utf-8") as f:
                    json.dump(data, f, ensure_ascii=False, indent=2)
                os.replace(tmp, TELEMETRY_JSON)
        except Exception:
            pass
        time.sleep(10)

def recorder_worker():
    print("[Honor CCTV Recorder] Worker started.")
    while True:
        try:
            if not check_and_revive_camera():
                time.sleep(5)
                continue

            video_url = f"{CAM_URL}/video"
            output_pattern = os.path.join(RECORDINGS_DIR, "honor_%Y-%m-%d_%H-%M-%S.mp4")

            cmd = [
                "ffmpeg",
                "-hide_banner",
                "-loglevel", "warning",
                "-y",
                "-re",
                "-i", video_url,
                "-an",
                "-c:v", "h264_nvenc",
                "-preset", "p4",
                "-cq", "28",
                "-b:v", "1500k",
                "-maxrate", "2500k",
                "-bufsize", "3000k",
                "-f", "segment",
                "-segment_time", str(SEGMENT_SECONDS),
                "-segment_format", "mp4",
                "-reset_timestamps", "1",
                "-strftime", "1",
                output_pattern
            ]

            print(f"[Honor CCTV] Launching FFmpeg recording to {RECORDINGS_DIR}...")
            STATE["recording_active"] = True
            proc = subprocess.Popen(cmd)
            proc.wait()
            STATE["recording_active"] = False
            print(f"[Honor CCTV] FFmpeg exited (code {proc.returncode}). Re-evaluating in 5s...")
            time.sleep(5)
        except Exception as e:
            STATE["recording_active"] = False
            print(f"[Honor CCTV] Recorder exception: {e}")
            time.sleep(5)

def main():
    os.makedirs(RECORDINGS_DIR, exist_ok=True)
    os.makedirs(EVENTS_DIR, exist_ok=True)
    calculate_storage()

    t_clean = threading.Thread(target=cleaner_worker, daemon=True)
    t_clean.start()

    t_telem = threading.Thread(target=telemetry_worker, daemon=True)
    t_telem.start()

    recorder_worker()

if __name__ == "__main__":
    main()
