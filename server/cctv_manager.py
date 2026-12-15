#!/usr/bin/env python3
"""
cctv_manager.py - Samsung M12 Closet CCTV, 10-Day Retention, Telemetry & Vision AI
Location: /usr/local/bin/cctv_manager.py
"""

import os
import sys
import time
import json
import base64
import io
import glob
import subprocess
import threading
import urllib.request
from datetime import datetime
from PIL import Image, ImageStat

# Configuration
STORAGE_ROOT = "/media/ilnaz/disk4/server_cctv"
RECORDINGS_DIR = os.path.join(STORAGE_ROOT, "recordings")
EVENTS_DIR = os.path.join(STORAGE_ROOT, "events")
EVENTS_JSON = os.path.join(EVENTS_DIR, "events.json")
TELEMETRY_JSON = os.path.join(STORAGE_ROOT, "phone_telemetry.json")

RETENTION_DAYS = 4
SEGMENT_SECONDS = 900  # 15 minutes per video file

CAM_USB_URL = "http://127.0.0.1:18080"
CAM_WIFI_URL = "http://192.168.0.106:8080"
OLLAMA_URL = "http://127.0.0.1:11434/api/generate"

# Shared State
STATE = {
    "recording_active": False,
    "last_segment": "",
    "door_state": "closed",
    "last_event_time": 0,
    "last_event_desc": "Шкаф закрыт",
    "events_count": 0,
    "camera_online": False,
    "camera_url": CAM_USB_URL,
    "storage_used_mb": 0
}

def get_cam_url():
    """Detect active camera URL (Wi-Fi first, then USB fallback). Auto-launch IP Webcam if dead."""
    for url in [CAM_WIFI_URL, CAM_USB_URL]:
        try:
            req = urllib.request.Request(f"{url}/status.json")
            with urllib.request.urlopen(req, timeout=2) as r:
                if r.status == 200:
                    STATE["camera_url"] = url
                    STATE["camera_online"] = True
                    return url
        except Exception:
            pass
    # If camera server is not running, auto-start IP Webcam via root over Wi-Fi / USB
    try:
        dev = get_adb_device()
        subprocess.run(['adb', '-s', dev, 'shell', 'su -c "am start -n com.pas.webcam/.Rolling"'], capture_output=True, timeout=3)
        time.sleep(2)
    except Exception:
        pass
    STATE["camera_online"] = False
    return CAM_WIFI_URL

def calculate_storage():
    """Calculate total size of recordings."""
    total = 0
    try:
        for f in glob.glob(os.path.join(RECORDINGS_DIR, "*.mp4")):
            total += os.path.getsize(f)
        STATE["storage_used_mb"] = round(total / (1024 * 1024), 2)
    except Exception:
        pass

def retention_cleaner():
    """Remove video segments and event snapshots older than RETENTION_DAYS."""
    now = time.time()
    cutoff = now - (RETENTION_DAYS * 86400)
    
    # Clean recordings
    deleted_recs = 0
    for f in glob.glob(os.path.join(RECORDINGS_DIR, "*.mp4")):
        try:
            if os.path.getmtime(f) < cutoff:
                os.remove(f)
                deleted_recs += 1
        except Exception as e:
            print(f"[Cleaner] Error deleting {f}: {e}")
            
    # Clean old event snapshots
    for f in glob.glob(os.path.join(EVENTS_DIR, "event_*.jpg")):
        try:
            if os.path.getmtime(f) < cutoff:
                os.remove(f)
        except Exception:
            pass
            
    calculate_storage()
    if deleted_recs > 0:
        print(f"[Cleaner] Removed {deleted_recs} segments older than {RETENTION_DAYS} days.")

