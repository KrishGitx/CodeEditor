import importlib.metadata
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import zipfile
from urllib.parse import urlparse


def _parse_version(ver_str: str):
    ver_str = str(ver_str or "0.0.0").strip().lstrip("vV")
    try:
        from packaging.version import Version
        return Version(ver_str)
    except Exception:
        parts = [int(x) for x in re.findall(r"\d+", ver_str)]
        return tuple(parts or [0])


def _is_newer(candidate: str, current: str) -> bool:
    if not candidate:
        return False
    if not current:
        return True
    try:
        return _parse_version(candidate) > _parse_version(current)
    except Exception:
        return candidate != current


def get_installed_package_version(pkg_name: str) -> str:
    try:
        return importlib.metadata.version(pkg_name)
    except importlib.metadata.PackageNotFoundError:
        return ""
    except Exception:
        return ""


def _fetch_json(url: str, timeout: int = 8):
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": "POD-Studio-YTMusic-Updater/1.0",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", errors="replace"))


def _fetch_pypi_latest_version(pkg_name: str, timeout: int = 8) -> str:
    data = _fetch_json(f"https://pypi.org/pypi/{pkg_name}/json", timeout=timeout)
    info = data.get("info") if isinstance(data, dict) else None
    if not isinstance(info, dict):
        return ""
    ver = str(info.get("version") or "").strip()
    if ver and not info.get("yanked", False):
        return ver
    # Fallback: pick highest non-yanked release if info.version is yanked
    releases = data.get("releases") if isinstance(data, dict) else {}
    best = ""
    if isinstance(releases, dict):
        for rver, files in releases.items():
            if not isinstance(files, list) or not files:
                continue
            if all(f.get("yanked", False) for f in files if isinstance(f, dict)):
                continue
            if _is_newer(rver, best):
                best = rver
    return best


def _safe_extract_zip(zip_path: str, dest_dir: str):
    dest_real = os.path.realpath(dest_dir)
    with zipfile.ZipFile(zip_path, "r") as zf:
        for member in zf.infolist():
            name = member.filename
            if name.startswith("/") or name.startswith("\\") or re.match(r"^[A-Za-z]:", name):
                raise ValueError(f"Unsafe archive path: {name}")
            target = os.path.realpath(os.path.join(dest_real, name))
            if target != dest_real and not target.startswith(dest_real + os.sep):
                raise ValueError(f"Archive path escapes target dir: {name}")
        zf.extractall(dest_real)


def _find_extension_root(extracted_dir: str) -> str:
    direct = os.path.join(extracted_dir, "extension.json")
    if os.path.isfile(direct):
        return extracted_dir
    entries = [
        os.path.join(extracted_dir, e)
        for e in os.listdir(extracted_dir)
        if os.path.isdir(os.path.join(extracted_dir, e))
    ]
    if len(entries) == 1 and os.path.isfile(os.path.join(entries[0], "extension.json")):
        return entries[0]
    return ""


