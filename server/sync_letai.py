#!/usr/bin/env python3
import os
import re
import sqlite3
import subprocess
import time
import urllib.request

DEFAULT_PHONE_IPS = ['192.168.0.106:5555']
CONFIG_PATH = '/root/homeassistant/config/configuration.yaml'
GO2RTC_PATH = '/root/homeassistant/config/go2rtc.yaml'
RECORDER_PATH = '/usr/local/bin/cctv_ai_recorder.py'
TMP_DB = '/tmp/intercom_current.db'


def check_url_alive(url):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}, method="HEAD")
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status == 200
    except Exception:
        return False


def get_current_configured_streams():
    try:
        with open(CONFIG_PATH, 'r', encoding='utf-8') as f:
            cfg = f.read()
        m4 = re.search(r'-\s*platform:\s*ffmpeg\s*name:\s*"Домофон Подъезд 4"\s*input:\s*"([^"]+)"', cfg)
        m2 = re.search(r'-\s*platform:\s*ffmpeg\s*name:\s*"Домофон Подъезд 2"\s*input:\s*"([^"]+)"', cfg)
        return (m4.group(1) if m4 else None, m2.group(1) if m2 else None)
    except Exception:
        return None, None


def find_intercom_phone():
    # Ensure default phone IP is connected
    for ip in DEFAULT_PHONE_IPS:
        subprocess.run(['adb', 'connect', ip], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=4)

    res = subprocess.run(['adb', 'devices'], capture_output=True, text=True, timeout=4)
    candidates = []
    for line in res.stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == 'device':
            candidates.append(parts[0])

    # Prioritize 192.168.0.106:5555, ignore TV 192.168.0.109:5555
    ordered = [d for d in candidates if d in DEFAULT_PHONE_IPS] + [
        d for d in candidates if d not in DEFAULT_PHONE_IPS and not d.startswith('192.168.0.109')
    ]
    for dev in ordered:
        chk = subprocess.run(
            ['adb', '-s', dev, 'shell', 'pm list packages ru.tattelecom.intercom'],
            capture_output=True, text=True, timeout=4
        )
        if 'ru.tattelecom.intercom' in chk.stdout:
            return dev
    return None