def recorder_worker():
    """Continuous NVENC recording loop without audio."""
    print("[Recorder] Thread started.")
    while True:
        try:
            cam_url = get_cam_url()
            video_url = f"{cam_url}/video"
            
            output_pattern = os.path.join(RECORDINGS_DIR, "%Y-%m-%d_%H-%M-%S.mp4")
            
            # NVENC hardware encoding on GTX 1050 Ti without sound (-an)
            cmd = [
                "ffmpeg",
                "-hide_banner",
                "-loglevel", "warning",
                "-y",
                "-re",
                "-i", video_url,
                "-an",  # NO AUDIO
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
            
            print(f"[Recorder] Launching FFmpeg with stream: {video_url}")
            STATE["recording_active"] = True
            proc = subprocess.Popen(cmd)
            proc.wait()
            STATE["recording_active"] = False
            print(f"[Recorder] FFmpeg exited with code {proc.returncode}. Restarting in 5s...")
            time.sleep(5)
        except Exception as e:
            STATE["recording_active"] = False
            print(f"[Recorder] Exception: {e}. Retrying in 5s...")
            time.sleep(5)

def analyze_with_ai(image_path):
    """Pass image thumbnail to Moondream Vision AI."""
    try:
        im = Image.open(image_path)
        im.thumbnail((512, 512))
        buf = io.BytesIO()
        im.save(buf, format="JPEG", quality=80)
        img_b64 = base64.b64encode(buf.getvalue()).decode("utf-8")
        
        payload = {
            "model": "moondream",
            "prompt": "Describe what is in this image. Is someone opening the cabinet? Who or what objects are visible? Be concise in one sentence.",
            "images": [img_b64],
            "stream": False
        }
        
        req = urllib.request.Request(
            OLLAMA_URL,
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"}
        )
        
        with urllib.request.urlopen(req, timeout=40) as r:
            data = json.loads(r.read().decode("utf-8"))
            desc_en = data.get("response", "").strip()
            desc_ru = format_russian_summary(desc_en)
            return desc_en, desc_ru
    except Exception as e:
        print(f"[AI] Error: {e}")
        return "Cabinet opened", "Зафиксировано открытие двери шкафа сервера"

def format_russian_summary(en_text):
    """Create clear Russian summary for log & notifications."""
    en_lower = en_text.lower()
    items = []
    if "hand" in en_lower:
        items.append("рука человека")
    if "person" in en_lower or "man" in en_lower or "woman" in en_lower:
        items.append("человек перед шкафом")
    if "monitor" in en_lower or "screen" in en_lower:
        items.append("экран / индикация")
    if "wire" in en_lower or "cable" in en_lower:
        items.append("провода / кабели")
    if "light" in en_lower or "blue" in en_lower:
        items.append("световая подсветка")
        
    if items:
        return f"Шкаф открыт: {', '.join(items)}. ({en_text})"
    return f"Шкаф открыт: {en_text}"

def ai_watcher_worker():
    """Monitor brightness & movement, trigger AI when cabinet opened."""
    print("[AI Watcher] Thread started.")
    prev_mean = None
    cooldown = 0
    
    while True:
        try:
            time.sleep(1.5)
            cam_url = get_cam_url()
            shot_url = f"{cam_url}/shot.jpg"
            
            req = urllib.request.Request(shot_url)
            with urllib.request.urlopen(req, timeout=3) as r:
                img_data = r.read()
                
            im = Image.open(io.BytesIO(img_data)).convert("L")
            stat = ImageStat.Stat(im)
            mean_brightness = stat.mean[0]
            
            if prev_mean is None:
                prev_mean = mean_brightness
                continue
                
            brightness_delta = mean_brightness - prev_mean
            prev_mean = mean_brightness
            
            is_door_opening = (mean_brightness > 22 and brightness_delta > 8) or (brightness_delta > 18)
            
            now = time.time()
            if is_door_opening and (now - cooldown > 45):
                cooldown = now
                timestamp_str = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
                print(f"[AI Watcher] 🚪 CABINET DOOR OPEN DETECTED! (Brightness: {mean_brightness:.1f})")
                
                event_filename = f"event_{timestamp_str}.jpg"
                event_path = os.path.join(EVENTS_DIR, event_filename)
                with open(event_path, "wb") as f_out:
                    f_out.write(img_data)
                    
                print("[AI Watcher] Running Moondream Vision AI inference...")
                desc_en, desc_ru = analyze_with_ai(event_path)
                print(f"[AI Watcher] Result: {desc_ru}")
                
                STATE["door_state"] = "open"
                STATE["last_event_time"] = timestamp_str
                STATE["last_event_desc"] = desc_ru
                
                events = []
                if os.path.exists(EVENTS_JSON):
                    try:
                        with open(EVENTS_JSON, "r", encoding="utf-8") as f:
                            events = json.load(f)
                    except Exception:
                        events = []
                        
                event_entry = {
                    "id": len(events) + 1,
                    "timestamp": timestamp_str,
                    "date_human": datetime.now().strftime("%d.%m.%Y %H:%M:%S"),
                    "snapshot": event_filename,
                    "brightness": round(mean_brightness, 1),
                    "description": desc_ru,
                    "description_en": desc_en
                }
                events.insert(0, event_entry)
                events = events[:100]
                
                with open(EVENTS_JSON, "w", encoding="utf-8") as f:
                    json.dump(events, f, ensure_ascii=False, indent=2)
                    
                STATE["events_count"] = len(events)
            elif mean_brightness < 15:
                STATE["door_state"] = "closed"
                
        except Exception:
            time.sleep(2)

def get_adb_device():
    """Return best ADB device target (Wi-Fi 192.168.0.106:5555 or USB)."""
    try:
        res = subprocess.run(['adb', 'devices'], capture_output=True, text=True, timeout=2)
        out = res.stdout
        if '192.168.0.106:5555\tdevice' in out:
            return '192.168.0.106:5555'
        if 'RF8T10M04HV\tdevice' in out:
            return 'RF8T10M04HV'
        # Try to connect over Wi-Fi
        subprocess.run(['adb', 'connect', '192.168.0.106:5555'], capture_output=True, timeout=3)
        return '192.168.0.106:5555'
    except Exception:
        return '192.168.0.106:5555'

def telemetry_worker():
    """Poll phone sysfs via adb (Wi-Fi/USB) or fallback to IP Webcam status."""
    print("[Telemetry] Thread started.")
    while True:
        data_collected = False
        try:
            dev = get_adb_device()
            cmd = ['adb', '-s', dev, 'shell', 'su -c "cat /sys/class/power_supply/battery/time_to_full_now; cat /sys/class/power_supply/battery/current_now; cat /sys/class/power_supply/battery/voltage_now; cat /sys/class/power_supply/battery/health; cat /sys/class/power_supply/battery/status; cat /sys/class/power_supply/battery/capacity; cat /sys/class/power_supply/ac/online"']
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=4)
            if res.returncode == 0:
                lines = [x.strip() for x in res.stdout.strip().split('\n') if x.strip()]
                if len(lines) >= 6:
                    ttf = int(lines[0]) if lines[0].lstrip('-').isdigit() else 0
                    cur = abs(int(lines[1])) if lines[1].lstrip('-').isdigit() else 0
                    volt = round(int(lines[2]) / 1000000, 2) if lines[2].isdigit() else 3.7
                    health = lines[3]
                    status = lines[4]
                    cap = int(lines[5]) if lines[5].isdigit() else 8
                    ac_online = (lines[6] == '1') if len(lines) >= 7 else False
                    
                    if ttf > 0:
                        h = ttf // 3600
                        m = (ttf % 3600) // 60
                        ttf_str = f"{h} ч {m} мин"
                    elif cap >= 85:
                        ttf_str = "Заряжен (Лимит 85%)"
                    else:
                        ttf_str = "Идёт зарядка"
                    
                    if ac_online:
                        status_str = "Заряжается от розетки (Быстрая)"
                    elif status == "Charging":
                        status_str = "Заряжается по USB"
                    else:
                        status_str = status
                        
                    data = {
                        "battery": cap,
                        "time_to_full": ttf_str,
                        "time_to_full_seconds": ttf,
                        "current_ma": cur,
                        "voltage_v": volt,
                        "health": "Отличное" if health == "Good" else health,
                        "status": status_str,
                        "protect_limit": "85% (Активна)",
                        "updated_at": time.strftime("%H:%M:%S")
                    }
                    tmp_file = TELEMETRY_JSON + ".tmp"
                    with open(tmp_file, "w", encoding="utf-8") as f:
                        json.dump(data, f, ensure_ascii=False, indent=2)
                    os.replace(tmp_file, TELEMETRY_JSON)
                    data_collected = True
        except Exception:
            pass

        if not data_collected:
            # Fallback to IP Webcam status.json if ADB is offline
            try:
                req = urllib.request.Request("http://192.168.0.106:8080/status.json")
                with urllib.request.urlopen(req, timeout=2) as r:
                    ipw = json.loads(r.read().decode())
                    dev_info = ipw.get("deviceInfo", {})
                    cap = int(dev_info.get("batteryPercent", 8))
                    volt = round(float(dev_info.get("batteryVoltage", 3.7)), 2)
                    charging = dev_info.get("batteryCharging", "ac")
                    data = {
                        "battery": cap,
                        "time_to_full": "Идёт зарядка от розетки" if charging != "none" else "Работа от АКБ",
                        "time_to_full_seconds": 0,
                        "current_ma": 1500 if charging != "none" else 0,
                        "voltage_v": volt,
                        "health": "Отличное",
                        "status": "Заряжается от розетки" if charging == "ac" else "Заряжается",
                        "protect_limit": "85% (Активна)",
                        "updated_at": time.strftime("%H:%M:%S")
                    }
                    tmp_file = TELEMETRY_JSON + ".tmp"
                    with open(tmp_file, "w", encoding="utf-8") as f:
                        json.dump(data, f, ensure_ascii=False, indent=2)
                    os.replace(tmp_file, TELEMETRY_JSON)
            except Exception:
                pass

        time.sleep(10)

def cleaner_worker():
    """Hourly retention cleanup thread."""
    while True:
        try:
            retention_cleaner()
        except Exception as e:
            print(f"[Cleaner] Exception: {e}")
        time.sleep(3600)

def main():
    os.makedirs(RECORDINGS_DIR, exist_ok=True)
    os.makedirs(EVENTS_DIR, exist_ok=True)
    
    print("==========================================")
    print(" CCTV Manager for Samsung M12 & Vision AI")
    print(f" Storage Path: {RECORDINGS_DIR}")
    print(f" Retention: {RETENTION_DAYS} Days (Auto-cleanup)")
    print("==========================================")
    
    calculate_storage()
    
    t_clean = threading.Thread(target=cleaner_worker, daemon=True)
    t_clean.start()
    
    t_ai = threading.Thread(target=ai_watcher_worker, daemon=True)
    t_ai.start()
    
    t_telem = threading.Thread(target=telemetry_worker, daemon=True)
    t_telem.start()
    
    recorder_worker()

if __name__ == "__main__":
    main()