class YTMusicUpdater:
    """Auto-updates yt-dlp[default], ytmusicapi, and optional remote pod.yt_music extension packages."""

    STATE_FILE = os.path.join(os.path.expanduser("~"), ".pod", "yt_music_update_state.json")
    DEFAULT_INTERVAL_HOURS = 24.0
    ERROR_CHECK_COOLDOWN_SEC = 6 * 3600.0
    PACKAGES = [
        ("yt-dlp", "yt-dlp[default]"),
        ("ytmusicapi", "ytmusicapi"),
    ]

    def __init__(
        self,
        extension_id: str,
        extension_version: str,
        user_extensions_dir: str,
        get_setting=None,
        on_status=None,
        on_notify=None,
        on_packages_updated=None,
        on_extension_updated=None,
    ):
        self.extension_id = extension_id
        self.extension_version = extension_version
        self.user_extensions_dir = user_extensions_dir
        self._get_setting = get_setting or (lambda k, d=None: d)
        self._on_status = on_status or (lambda msg, busy, versions: None)
        self._on_notify = on_notify or (lambda title, msg, level="info": None)
        self._on_packages_updated = on_packages_updated or (lambda updated_pkgs: None)
        self._on_extension_updated = on_extension_updated or (lambda new_ver: None)

        self._lock = threading.Lock()
        self._proc_lock = threading.Lock()
        self._pip_proc = None
        self._updating = False
        self._stopped = False
        self._startup_timer = None
        self._state = self._load_state()

    def _load_state(self) -> dict:
        if os.path.isfile(self.STATE_FILE):
            try:
                with open(self.STATE_FILE, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    if isinstance(data, dict):
                        return data
            except Exception as e:
                print("[YTMusicUpdater] Notice loading state:", e)
        return {}

    def _save_state(self):
        try:
            os.makedirs(os.path.dirname(self.STATE_FILE), exist_ok=True)
            tmp = self.STATE_FILE + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self._state, f, indent=2)
            os.replace(tmp, self.STATE_FILE)
        except Exception as e:
            print("[YTMusicUpdater] Notice saving state:", e)

    def get_versions_summary(self) -> str:
        yt_dlp_v = get_installed_package_version("yt-dlp") or "missing"
        ytm_v = get_installed_package_version("ytmusicapi") or "missing"
        return f"ext {self.extension_version} · yt-dlp {yt_dlp_v} · ytmusicapi {ytm_v}"

    def emit_current_status(self, message: str = "", busy: bool = False):
        status = message or self._state.get("last_status") or "Up to date"
        self._on_status(status, busy, self.get_versions_summary())

    def schedule_startup_check(self, delay_sec: float = 20.0):
        self.cancel_startup_timer()
        if self._stopped or not bool(self._get_setting("auto_update", True)):
            return
        timer = threading.Timer(delay_sec, self._on_startup_timer)
        timer.daemon = True
        self._startup_timer = timer
        timer.start()

    def cancel_startup_timer(self):
        t = self._startup_timer
        self._startup_timer = None
        if t is not None:
            try:
                t.cancel()
            except Exception:
                pass

    def _on_startup_timer(self):
        self._startup_timer = None
        if self._stopped:
            return
        if bool(self._get_setting("auto_update", True)):
            self.check_for_updates(reason="startup", force=False)

    def stop(self):
        self._stopped = True
        self.cancel_startup_timer()
        with self._proc_lock:
            proc = self._pip_proc
            self._pip_proc = None
        if proc is not None:
            try:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=0.5)
            except Exception:
                pass

    def _should_check(self, reason: str, force: bool) -> bool:
        if force:
            return True
        now = time.time()
        if reason == "error":
            if not bool(self._get_setting("auto_update_on_error", True)):
                return False
            last_err = float(self._state.get("last_error_check_ts") or 0.0)
            return (now - last_err) >= self.ERROR_CHECK_COOLDOWN_SEC
        if not bool(self._get_setting("auto_update", True)):
            return False
        try:
            hours = float(self._get_setting("update_interval_hours", self.DEFAULT_INTERVAL_HOURS))
        except Exception:
            hours = self.DEFAULT_INTERVAL_HOURS
        hours = max(1.0, min(168.0, hours))
        last_check = float(self._state.get("last_check_ts") or 0.0)
        return (now - last_check) >= (hours * 3600.0)

    def check_for_updates(self, reason: str = "manual", force: bool = False) -> bool:
        if self._stopped:
            return False
        if not self._should_check(reason, force):
            return False
        with self._lock:
            if self._updating:
                return False
            self._updating = True

        threading.Thread(
            target=self._run_update_worker,
            args=(reason, force),
            daemon=True,
        ).start()
        return True

    def _run_pip_upgrade(self, pip_specs: list):
        if not pip_specs or self._stopped:
            return (False, "cancelled")
        creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0) if sys.platform == "win32" else 0
        cmd = [sys.executable, "-m", "pip", "install", "--upgrade", "--quiet", *pip_specs]
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            creationflags=creationflags,
        )
        with self._proc_lock:
            self._pip_proc = proc
        try:
            _, err = proc.communicate(timeout=180)
            if self._stopped:
                return (False, "cancelled")
            if proc.returncode == 0:
                return (True, "")
            return (False, (err or "").strip()[-240:])
        except subprocess.TimeoutExpired:
            try:
                proc.kill()
            except Exception:
                pass
            return (False, "pip upgrade timed out")
        finally:
            with self._proc_lock:
                if self._pip_proc is proc:
                    self._pip_proc = None

    def _check_remote_extension_update(self):
        manifest_url = str(self._get_setting("extension_update_url", "") or "").strip()
        if not manifest_url:
            return (False, "")
        parsed = urlparse(manifest_url)
        if parsed.scheme.lower() != "https":
            return (False, "Remote extension update URL must use HTTPS.")

        manifest = _fetch_json(manifest_url, timeout=10)
        if not isinstance(manifest, dict):
            return (False, "Invalid remote update manifest.")
        remote_ver = str(manifest.get("version") or "").strip()
        download_url = str(manifest.get("download_url") or "").strip()
        if not remote_ver or not _is_newer(remote_ver, self.extension_version):
            return (False, "")
        if not download_url or urlparse(download_url).scheme.lower() != "https":
            return (False, "Remote download_url must use HTTPS.")

        self._on_status(f"Updating YT Music extension to {remote_ver}...", True, self.get_versions_summary())
        tmp_dir = tempfile.mkdtemp(prefix="pod_yt_music_upd_")
        try:
            zip_path = os.path.join(tmp_dir, "yt_music_update.zip")
            req = urllib.request.Request(download_url, headers={"User-Agent": "POD-Studio-YTMusic-Updater/1.0"})
            with urllib.request.urlopen(req, timeout=30) as resp, open(zip_path, "wb") as out_f:
                shutil.copyfileobj(resp, out_f)
            if self._stopped:
                return (False, "")

            extract_dir = os.path.join(tmp_dir, "extracted")
            os.makedirs(extract_dir, exist_ok=True)
            _safe_extract_zip(zip_path, extract_dir)
            ext_root = _find_extension_root(extract_dir)
            if not ext_root:
                return (False, "Remote package is missing extension.json.")

            with open(os.path.join(ext_root, "extension.json"), "r", encoding="utf-8") as f:
                pkg_manifest = json.load(f)
            if pkg_manifest.get("id") != self.extension_id:
                return (False, f"Remote package id mismatch ({pkg_manifest.get('id')}).")
            main_entry = pkg_manifest.get("main", "main.py")
            if not os.path.isfile(os.path.join(ext_root, main_entry)):
                return (False, f"Remote package missing entry '{main_entry}'.")

            os.makedirs(self.user_extensions_dir, exist_ok=True)
            dest_dir = os.path.join(self.user_extensions_dir, "yt_music")
            staging_dir = dest_dir + ".staging"
            backup_dir = dest_dir + ".bak"
            for p in (staging_dir, backup_dir):
                if os.path.exists(p):
                    shutil.rmtree(p, ignore_errors=True)
            shutil.copytree(ext_root, staging_dir)
            if os.path.exists(dest_dir):
                os.replace(dest_dir, backup_dir)
            try:
                os.replace(staging_dir, dest_dir)
            except Exception:
                if os.path.exists(backup_dir) and not os.path.exists(dest_dir):
                    os.replace(backup_dir, dest_dir)
                raise
            if os.path.exists(backup_dir):
                shutil.rmtree(backup_dir, ignore_errors=True)
            self.extension_version = remote_ver
            return (True, remote_ver)
        finally:
            shutil.rmtree(tmp_dir, ignore_errors=True)

    def _run_update_worker(self, reason: str, force: bool):
        try:
            now = time.time()
            self._state["last_check_ts"] = now
            if reason == "error":
                self._state["last_error_check_ts"] = now
            self._on_status("Checking YT Music updates...", True, self.get_versions_summary())

            to_upgrade = []
            upgraded_labels = []
            latest_map = {}

            for pkg_name, pip_spec in self.PACKAGES:
                if self._stopped:
                    return
                installed = get_installed_package_version(pkg_name)
                try:
                    latest = _fetch_pypi_latest_version(pkg_name, timeout=8)
                except Exception as ex:
                    print(f"[YTMusicUpdater] PyPI check failed for {pkg_name}:", ex)
                    continue
                if latest:
                    latest_map[pkg_name] = latest
                if not installed or _is_newer(latest, installed):
                    to_upgrade.append((pkg_name, pip_spec, installed or "none", latest))

            updated_pkgs = []
            if to_upgrade and not self._stopped:
                specs = [entry[1] for entry in to_upgrade]
                names = ", ".join(f"{e[0]} {e[2]}→{e[3]}" for e in to_upgrade)
                self._on_status(f"Updating {names}...", True, self.get_versions_summary())
                print(f"[YTMusicUpdater] Upgrading: {names}")
                ok, err = self._run_pip_upgrade(specs)
                if ok:
                    updated_pkgs = [entry[0] for entry in to_upgrade]
                    upgraded_labels = [f"{e[0]} {e[2]}→{get_installed_package_version(e[0]) or e[3]}" for e in to_upgrade]
                    self._on_packages_updated(updated_pkgs)
                elif err != "cancelled":
                    msg = f"Update failed: {err}" if err else "Update failed."
                    self._state["last_status"] = msg
                    self._save_state()
                    self._on_status(msg, False, self.get_versions_summary())
                    if force:
                        self._on_notify("YT Music Update", msg, "warning")
                    return

            # Optional remote extension package self-update
            ext_updated = False
            ext_info = ""
            if not self._stopped:
                try:
                    ext_updated, ext_info = self._check_remote_extension_update()
                except Exception as ex:
                    print("[YTMusicUpdater] Remote extension check failed:", ex)
                    if force:
                        self._on_notify("YT Music Update", f"Extension update check failed: {ex}", "warning")

            self._state["installed_versions"] = {
                "yt-dlp": get_installed_package_version("yt-dlp"),
                "ytmusicapi": get_installed_package_version("ytmusicapi"),
                "extension": self.extension_version,
            }
            if latest_map:
                self._state["latest_versions"] = latest_map

            if ext_updated or upgraded_labels:
                parts = list(upgraded_labels)
                if ext_updated:
                    parts.append(f"extension→{ext_info}")
                summary = "Updated " + ", ".join(parts)
                self._state["last_status"] = summary
                self._save_state()
                self._on_status(summary, False, self.get_versions_summary())
                self._on_notify("YT Music Updated", summary + (" (reloading extension)" if ext_updated else ""), "info")
                if ext_updated:
                    self._on_extension_updated(ext_info)
            else:
                if ext_info:
                    summary = ext_info
                else:
                    summary = "Up to date"
                self._state["last_status"] = summary
                self._save_state()
                self._on_status(summary, False, self.get_versions_summary())
                if force and not ext_info:
                    self._on_notify("YT Music Update", f"Everything is up to date ({self.get_versions_summary()}).", "info")
        except Exception as e:
            print("[YTMusicUpdater] Worker error:", e)
            msg = f"Update check error: {e}"
            self._state["last_status"] = msg
            self._save_state()
            self._on_status(msg, False, self.get_versions_summary())
        finally:
            with self._lock:
                self._updating = False