def main():
    current_s4, current_s2 = get_current_configured_streams()
    force_refresh = os.environ.get("FORCE_REFRESH", "0") == "1"

    # Also check whether recorder has stale URLs even if HA is fresh
    recorder_stale = False
    if current_s4 and os.path.exists(RECORDER_PATH):
        try:
            with open(RECORDER_PATH, 'r', encoding='utf-8') as rf:
                rc = rf.read()
            if current_s4 not in rc or (current_s2 and current_s2 not in rc):
                recorder_stale = True
        except Exception:
            pass

    if not force_refresh and not recorder_stale and current_s4 and current_s2:
        if check_url_alive(current_s4) and check_url_alive(current_s2):
            print("Both intercom streams are alive and returning HTTP 200. No refresh needed.")
            return

    print("Intercom token expired, stale, or stream returned error! Refreshing tokens from phone...")
    phone_dev = find_intercom_phone()
    if not phone_dev:
        print("ERROR: Could not find ADB phone with ru.tattelecom.intercom!")
        raise SystemExit(1)

    print(f"Using ADB phone: {phone_dev}")
    subprocess.run(['adb', '-s', phone_dev, 'shell', 'input keyevent 224'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=4)
    time.sleep(0.5)

    # Launch Letai App on phone to refresh tokens
    subprocess.run(
        ['adb', '-s', phone_dev, 'shell', 'su -c "am force-stop ru.tattelecom.intercom"'],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5
    )
    time.sleep(1)
    subprocess.run(
        ['adb', '-s', phone_dev, 'shell', 'monkey -p ru.tattelecom.intercom -c android.intent.category.LAUNCHER 1'],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5
    )
    time.sleep(6)

    # Pull SQLite DB + WAL + SHM so SQLite replays WAL cleanly
    for suffix in ['', '-wal', '-shm']:
        remote = f'/data/data/ru.tattelecom.intercom/databases/intercom_app.db{suffix}'
        local = f'{TMP_DB}{suffix}'
        with open(local, 'wb') as out_f:
            subprocess.run(
                ['adb', '-s', phone_dev, 'shell', f'su -c "cat {remote} 2>/dev/null"'],
                stdout=out_f, stderr=subprocess.DEVNULL, timeout=8
            )

    # Keep IP Webcam running after monkey stole foreground
    subprocess.run(
        ['adb', '-s', phone_dev, 'shell', 'su -c "am start -n com.pas.webcam/.Rolling"'],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5
    )

    try:
        conn = sqlite3.connect(TMP_DB)
        c = conn.cursor()
        c.execute('SELECT gateId, name, streamUrl FROM gates')
        gates = c.fetchall()
        conn.close()
    except Exception as e:
        print(f'Failed to read DB: {e}')
        raise SystemExit(1)

    streams = {}
    for gid, name, url in gates:
        if '4' in str(name) or gid == 2695:
            streams['gate4'] = url.replace('/mpegts?', '/index.m3u8?')
        elif '2' in str(name) or gid == 6197:
            streams['gate2'] = url.replace('/mpegts?', '/index.m3u8?')

    if not streams.get('gate4') or not streams.get('gate2'):
        print('Could not find both gates in DB')
        raise SystemExit(1)

    print('Fetched new streams:')
    print('Gate 4:', streams['gate4'][:75] + '...')
    print('Gate 2:', streams['gate2'][:75] + '...')

    # Update HTML files for TV streaming
    for hfile, gkey in [
        ('/root/homeassistant/config/www/tv_domofon4.html', 'gate4'),
        ('/root/homeassistant/config/www/tv_domofon2.html', 'gate2')
    ]:
        try:
            if os.path.exists(hfile):
                with open(hfile, 'r', encoding='utf-8') as hf:
                    hcontent = hf.read()
                hcontent = re.sub(r"const streamUrl = '[^']+';", f"const streamUrl = '{streams[gkey]}';", hcontent)
                with open(hfile, 'w', encoding='utf-8') as hf:
                    hf.write(hcontent)
        except Exception as e:
            print(f'Error updating {hfile}: {e}')

    # Update go2rtc.yaml if present
    if os.path.exists(GO2RTC_PATH):
        try:
            with open(GO2RTC_PATH, 'r', encoding='utf-8') as gf:
                gcontent = gf.read()
            new_g = re.sub(r'https://streamer108\.tattelecom\.ru/intercom_2490/index\.m3u8\?token=[^"#\s]+', streams['gate4'], gcontent)
            new_g = re.sub(r'https://streamer137\.tattelecom\.ru/intercom_6151/index\.m3u8\?token=[^"#\s]+', streams['gate2'], new_g)
            if new_g != gcontent:
                with open(GO2RTC_PATH, 'w', encoding='utf-8') as gf:
                    gf.write(new_g)
        except Exception as e:
            print(f'Error updating go2rtc.yaml: {e}')

    # Update cctv_ai_recorder.py and restart service if changed
    if os.path.exists(RECORDER_PATH):
        try:
            with open(RECORDER_PATH, 'r', encoding='utf-8') as rf:
                rcontent = rf.read()
            new_r = re.sub(r'https://streamer108\.tattelecom\.ru/intercom_2490/index\.m3u8\?token=[^"\s]+', streams['gate4'], rcontent)
            new_r = re.sub(r'https://streamer137\.tattelecom\.ru/intercom_6151/index\.m3u8\?token=[^"\s]+', streams['gate2'], new_r)
            if new_r != rcontent:
                with open(RECORDER_PATH, 'w', encoding='utf-8') as rf:
                    rf.write(new_r)
                subprocess.run(['systemctl', 'restart', 'cctv_ai_recorder.service'], timeout=10)
                print('Updated cctv_ai_recorder.py and restarted service.')
        except Exception as e:
            print(f'Error updating cctv_ai_recorder.py: {e}')

    # Update Home Assistant configuration.yaml
    with open(CONFIG_PATH, 'r', encoding='utf-8') as f:
        config = f.read()

    p4 = r'(\s*-\s*platform:\s*ffmpeg\s*name:\s*"Домофон Подъезд 4"\s*input:\s*")[^"]+(")'
    p2 = r'(\s*-\s*platform:\s*ffmpeg\s*name:\s*"Домофон Подъезд 2"\s*input:\s*")[^"]+(")'

    new_config = re.sub(p4, r'\g<1>' + streams['gate4'] + r'\g<2>', config)
    new_config = re.sub(p2, r'\g<1>' + streams['gate2'] + r'\g<2>', new_config)

    if new_config != config:
        with open(CONFIG_PATH, 'w', encoding='utf-8') as f:
            f.write(new_config)
        print('Configuration updated! Restarting Home Assistant container...')
        subprocess.run(['docker', 'restart', 'homeassistant'], timeout=30)
        print('Done!')
    else:
        print('Streams are already up-to-date in configuration.yaml')


if __name__ == '__main__':
    main()
