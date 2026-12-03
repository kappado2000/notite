"""Instalează legătura „Notițe – completare în programe” pentru Chrome și Edge.

Caută extensia Notițe în profilurile browserelor (după nume), scrie în
%LOCALAPPDATA%\\Notite\\autotype manifestul legăturii și un lansator, apoi
le înregistrează în registrul utilizatorului (HKCU, fără drepturi de admin).
Rulează din nou dacă muți folderul sau reîncarci extensia pe alt PC.
"""

import glob
import json
import os
import sys
import winreg

NAME = "ro.kappado.notite"
HERE = os.path.dirname(os.path.abspath(__file__))
DEST = os.path.join(os.environ["LOCALAPPDATA"], "Notite", "autotype")
BROWSERS = {
    "Chrome": (os.path.join(os.environ["LOCALAPPDATA"], "Google", "Chrome", "User Data"),
               r"Software\Google\Chrome\NativeMessagingHosts"),
    "Edge": (os.path.join(os.environ["LOCALAPPDATA"], "Microsoft", "Edge", "User Data"),
             r"Software\Microsoft\Edge\NativeMessagingHosts"),
}


def find_ids(user_data):
    ids = set()
    for pref in glob.glob(os.path.join(user_data, "*", "*Preferences")):
        try:
            with open(pref, encoding="utf-8") as f:
                data = json.load(f)
        except (OSError, ValueError):
            continue
        settings = data.get("extensions", {}).get("settings", {})
        for ext_id, s in settings.items():
            name = (s.get("manifest") or {}).get("name", "")
            path = s.get("path", "")
            if "Notițe" in name or path.replace("\\", "/").rstrip("/").endswith("Notite/extension"):
                ids.add(ext_id)
    return ids


def main():
    os.makedirs(DEST, exist_ok=True)
    py = sys.executable.replace("pythonw.exe", "python.exe")
    script = os.path.join(HERE, "notite_autotype.py")
    bat = os.path.join(DEST, "notite_autotype.bat")
    with open(bat, "w", encoding="utf-8") as f:
        f.write(f'@echo off\r\n"{py}" -u "{script}" %*\r\n')
    all_ids = set()
    found = {}
    for browser, (data_dir, _) in BROWSERS.items():
        ids = find_ids(data_dir) if os.path.isdir(data_dir) else set()
        found[browser] = ids
        all_ids |= ids
    if not all_ids:
        print("Nu am găsit extensia Notițe în Chrome sau Edge. Încarc-o întâi, apoi rulează din nou.")
        return 1
    manifest = os.path.join(DEST, f"{NAME}.json")
    with open(manifest, "w", encoding="utf-8") as f:
        json.dump({
            "name": NAME,
            "description": "Notițe – completare în programele Windows",
            "path": bat,
            "type": "stdio",
            "allowed_origins": [f"chrome-extension://{i}/" for i in sorted(all_ids)],
        }, f, indent=2)
    for browser, (_, key) in BROWSERS.items():
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, f"{key}\\{NAME}") as k:
            winreg.SetValueEx(k, "", 0, winreg.REG_SZ, manifest)
        print(f"{browser}: înregistrat ({len(found[browser])} extensie/extensii Notițe găsite)")
    print("Gata. Reîncarcă extensia Notițe (↻) ca să pornească legătura.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
