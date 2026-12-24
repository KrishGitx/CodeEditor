from ytmusicapi import YTMusic
import collections
import subprocess
import sys
import os
import json
import tempfile
import threading
import queue
import time
import re
import random
import shutil
from urllib.parse import urlparse, parse_qs

from PySide6.QtCore import (
    QObject,
    Slot,
    Signal,
    Property,
    QIODevice,
    QByteArray,
    Qt,
    QThread,
)

from PySide6.QtMultimedia import (
    QAudio,
    QAudioSink,
    QAudioFormat
)


class AudioBuffer(QIODevice):
    _feedReady = Signal()

    def __init__(self):
        super().__init__()
        self.buffer = bytearray()
        self.lock = threading.Lock()
        self._feedReady.connect(self._emit_ready_read, Qt.QueuedConnection)

    @Slot()
    def _emit_ready_read(self):
        self.readyRead.emit()

    def start(self):
        self.open(QIODevice.ReadOnly)

    def feed(self, data):
        with self.lock:
            self.buffer.extend(data)
        if QThread.currentThread() == self.thread():
            self.readyRead.emit()
        else:
            self._feedReady.emit()

    def readData(self, maxlen):
        with self.lock:
            if not self.buffer:
                return b""
            data = self.buffer[:maxlen]
            del self.buffer[:maxlen]
            if len(self.buffer) == 0:
                self.buffer = bytearray()
            return bytes(data)

    def clear(self):
        with self.lock:
            self.buffer = bytearray()

    def writeData(self, data):
        return -1

    def bytesAvailable(self):
        with self.lock:
            return len(self.buffer) + super().bytesAvailable()


class MusicPlayer(QObject):
    # Core existing signal compatibility
    searchResults = Signal(list)

    # UI status and state signals
    playbackStateChanged = Signal(str)  # "playing", "paused", "stopped"
    currentSongChanged = Signal(str, str, str, int)  # title, artist, videoId, durationSec
    positionChanged = Signal(int)  # elapsed seconds from QAudioSink
    volumeChanged = Signal(float)
    songFinished = Signal(str)  # videoId
    coverUrlChanged = Signal(str)
    likedSongsChanged = Signal(list)
    recommendationsReady = Signal(list)
    playlistsChanged = Signal(list)
    playlistImportStarted = Signal(str)
    playlistImportCompleted = Signal(bool, str, dict)
    similarSongReady = Signal(dict)
    audioStalledChanged = Signal(bool)
    playbackError = Signal(str)
    playbackNotice = Signal(str, str)
    streamSourceChanged = Signal(str)
    updateStatusChanged = Signal(str, bool, str)
    _req_start_sink = Signal()
    _req_emit_metadata = Signal(str, str, str, int, str)
    _req_emit_update_status = Signal(str, bool, str)

    def __init__(self):
        super().__init__()
        self._yt_lock = threading.RLock()
        self._cache_lock = threading.Lock()
        self._shutting_down = False
        self.yt = None

        self._volume = 0.8
        self._playback_state = "stopped"
        self._current_title = "No Track Selected"
        self._current_artist = "Ready to Play"
        self._current_video = None
        self._current_duration = 210
        self._current_cover_url = ""
        self._position_sec = 0

        self._audio_sink = None
        self._audio_device = None
        self._sink_state_cb = None
        self._proc_lock = threading.Lock()
        self._download_process = None
        self._yt_pipe_proc = None
        self._extract_proc = None
        self._stream_thread = None
        self._stream_finished_buffering = False
        self._audio_stalled = False
        self._stream_gen = 0
        self._play_started_at = 0.0
        self._paused_at = 0.0
        self._resumed_after_long_pause = False
        self._song_finished_emitted = False
        self._song_cache = collections.OrderedDict()
        self._stream_url_cache = collections.OrderedDict()
        self._last_working_client = None
        self._failed_cookie_browsers = {}
        self._js_runtime_arg = self._detect_js_runtime_arg()
        self._last_error = ""
        self._active_stream_expire = 0.0
        self._updater = None
        self._cookies_file_getter = None
        self._soundcloud_fallback_getter = None
        self._notifier = None
        self._stream_source = ""
        self._update_status = "Up to date"
        self._update_busy = False
        self._engine_versions = ""
        self._req_start_sink.connect(self._do_start_sink)
        self._req_emit_metadata.connect(self._do_emit_metadata)
        self._req_emit_update_status.connect(self._do_emit_update_status, Qt.QueuedConnection)

        # Liked Songs Storage (~/.pod/liked_songs.json)
        self._liked_file = os.path.join(os.path.expanduser("~"), ".pod", "liked_songs.json")
        os.makedirs(os.path.dirname(self._liked_file), exist_ok=True)
        self._liked_ids = set()
        self._liked_songs = self._load_liked_songs()
        self._liked_ids = {s.get("videoId") for s in self._liked_songs if isinstance(s, dict) and s.get("videoId")}

        # Playlists Storage (~/.pod/playlists.json)
        self._playlists_file = os.path.join(os.path.expanduser("~"), ".pod", "playlists.json")
        self._playlists = self._load_playlists()

        # Similar Songs Recommendation Cache & Queue (bounded history: MEM-003)
        self._similar_queue = []
        self._similar_history = set()
        self._similar_history_order = collections.deque()

    def _add_similar_history(self, vid: str):
        if not vid or vid in self._similar_history:
            return
        self._similar_history.add(vid)
        self._similar_history_order.append(vid)
        while len(self._similar_history_order) > 250:
            old = self._similar_history_order.popleft()
            self._similar_history.discard(old)

    @staticmethod
    def _kill_proc(proc):
        if proc is None:
            return
        try:
            if proc.poll() is None:
                proc.kill()
                try:
                    proc.wait(timeout=0.5)
                except Exception:
                    pass
        except Exception:
            pass
        for s in (getattr(proc, "stdin", None), getattr(proc, "stdout", None), getattr(proc, "stderr", None)):
            if s is not None:
                try:
                    s.close()
                except Exception:
                    pass

    @staticmethod
    def _detect_js_runtime_arg():
        """Finds an available JS runtime for yt-dlp-ejs (deno, node, playwright node, bun, qjs)."""
        candidates = []
        deno_path = shutil.which("deno")
        if not deno_path:
            home_deno = os.path.join(
                os.path.expanduser("~"), ".deno", "bin", "deno.exe" if sys.platform == "win32" else "deno"
            )
            if os.path.isfile(home_deno):
                deno_path = home_deno
        if deno_path:
            candidates.append(("deno", deno_path))

        node_path = shutil.which("node")
        if not node_path and sys.platform == "win32":
            for pf in (os.environ.get("ProgramFiles", ""), os.environ.get("ProgramFiles(x86)", "")):
                p = os.path.join(pf, "nodejs", "node.exe")
                if pf and os.path.isfile(p):
                    node_path = p
                    break
        if not node_path:
            try:
                import playwright
                pw_node = os.path.join(
                    os.path.dirname(playwright.__file__),
                    "driver",
                    "node.exe" if sys.platform == "win32" else "node",
                )
                if os.path.isfile(pw_node):
                    node_path = pw_node
            except Exception:
                pass
        if node_path:
            candidates.append(("node", node_path))

        for rt in ("bun", "qjs"):
            p = shutil.which(rt)
            if p:
                candidates.append((rt, p))

        if candidates:
            name, path = candidates[0]
            return ["--js-runtimes", f"{name}:{path}"]
        return []

    def set_cookies_file_getter(self, fn):
        self._cookies_file_getter = fn

    def _find_cookies_file(self):
        if callable(self._cookies_file_getter):
            try:
                custom = str(self._cookies_file_getter() or "").strip()
                if custom and os.path.isfile(custom) and os.path.getsize(custom) > 0:
                    return custom
            except Exception:
                pass
        pod_dir = os.path.join(os.path.expanduser("~"), ".pod")
        for fname in ("youtube_cookies.txt", "cookies.txt"):
            fpath = os.path.join(pod_dir, fname)
            if os.path.isfile(fpath) and os.path.getsize(fpath) > 0:
                return fpath
        return ""

    def set_updater(self, updater):
        self._updater = updater

    def set_soundcloud_fallback_getter(self, fn):
        self._soundcloud_fallback_getter = fn

    def set_notifier(self, fn):
        self._notifier = fn

    def _soundcloud_enabled(self) -> bool:
        if callable(self._soundcloud_fallback_getter):
            try:
                return bool(self._soundcloud_fallback_getter())
            except Exception:
                return True
        return True

    def _set_stream_source(self, source: str):
        source = str(source or "")
        if self._stream_source != source:
            self._stream_source = source
            self.streamSourceChanged.emit(source)

    def _notify_user(self, title: str, message: str, level: str = "info"):
        self.playbackNotice.emit(title, message)
        if callable(self._notifier):
            try:
                self._notifier(title, message, level)
            except Exception:
                pass
        print(f"[MusicPlayer] {title}: {message}")

    def clear_stream_cache(self):
        with self._cache_lock:
            self._stream_url_cache.clear()
        self._last_working_client = None

    @Slot()
    def reload_ytmusicapi(self):
        with self._yt_lock:
            self.yt = None
            try:
                import importlib
                import ytmusicapi
                importlib.reload(ytmusicapi)
                globals()["YTMusic"] = ytmusicapi.YTMusic
                print("[MusicPlayer] Reloaded ytmusicapi after update.")
            except Exception as e:
                print("[MusicPlayer] Notice reloading ytmusicapi:", e)

    @Slot()
    def check_for_updates(self):
        if self._updater is not None:
            started = self._updater.check_for_updates(reason="manual", force=True)
            if not started and self._update_busy:
                return
        else:
            self._set_update_status("YT Music updater unavailable.", False, self._engine_versions)

    def _set_update_status(self, message: str, busy: bool, versions: str):
        if QThread.currentThread() == self.thread():
            self._do_emit_update_status(str(message or ""), bool(busy), str(versions or ""))
        else:
            self._req_emit_update_status.emit(str(message or ""), bool(busy), str(versions or ""))

    @Slot(str, bool, str)
    def _do_emit_update_status(self, message: str, busy: bool, versions: str):
        self._update_status = message
        self._update_busy = busy
        if versions:
            self._engine_versions = versions
        self.updateStatusChanged.emit(self._update_status, self._update_busy, self._engine_versions)

    @staticmethod
    def _parse_url_expiry(stream_url: str) -> float:
        try:
            qs = parse_qs(urlparse(stream_url).query)
            exp = qs.get("expire", [""])[0]
            if exp and exp.isdigit():
                return float(exp)
        except Exception:
            pass
        return 0.0

    def _get_cached_stream_url(self, video_id: str, min_ttl: float = 90.0):
        if not video_id:
            return None
        with self._cache_lock:
            entry = self._stream_url_cache.get(video_id)
            if not entry:
                return None
            if entry["expire_at"] - time.time() < min_ttl:
                self._stream_url_cache.pop(video_id, None)
                return None
            self._stream_url_cache.move_to_end(video_id)
            return entry

    def _cache_stream_url(self, video_id: str, stream_url: str, client: str):
        if not video_id or not stream_url:
            return
        exp = self._parse_url_expiry(stream_url)
        if exp <= time.time():
            exp = time.time() + 1800.0
        with self._cache_lock:
            if video_id in self._stream_url_cache:
                self._stream_url_cache.move_to_end(video_id)
            elif len(self._stream_url_cache) >= 64:
                self._stream_url_cache.popitem(last=False)
            self._stream_url_cache[video_id] = {
                "url": stream_url,
                "expire_at": exp,
                "client": client,
            }

    def _invalidate_cached_stream_url(self, video_id: str):
        if not video_id:
            return
        with self._cache_lock:
            self._stream_url_cache.pop(video_id, None)

    @staticmethod
    def _classify_yt_error(stderr_text: str):
        low = (stderr_text or "").lower()
        err_lines = [ln.strip() for ln in (stderr_text or "").splitlines() if "error:" in ln.lower()]
        err_low = " ".join(err_lines).lower() if err_lines else low
        if any(k in err_low for k in ("private video", "video has been removed", "this video is unavailable", "does not exist", "account associated with this video has been terminated")):
            return ("unavailable", "This video is unavailable on YouTube.")
        if "processing this video" in err_low:
            return ("unavailable", "YouTube is still processing this video.")
        if any(k in err_low for k in ("sign in to confirm", "not a bot", "please sign in")):
            return ("bot_gate", "YouTube asked for sign-in verification. Add ~/.pod/youtube_cookies.txt or try again shortly.")
        if any(k in err_low for k in ("429", "too many requests")):
            return ("rate_limit", "YouTube rate-limited requests (HTTP 429). Wait a moment before retrying.")
        if any(k in err_low for k in ("failed to decrypt with dpapi", "app-bound")):
            return ("dpapi", "Browser cookies are encrypted by Windows App-Bound Encryption.")
        if "could not find" in err_low and "cookies" in err_low:
            return ("no_cookies_db", "Browser cookies database not found.")
        if "drm protected" in err_low:
            return ("drm", "This stream is DRM protected on this client.")
        if any(k in err_low for k in ("requested format is not available", "sabr", "po token")):
            return ("format", "Requested audio format unavailable on this client.")
        return ("other", err_lines[-1][:180] if err_lines else "")

    def _run_tracked_cmd(self, cmd, timeout=15, my_gen=None):
        if self._shutting_down or (my_gen is not None and self._stream_gen != my_gen):
            return None
        creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0) if sys.platform == "win32" else 0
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
            self._extract_proc = proc
        try:
            out, err = proc.communicate(timeout=timeout)
            if self._shutting_down or (my_gen is not None and self._stream_gen != my_gen):
                return None
            return (proc.returncode, out or "", err or "")
        except subprocess.TimeoutExpired:
            self._kill_proc(proc)
            return None
        finally:
            with self._proc_lock:
                if self._extract_proc is proc:
                    self._extract_proc = None

    def _get_yt(self):
        with self._yt_lock:
            if self.yt is None:
                self.yt = YTMusic()
            return self.yt

    def _cache_song(self, vid, item):
        if not vid or not item:
            return
        with self._cache_lock:
            if vid in self._song_cache:
                self._song_cache.move_to_end(vid)
            elif len(self._song_cache) >= 120:
                self._song_cache.popitem(last=False)
            self._song_cache[vid] = item

    def _load_liked_songs(self) -> list:
        if os.path.isfile(self._liked_file):
            try:
                with open(self._liked_file, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    if isinstance(data, list):
                        for s in data:
                            if isinstance(s, dict) and "videoId" in s:
                                self._cache_song(s["videoId"], s)
                        return data
            except Exception as e:
                print("[MusicPlayer] Notice loading liked songs:", e)
        return []

    def _save_liked_songs(self):
        try:
            with open(self._liked_file, "w", encoding="utf-8") as f:
                json.dump(self._liked_songs, f, indent=2)
        except Exception as e:
            print("[MusicPlayer] Notice saving liked songs:", e)

    def _load_playlists(self) -> list:
        if os.path.isfile(self._playlists_file):
            try:
                with open(self._playlists_file, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    if isinstance(data, list):
                        for pl in data:
                            if isinstance(pl, dict) and "tracks" in pl:
                                for s in pl.get("tracks", []):
                                    if isinstance(s, dict) and "videoId" in s:
                                        self._cache_song(s["videoId"], s)
                        return data
            except Exception as e:
                print("[MusicPlayer] Notice loading playlists:", e)
        return []

    def _save_playlists(self):
        try:
            with open(self._playlists_file, "w", encoding="utf-8") as f:
                json.dump(self._playlists, f, indent=2)
        except Exception as e:
            print("[MusicPlayer] Notice saving playlists:", e)

    @Property(str, notify=coverUrlChanged)
    def coverUrl(self):
        return self._current_cover_url

    @Property(str, notify=playbackStateChanged)
    def playbackState(self):
        return self._playback_state

    @Property(bool, notify=audioStalledChanged)
    def audioStalled(self):
        return self._audio_stalled

    @Property(str, notify=playbackError)
    def lastError(self):
        return self._last_error

    @Property(str, notify=streamSourceChanged)
    def streamSource(self):
        return self._stream_source

    @Property(str, notify=updateStatusChanged)
    def updateStatus(self):
        return self._update_status

    @Property(bool, notify=updateStatusChanged)
    def updateBusy(self):
        return self._update_busy

    @Property(str, notify=updateStatusChanged)
    def engineVersions(self):
        return self._engine_versions

    def _set_error(self, msg: str):
        msg = str(msg or "").strip()
        if self._last_error != msg:
            self._last_error = msg
            self.playbackError.emit(msg)

    def _set_stalled(self, val: bool):
        if self._audio_stalled != val:
            self._audio_stalled = val
            self.audioStalledChanged.emit(val)

    @Slot()
    def _do_start_sink(self):
        if self._audio_sink and self._audio_device and self._playback_state in ("playing", "loading"):
            state_name = getattr(self._audio_sink.state(), "name", str(self._audio_sink.state()))
            if state_name != "ActiveState":
                try:
                    self._audio_sink.start(self._audio_device)
                except Exception as e:
                    print("[MusicPlayer] Error starting sink:", e)

    @Property(str, notify=currentSongChanged)
    def currentTitle(self):
        return self._current_title

    @Property(str, notify=currentSongChanged)
    def currentArtist(self):
        return self._current_artist

    @Property(str, notify=currentSongChanged)
    def currentVideoId(self):
        return self._current_video or ""

    @Property(int, notify=currentSongChanged)
    def currentDuration(self):
        return self._current_duration

    @Property(int, notify=positionChanged)
    def currentPosition(self):
        return self.get_position_sec()

    @Slot(result=int)
    def get_position_sec(self) -> int:
        sink = self._audio_sink
        if sink is not None and self._playback_state in ("playing", "paused"):
            try:
                sec = int(max(0.0, sink.processedUSecs() / 1_000_000.0))
                if self._current_duration > 0:
                    sec = min(sec, self._current_duration)
                self._position_sec = sec
                return sec
            except Exception:
                pass
        return int(self._position_sec)

    @Slot(result=list)
    def get_liked_songs(self) -> list:
        return list(self._liked_songs)

    @Slot(str, result=bool)
    def is_liked(self, video_id: str) -> bool:
        if not video_id:
            return False
        return video_id in self._liked_ids

    @Slot(str, str, str, int, str, result=bool)
    def toggle_like(self, video_id: str, title: str = "", artist: str = "", duration: int = 0, cover_url: str = "") -> bool:
        if not video_id:
            return False

        existing_idx = next((i for i, s in enumerate(self._liked_songs) if s.get("videoId") == video_id), None)
        if existing_idx is not None:
            # Unlike
            self._liked_songs.pop(existing_idx)
            self._liked_ids.discard(video_id)
            self._save_liked_songs()
            self.likedSongsChanged.emit(self._liked_songs)
            return False
        else:
            # Like
            dur_sec = duration or 210
            dur_text = f"{dur_sec//60}:{dur_sec%60:02d}"
            item = {
                "videoId": video_id,
                "title": title or (self._current_title if self._current_video == video_id else "Track"),
                "artist": artist or (self._current_artist if self._current_video == video_id else "Artist"),
                "duration": dur_sec,
                "durationText": dur_text,
                "coverUrl": cover_url or "",
                "likedAt": time.time()
            }
            self._liked_songs.insert(0, item)
            self._liked_ids.add(video_id)
            self._cache_song(video_id, item)
            self._save_liked_songs()
            self.likedSongsChanged.emit(self._liked_songs)
            return True

    @Slot(str, result=bool)
    def remove_liked_song(self, video_id: str) -> bool:
        if not video_id:
            return False
        before_len = len(self._liked_songs)
        self._liked_songs = [s for s in self._liked_songs if s.get("videoId") != video_id]
        if len(self._liked_songs) != before_len:
            self._liked_ids.discard(video_id)
            self._save_liked_songs()
            self.likedSongsChanged.emit(self._liked_songs)
            return True
        return False

    # =========================================================================
    # PLAYLIST MANAGEMENT
    # =========================================================================
    @Slot(result=list)
    def get_playlists(self) -> list:
        result = []
        for p in self._playlists:
            tracks = p.get("tracks", [])
            cover = p.get("coverUrl", "")
            if not cover and tracks:
                cover = tracks[0].get("coverUrl", "")
            result.append({
                "id": str(p.get("id", "")),
                "name": str(p.get("name", "Untitled Playlist")),
                "description": str(p.get("description", "")),
                "trackCount": len(tracks),
                "coverUrl": str(cover),
                "createdAt": float(p.get("createdAt", 0))
            })
        return result

    @Slot(str, result=list)
    def get_playlist_tracks(self, playlist_id: str) -> list:
        for p in self._playlists:
            if p.get("id") == playlist_id:
                return list(p.get("tracks", []))
        return []

    @Slot(str, str, result=str)
    def create_playlist(self, name: str, description: str = "") -> str:
        pl_id = f"pl_{int(time.time())}_{len(self._playlists)}"
        pl_name = name.strip() or "New Playlist"
        playlist = {
            "id": pl_id,
            "name": pl_name,
            "description": description,
            "coverUrl": "",
            "createdAt": time.time(),
            "tracks": []
        }
        self._playlists.append(playlist)
        self._save_playlists()
        self.playlistsChanged.emit(self.get_playlists())
        return pl_id

    @Slot(str, result=bool)
    def delete_playlist(self, playlist_id: str) -> bool:
        before = len(self._playlists)
        self._playlists = [p for p in self._playlists if p.get("id") != playlist_id]
        if len(self._playlists) != before:
            self._save_playlists()
            self.playlistsChanged.emit(self.get_playlists())
            return True
        return False

    @Slot(str, str, str, str, int, str, result=bool)
    def add_track_to_playlist(self, playlist_id: str, video_id: str, title: str = "", artist: str = "", duration: int = 0, cover_url: str = "") -> bool:
        if not playlist_id or not video_id:
            return False
        for p in self._playlists:
            if p.get("id") == playlist_id:
                tracks = p.setdefault("tracks", [])
                if any(t.get("videoId") == video_id for t in tracks):
                    return False
                dur_sec = duration or 210
                dur_text = f"{dur_sec//60}:{dur_sec%60:02d}"
                item = {
                    "videoId": video_id,
                    "title": title or "Track",
                    "artist": artist or "Artist",
                    "duration": dur_sec,
                    "durationText": dur_text,
                    "coverUrl": cover_url or ""
                }
                tracks.append(item)
                self._cache_song(video_id, item)
                if not p.get("coverUrl") and cover_url:
                    p["coverUrl"] = cover_url
                self._save_playlists()
                self.playlistsChanged.emit(self.get_playlists())
                return True
        return False

    @Slot(str, str, result=bool)
    def remove_track_from_playlist(self, playlist_id: str, video_id: str) -> bool:
        for p in self._playlists:
            if p.get("id") == playlist_id:
                tracks = p.get("tracks", [])
                before = len(tracks)
                p["tracks"] = [t for t in tracks if t.get("videoId") != video_id]
                if len(p["tracks"]) != before:
                    self._save_playlists()
                    self.playlistsChanged.emit(self.get_playlists())
                    return True
        return False

    @Slot(str)
    def import_youtube_playlist(self, url_or_id: str):
        """Fetches and creates a new playlist from a YouTube / YouTube Music playlist URL or ID."""
        if not url_or_id or not url_or_id.strip():
            self.playlistImportCompleted.emit(False, "Please enter a valid YouTube playlist link.", {})
            return

        raw_target = url_or_id.strip()
        self.playlistImportStarted.emit(raw_target)

        def _worker():
            try:
                # Extract playlist ID from URL or bare ID
                m = re.search(r'[?&]list=([a-zA-Z0-9_-]+)', raw_target)
                if m:
                    pl_id = m.group(1)
                elif re.match(r'^[a-zA-Z0-9_-]{10,}$', raw_target):
                    pl_id = raw_target
                else:
                    self.playlistImportCompleted.emit(False, "Invalid YouTube playlist link format.", {})
                    return

                pl_name = "Imported YouTube Playlist"
                tracks = []
                cover_url = ""

                # Tier 1: ytmusicapi (super-fast direct API)
                try:
                    with self._yt_lock:
                        yt = self._get_yt()
                        data = yt.get_playlist(pl_id, limit=200)
                    if data and isinstance(data, dict):
                        pl_name = data.get("title") or pl_name
                        for t in data.get("tracks", []):
                            vid = t.get("videoId")
                            if not vid:
                                continue
                            title = t.get("title", "Track")
                            artists = t.get("artists", [])
                            artist = artists[0]["name"] if artists else (t.get("artist") or "Artist")
                            dur_sec = self._parse_duration(t.get("duration_seconds") or t.get("duration") or t.get("length"))
                            dur_text = f"{dur_sec//60}:{dur_sec%60:02d}"
                            thumbs = t.get("thumbnails", []) or t.get("thumbnail", [])
                            t_cover = thumbs[-1]["url"] if isinstance(thumbs, list) and thumbs else ""
                            item = {
                                "videoId": vid,
                                "title": title,
                                "artist": artist,
                                "duration": dur_sec,
                                "durationText": dur_text,
                                "coverUrl": t_cover
                            }
                            tracks.append(item)
                            self._cache_song(vid, item)
                            if not cover_url and t_cover:
                                cover_url = t_cover
                except Exception as ex_tier1:
                    print("[MusicPlayer] Tier 1 ytmusicapi failed, trying yt-dlp fallback:", ex_tier1)

                # Tier 2: yt-dlp flat-playlist extraction fallback
                if not tracks:
                    try:
                        cmd = [
                            sys.executable,
                            "-m",
                            "yt_dlp",
                            "--flat-playlist",
                            "-J",
                            f"https://www.youtube.com/playlist?list={pl_id}"
                        ]
                        res_pair = self._run_tracked_cmd(cmd, timeout=40)
                        if res_pair and res_pair[0] == 0 and res_pair[1].strip():
                            data = json.loads(res_pair[1])
                            if data.get("title"):
                                pl_name = data.get("title")
                            for entry in data.get("entries", []):
                                vid = entry.get("id") or entry.get("url")
                                if not vid:
                                    continue
                                title = entry.get("title", "Track")
                                artist = entry.get("uploader") or entry.get("channel") or "Artist"
                                dur_sec = int(entry.get("duration") or 210)
                                dur_text = f"{dur_sec//60}:{dur_sec%60:02d}"
                                thumbs = entry.get("thumbnails") or []
                                t_cover = thumbs[-1]["url"] if thumbs else ""
                                item = {
                                    "videoId": vid,
                                    "title": title,
                                    "artist": artist,
                                    "duration": dur_sec,
                                    "durationText": dur_text,
                                    "coverUrl": t_cover
                                }
                                tracks.append(item)
                                self._cache_song(vid, item)
                                if not cover_url and t_cover:
                                    cover_url = t_cover
                        elif res_pair and res_pair[2].strip():
                            print("[MusicPlayer] Tier 2 yt-dlp stderr:", res_pair[2].strip()[-240:])
                    except Exception as ex_tier2:
                        print("[MusicPlayer] Tier 2 yt-dlp failed:", ex_tier2)

                if not tracks:
                    self.playlistImportCompleted.emit(False, "Could not extract tracks from playlist. Check the link or privacy.", {})
                    return

                # Create and persist playlist
                pl_obj = {
                    "id": f"pl_{int(time.time())}_{len(self._playlists)}",
                    "name": pl_name,
                    "description": f"Imported from YouTube ({len(tracks)} tracks)",
                    "coverUrl": cover_url,
                    "sourceUrl": f"https://www.youtube.com/playlist?list={pl_id}",
                    "trackCount": len(tracks),
                    "createdAt": time.time(),
                    "tracks": tracks
                }
                self._playlists.insert(0, pl_obj)
                self._save_playlists()

                self.playlistsChanged.emit(self.get_playlists())
                self.playlistImportCompleted.emit(True, f"Imported '{pl_name}' with {len(tracks)} tracks!", pl_obj)
            except Exception as e:
                print("[MusicPlayer] import_youtube_playlist error:", e)
                self.playlistImportCompleted.emit(False, f"Import error: {str(e)}", {})

        threading.Thread(target=_worker, daemon=True).start()

    # =========================================================================
    # SMART SIMILAR SONG AUTOPLAY
    # =========================================================================
    @Slot(str, str, str)
    def prepare_similar_songs(self, video_id: str, title: str = "", artist: str = ""):
        """Fetches and queues similar songs for smart autoplay after search playback."""
        if not video_id:
            return
        self._add_similar_history(video_id)

        def _worker():
            try:
                similar_list = []
                try:
                    with self._yt_lock:
                        yt = self._get_yt()
                        watch = yt.get_watch_playlist(videoId=video_id)
                    tracks = watch.get("tracks", []) if isinstance(watch, dict) else []
                    for t in tracks:
                        vid = t.get("videoId")
                        if not vid or vid == video_id or vid in self._similar_history:
                            continue
                        t_title = t.get("title", "Track")
                        artists = t.get("artists", [])
                        t_artist = artists[0]["name"] if artists else (t.get("artist") or "Artist")
                        dur_sec = self._parse_duration(t.get("duration_seconds") or t.get("duration") or t.get("length"))
                        dur_text = f"{dur_sec//60}:{dur_sec%60:02d}"
                        thumbs = t.get("thumbnails", []) or t.get("thumbnail", [])
                        t_cover = thumbs[-1]["url"] if isinstance(thumbs, list) and thumbs else ""
                        item = {
                            "videoId": vid,
                            "title": t_title,
                            "artist": t_artist,
                            "duration": dur_sec,
                            "durationText": dur_text,
                            "coverUrl": t_cover
                        }
                        similar_list.append(item)
                        self._cache_song(vid, item)
                except Exception as ex_watch:
                    print("[MusicPlayer] Watch playlist error:", ex_watch)

                # Fallback to search query if watch playlist returned nothing
                if not similar_list and (artist or title):
                    q = f"{artist} songs" if artist else f"{title} mix"
                    try:
                        with self._yt_lock:
                            yt = self._get_yt()
                            res = yt.search(q, filter="songs")
                        for s in res:
                            vid = s.get("videoId")
                            if not vid or vid == video_id or vid in self._similar_history:
                                continue
                            t_title = s.get("title", "Track")
                            artists = s.get("artists", [])
                            t_artist = artists[0]["name"] if artists else "Artist"
                            dur_sec = self._parse_duration(s.get("duration_seconds") or s.get("duration"))
                            dur_text = f"{dur_sec//60}:{dur_sec%60:02d}"
                            thumbs = s.get("thumbnails", [])
                            t_cover = thumbs[-1]["url"] if thumbs else ""
                            item = {
                                "videoId": vid,
                                "title": t_title,
                                "artist": t_artist,
                                "duration": dur_sec,
                                "durationText": dur_text,
                                "coverUrl": t_cover
                            }
                            similar_list.append(item)
                            self._cache_song(vid, item)
                    except Exception as ex_search:
                        print("[MusicPlayer] Similar search error:", ex_search)

                existing_vids = set(x["videoId"] for x in self._similar_queue)
                for s in similar_list:
                    if s["videoId"] not in existing_vids:
                        self._similar_queue.append(s)
                        existing_vids.add(s["videoId"])

                if self._similar_queue:
                    self.similarSongReady.emit(self._similar_queue[0])
            except Exception as e:
                print("[MusicPlayer] prepare_similar_songs notice:", e)

        threading.Thread(target=_worker, daemon=True).start()

    @Slot(result=dict)
    def get_next_similar_song(self) -> dict:
        """Returns a random/similar track in queue, removing it and updating history."""
        while self._similar_queue:
            idx = random.randrange(len(self._similar_queue))
            song = self._similar_queue.pop(idx)
            vid = song.get("videoId")
            if vid not in self._similar_history:
                self._add_similar_history(vid)
                if len(self._similar_queue) < 3:
                    self.prepare_similar_songs(vid, song.get("title", ""), song.get("artist", ""))
                return song
        return {}

    @Slot()
    def fetch_recommendations(self):
        """Generates lightweight music recommendations based on liked songs and artists."""
        def _worker():
            try:
                liked = self._liked_songs
                queries = []
                if liked:
                    # Collect top artists & track vibes from liked songs
                    artists = [s.get("artist") for s in liked if s.get("artist") and s.get("artist") != "Artist"]
                    if artists:
                        # Pick most recent liked artist or combination
                        queries.append(f"{artists[0]} songs")
                        if len(artists) > 1:
                            queries.append(f"{artists[1]} music")
                if not queries:
                    queries = ["lofi chill coding beats", "ambient focus synthwave"]

                results = []
                seen_ids = set(s.get("videoId") for s in liked)

                for q in queries[:2]:
                    try:
                        with self._yt_lock:
                            yt = self._get_yt()
                            raw = yt.search(q, filter="songs")
                        for song in raw[:6]:
                            vid = song.get("videoId", "")
                            if vid and vid not in seen_ids:
                                seen_ids.add(vid)
                                dur_sec = self._parse_duration(song.get("duration_seconds") or song.get("duration"))
                                thumbnails = song.get("thumbnails", [])
                                cover_url = thumbnails[-1]["url"] if thumbnails else ""
                                artists_list = song.get("artists", [])
                                item = {
                                    "title": song.get("title", "Unknown Title"),
                                    "artist": artists_list[0]["name"] if artists_list else "Unknown Artist",
                                    "videoId": vid,
                                    "duration": dur_sec,
                                    "durationText": song.get("duration", f"{dur_sec//60}:{dur_sec%60:02d}"),
                                    "coverUrl": cover_url
                                }
                                results.append(item)
                                self._cache_song(vid, item)
                    except Exception as ex_q:
                        print("[MusicPlayer] Recommendation search error for query:", q, ex_q)

                self.recommendationsReady.emit(results)
            except Exception as e:
                print("[MusicPlayer] Fetch recommendations error:", e)
                self.recommendationsReady.emit([])

        threading.Thread(target=_worker, daemon=True).start()

    @staticmethod
    def _parse_duration(dur_val):
        if isinstance(dur_val, (int, float)):
            return int(dur_val)
        if isinstance(dur_val, str) and ":" in dur_val:
            parts = dur_val.strip().split(":")
            try:
                if len(parts) == 2:
                    return int(parts[0]) * 60 + int(parts[1])
                elif len(parts) == 3:
                    return int(parts[0]) * 3600 + int(parts[1]) * 60 + int(parts[2])
            except ValueError:
                pass
        return 210

    @Slot(str)
    def search_music(self, query):
        if not query or not query.strip():
            return

        def _do_search():
            try:
                with self._yt_lock:
                    yt = self._get_yt()
                    results = yt.search(query, filter="songs")
                songs = []
                for song in results:
                    title = song.get("title", "Unknown Title")
                    artists = song.get("artists", [])
                    artist = artists[0]["name"] if artists else "Unknown Artist"
                    vid = song.get("videoId", "")
                    if vid:
                        dur_sec = self._parse_duration(song.get("duration_seconds") or song.get("duration"))
                        thumbnails = song.get("thumbnails", [])
                        cover_url = thumbnails[-1]["url"] if thumbnails else ""
                        item = {
                            "title": title,
                            "artist": artist,
                            "videoId": vid,
                            "duration": dur_sec,
                            "durationText": song.get("duration", f"{dur_sec//60}:{dur_sec%60:02d}"),
                            "coverUrl": cover_url
                        }
                        songs.append(item)
                        self._cache_song(vid, item)

                self.searchResults.emit(songs)
            except Exception as e:
                print("Search error:", e)
                # No fake demo tracks on search failure
                self.searchResults.emit([])

        t = threading.Thread(target=_do_search, daemon=True)
        t.start()

    @Slot(str, str, str, int, str)
    def play_song_with_metadata(self, videoId, title="", artist="", duration=0, cover_url=""):
        if videoId and (title or artist or cover_url):
            with self._cache_lock:
                existing = dict(self._song_cache.get(videoId) or {})
            if title and not title.startswith("Track ") and title != "Track":
                existing["title"] = title
            if artist and artist not in ("YouTube Music", "Artist"):
                existing["artist"] = artist
            if duration and duration > 0:
                existing["duration"] = int(duration)
            if cover_url and "yt3.googleusercontent.com" not in cover_url:
                existing["coverUrl"] = cover_url
            self._cache_song(videoId, existing)
        self.play_song(videoId)

    @Slot(str, str, str, int, str)
    def _do_emit_metadata(self, videoId: str, title: str, artist: str, dur: int, cover: str):
        if self._current_video != videoId:
            return
        if title:
            self._current_title = title
        if artist:
            self._current_artist = artist
        if dur > 0:
            self._current_duration = dur
        if cover:
            self._current_cover_url = cover
        self.currentSongChanged.emit(self._current_title, self._current_artist, videoId, self._current_duration)
        self.coverUrlChanged.emit(self._current_cover_url)

    def _fetch_song_metadata(self, videoId: str):
        title = ""
        artist = ""
        dur = 0
        cover = ""
        try:
            yt = self._get_yt()
            if yt:
                data = yt.get_song(videoId)
                vd = (data or {}).get("videoDetails", {}) if isinstance(data, dict) else {}
                title = vd.get("title") or ""
                artist = vd.get("author") or ""
                dur = int(vd.get("lengthSeconds") or 0)
                thumbs = ((vd.get("thumbnail") or {}).get("thumbnails") or [])
                cover = thumbs[-1].get("url", "") if thumbs else ""
        except Exception:
            pass

        if not title or not cover:
            try:
                import urllib.request
                oembed_url = f"https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v={videoId}&format=json"
                req = urllib.request.Request(oembed_url, headers={"User-Agent": "Mozilla/5.0"})
                with urllib.request.urlopen(req, timeout=5) as resp:
                    oe = json.loads(resp.read().decode("utf-8", errors="ignore"))
                if not title:
                    title = oe.get("title") or ""
                if not artist:
                    artist = oe.get("author_name") or ""
                if not cover:
                    cover = oe.get("thumbnail_url") or ""
            except Exception:
                pass

        if not cover and videoId:
            cover = f"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg"

        if title or artist or cover:
            with self._cache_lock:
                existing = dict(self._song_cache.get(videoId) or {})
            if title:
                existing["title"] = title
            if artist:
                existing["artist"] = artist
            if dur > 0:
                existing["duration"] = dur
            if cover:
                existing["coverUrl"] = cover
            self._cache_song(videoId, existing)
            self._req_emit_metadata.emit(videoId, title, artist, dur, cover)

    @Slot(str)
    def play_song(self, videoId):
        now = time.time()
        if videoId and videoId == self._current_video and self._playback_state == "loading" and (now - getattr(self, "_play_started_at", 0.0)) < 0.8:
            return
        self._stop_stream()
        self._stream_gen += 1
        my_gen = self._stream_gen
        self._play_started_at = now
        self._paused_at = 0.0
        self._resumed_after_long_pause = False
        self._song_finished_emitted = False
        self._active_stream_expire = 0.0
        self._position_sec = 0
        self._current_video = videoId
        self._set_error("")
        self._set_stream_source("")
        self.positionChanged.emit(0)

        # Update metadata and cover URL if available in cache
        with self._cache_lock:
            song = self._song_cache.get(videoId)
        fallback_cover = f"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg" if videoId else ""
        needs_meta_fetch = False
        if song:
            self._current_title = song.get("title") or f"Track {videoId[:8]}"
            self._current_artist = song.get("artist") or "YouTube Music"
            self._current_duration = song.get("duration") or 210
            self._current_cover_url = song.get("coverUrl") or fallback_cover
            if self._current_title.startswith("Track ") or not song.get("coverUrl"):
                needs_meta_fetch = True
        else:
            self._current_title = f"Track {videoId[:8]}"
            self._current_artist = "YouTube Music"
            self._current_duration = 210
            self._current_cover_url = fallback_cover
            needs_meta_fetch = True

        self.currentSongChanged.emit(self._current_title, self._current_artist, videoId, self._current_duration)
        self.coverUrlChanged.emit(self._current_cover_url)
        if needs_meta_fetch and videoId:
            threading.Thread(target=self._fetch_song_metadata, args=(videoId,), daemon=True).start()
        self._set_state("loading")
        print("Loading song:", videoId, "Duration:", self._current_duration, "Cover:", self._current_cover_url)

        # Create audio format
        format = QAudioFormat()
        format.setSampleRate(48000)
        format.setChannelCount(2)
        format.setSampleFormat(QAudioFormat.Int16)

        # Create our streaming device
        self._audio_device = AudioBuffer()
        self._audio_device.start()

        # Create audio sink with large hardware buffer (3 full seconds = 576,000 bytes)
        # This gives total immunity against UI thread hitches (e.g. loading 12k lines, hovering, or syntax parsing)
        self._audio_sink = QAudioSink(format, self)
        self._audio_sink.setBufferSize(576000)
        self._audio_sink.setVolume(self._volume)
        self._stream_finished_buffering = False
        self._set_stalled(False)

        def _on_sink_state_changed(state):
            if self._stream_gen != my_gen:
                return
            state_name = getattr(state, "name", str(state))
            bytes_left = self._audio_device.bytesAvailable() if self._audio_device else 0
            if state_name == "IdleState":
                if bytes_left > 0:
                    # Buffer has unplayed bytes: temporary underrun spike (e.g. heavy file loading or hover)
                    # Automatically restart sink without stopping song
                    print(f"[MusicPlayer] Buffer underrun with {bytes_left} bytes queued - auto-recovering sink...")
                    self._set_stalled(False)
                    self._req_start_sink.emit()
                elif getattr(self, "_stream_finished_buffering", False):
                    # Both stream finished and audio buffer is completely drained
                    if self._current_video == videoId and not self._song_finished_emitted:
                        self._song_finished_emitted = True
                        print("[MusicPlayer] Song completed naturally:", videoId)
                        self._set_stalled(False)
                        self._set_state("stopped")
                        self.songFinished.emit(videoId)
                else:
                    # Buffer starved waiting for network stream chunks
                    print("[MusicPlayer] Audio stream starved (waiting for network)...")
                    self._set_stalled(True)
            elif state_name == "ActiveState":
                self._set_stalled(False)
            elif state_name == "StoppedState":
                self._set_stalled(False)

        self._sink_state_cb = _on_sink_state_changed
        self._audio_sink.stateChanged.connect(_on_sink_state_changed)

        # Start network/FFmpeg stream thread
        self._stream_thread = threading.Thread(
            target=self._stream_song,
            args=(videoId, my_gen),
            daemon=True
        )
        self._stream_thread.start()

    @staticmethod
    def _get_installed_browsers():
        local_app = os.environ.get("LOCALAPPDATA", "")
        app_data = os.environ.get("APPDATA", "")
        prog_files = os.environ.get("ProgramFiles", "")
        prog_files_x86 = os.environ.get("ProgramFiles(x86)", "")

        browser_paths = {
            "chrome": [
                os.path.join(local_app, "Google", "Chrome", "User Data"),
                os.path.join(prog_files, "Google", "Chrome", "Application", "chrome.exe"),
                os.path.join(prog_files_x86, "Google", "Chrome", "Application", "chrome.exe"),
            ],
            "edge": [
                os.path.join(local_app, "Microsoft", "Edge", "User Data"),
                os.path.join(prog_files_x86, "Microsoft", "Edge", "Application", "msedge.exe"),
                os.path.join(prog_files, "Microsoft", "Edge", "Application", "msedge.exe"),
            ],
            "firefox": [
                os.path.join(app_data, "Mozilla", "Firefox", "Profiles"),
                os.path.join(prog_files, "Mozilla Firefox", "firefox.exe"),
            ],
            "brave": [
                os.path.join(local_app, "BraveSoftware", "Brave-Browser", "User Data"),
                os.path.join(prog_files, "BraveSoftware", "Brave-Browser", "Application", "brave.exe"),
            ],
            "opera": [
                os.path.join(app_data, "Opera Software", "Opera Stable"),
                os.path.join(local_app, "Programs", "Opera"),
            ],
            "vivaldi": [
                os.path.join(local_app, "Vivaldi", "User Data"),
            ],
            "chromium": [
                os.path.join(local_app, "Chromium", "User Data"),
            ],
        }

        order = ["chrome", "edge", "firefox", "brave", "chromium", "opera", "vivaldi"]
        installed = []
        for b in order:
            paths = browser_paths.get(b, [])
            if any(os.path.exists(p) for p in paths):
                installed.append(b)
        return installed

    def _build_yt_dlp_cmd(self, url, fmt="bestaudio/140/234/ba/18/93/94/95/96/b", client=None, cookies_file=None, cookies_browser=None, pipe_stdout=False):
        cmd = [sys.executable, "-m", "yt_dlp"]
        if self._js_runtime_arg:
            cmd.extend(self._js_runtime_arg)
        cmd.extend(["-f", fmt, "--no-playlist", "--no-warnings"])
        if pipe_stdout:
            cmd.extend(["-o", "-"])
        else:
            cmd.append("-g")
        if client:
            cmd.extend(["--extractor-args", f"youtube:player_client={client}"])
        if cookies_file:
            cmd.extend(["--cookies", cookies_file])
        elif cookies_browser:
            cmd.extend(["--cookies-from-browser", cookies_browser])
        cmd.append(url)
        return cmd

    def _extract_stream_url(self, url, video_id="", my_gen=None, force_refresh=False):
        # 0. Reuse cached non-expiring URL on quick replays/switches
        if video_id and not force_refresh:
            cached = self._get_cached_stream_url(video_id, min_ttl=90.0)
            if cached:
                print(f"[MusicPlayer] Reusing cached {cached['client']} stream URL")
                return cached["url"]

        cookies_file = self._find_cookies_file()
        # Ordered real yt-dlp clients (tv_embedded removed; ios_producer returns direct 140/234 audio without JS/PO token)
        clients = [
            ("ios_producer", "140/234/bestaudio/233/ba/18/b", 18),
            ("web_embedded", "bestaudio/140/234/ba/18/93/94/95/96/b", 22),
            ("mweb", "bestaudio/140/234/ba/18/93/b", 22),
            ("web_music", "bestaudio/140/234/ba/18/93/b", 22),
            ("android", "bestaudio/140/234/ba/18/b", 15),
            ("ios", "bestaudio/140/234/ba/18/b", 15),
            ("visionos", "bestaudio/140/234/ba/18/b", 15),
            ("tv_samsung", "bestaudio/140/234/ba/18/b", 15),
            (None, "bestaudio/140/234/ba/18/93/94/95/96/b", 22),
        ]

        # Prefer last working client first to minimize YouTube requests
        if self._last_working_client:
            clients.sort(key=lambda entry: 0 if entry[0] == self._last_working_client else 1)

        # Skip JS-dependent clients if no JS runtime is present on the machine
        if not self._js_runtime_arg:
            clients = [entry for entry in clients if entry[0] not in ("web_embedded", "mweb", "web_music")]

        last_err_kind = ""
        last_err_msg = ""
        saw_bot_gate = False

        # 1. Primary client extraction pass (uses ~/.pod/youtube_cookies.txt if present)
        for client, fmt, timeout in clients:
            if self._shutting_down or (my_gen is not None and self._stream_gen != my_gen):
                return None
            label = client or "default"
            cmd = self._build_yt_dlp_cmd(url, fmt=fmt, client=client, cookies_file=cookies_file or None)
            try:
                res_tuple = self._run_tracked_cmd(cmd, timeout=timeout, my_gen=my_gen)
                if res_tuple is None:
                    continue
                rc, stdout_text, stderr_text = res_tuple
                if rc == 0:
                    lines = [ln.strip() for ln in stdout_text.splitlines() if ln.strip()]
                    if lines:
                        stream_url = lines[-1]
                        self._last_working_client = client or "default"
                        self._cache_stream_url(video_id, stream_url, self._last_working_client)
                        self._set_error("")
                        print(f"[MusicPlayer] {label} client succeeded")
                        return stream_url
                kind, msg = self._classify_yt_error(stderr_text)
                if kind == "bot_gate":
                    saw_bot_gate = True
                if msg:
                    last_err_kind, last_err_msg = kind, msg
                print(f"[MusicPlayer] {label} failed ({kind or rc}): {stderr_text.strip().splitlines()[-1] if stderr_text.strip() else 'no output'}")
                if kind == "unavailable":
                    self._set_error(msg)
                    return None
                # If rate-limited on a client and no cookies are provided, pause briefly before next fallback
                if kind == "rate_limit":
                    time.sleep(0.4)
            except Exception as ex:
                print(f"[MusicPlayer] {label} exception:", ex)

        # 2. Browser cookies fallback (only actually installed browsers, skipping ones that failed DPAPI recently)
        if self._shutting_down or (my_gen is not None and self._stream_gen != my_gen):
            return None
        if not cookies_file and (saw_bot_gate or last_err_kind != "unavailable"):
            now = time.time()
            browsers = [
                b for b in self._get_installed_browsers()
                if self._failed_cookie_browsers.get(b, 0.0) < now
            ]
            for b in browsers:
                if self._shutting_down or (my_gen is not None and self._stream_gen != my_gen):
                    return None
                name = b.capitalize()
                print(f"[MusicPlayer] Trying {name} cookies...")
                cmd_browser = self._build_yt_dlp_cmd(
                    url,
                    fmt="bestaudio/140/234/ba/18/93/b",
                    cookies_browser=b,
                )
                try:
                    res_tuple = self._run_tracked_cmd(cmd_browser, timeout=18, my_gen=my_gen)
                    if res_tuple is None:
                        continue
                    rc, stdout_text, stderr_text = res_tuple
                    if rc == 0:
                        lines = [ln.strip() for ln in stdout_text.splitlines() if ln.strip()]
                        if lines:
                            stream_url = lines[-1]
                            self._last_working_client = f"cookies:{b}"
                            self._cache_stream_url(video_id, stream_url, self._last_working_client)
                            self._set_error("")
                            print(f"[MusicPlayer] {name} cookies succeeded")
                            return stream_url
                    kind, msg = self._classify_yt_error(stderr_text)
                    if kind in ("dpapi", "no_cookies_db"):
                        # Avoid repeating broken Windows App-Bound DPAPI / missing DB probes for 30 minutes
                        self._failed_cookie_browsers[b] = time.time() + 1800.0
                    if msg and not last_err_msg:
                        last_err_kind, last_err_msg = kind, msg
                    print(f"[MusicPlayer] {name} cookies failed ({kind or rc})")
                except Exception as ex:
                    print(f"[MusicPlayer] {name} cookies exception:", ex)

        if last_err_msg:
            self._set_error(last_err_msg)
        else:
            self._set_error("Could not extract YouTube audio stream.")

        # Self-healing auto-update check on extractor failures (throttled inside updater)
        if self._updater is not None and last_err_kind not in ("unavailable", "rate_limit"):
            try:
                self._updater.check_for_updates(reason="error", force=False)
            except Exception:
                pass
        return None

    @staticmethod
    def _build_soundcloud_query(title: str, artist: str) -> str:
        bad_titles = {"", "track", "no track selected", "unknown title"}
        bad_artists = {"", "artist", "youtube music", "unknown artist", "ready to play"}
        t = (title or "").strip()
        a = (artist or "").strip()
        if t.lower() in bad_titles or re.match(r"^Track\s+[A-Za-z0-9_-]{6,}$", t):
            t = ""
        if a.lower() in bad_artists:
            a = ""
        return f"{t} {a}".strip()

    def _extract_soundcloud_url(self, title: str, artist: str, my_gen=None):
        query = self._build_soundcloud_query(title, artist)
        if not query:
            return None
        cmd = [
            sys.executable,
            "-m",
            "yt_dlp",
            "-f",
            "bestaudio/ba",
            "--no-playlist",
            "--no-warnings",
            "--print",
            "%(duration)s",
            "-g",
            f"scsearch1:{query}",
        ]
        try:
            res = self._run_tracked_cmd(cmd, timeout=20, my_gen=my_gen)
            if res and res[0] == 0:
                lines = [ln.strip() for ln in res[1].splitlines() if ln.strip()]
                if lines:
                    sc_url = lines[-1]
                    # Update duration from SoundCloud when available (without resetting playback position)
                    if len(lines) >= 2:
                        try:
                            sc_dur = int(float(lines[-2]))
                            if sc_dur > 0 and self._current_video:
                                self._current_duration = sc_dur
                                self._req_emit_metadata.emit(
                                    self._current_video,
                                    self._current_title,
                                    self._current_artist,
                                    sc_dur,
                                    self._current_cover_url,
                                )
                        except Exception:
                            pass
                    print(f"[MusicPlayer] SoundCloud fallback succeeded for '{query}'")
                    return sc_url
            if res and res[2].strip():
                print(f"[MusicPlayer] SoundCloud fallback failed for '{query}':", res[2].strip().splitlines()[-1])
        except Exception as ex:
            print("[MusicPlayer] SoundCloud fallback exception:", ex)
        return None

    def _get_song_query_meta(self, video_id: str):
        with self._cache_lock:
            song = dict(self._song_cache.get(video_id) or {})
        title = song.get("title") or (self._current_title if self._current_video == video_id else "")
        artist = song.get("artist") or (self._current_artist if self._current_video == video_id else "")
        return title, artist

    def _try_soundcloud_fallback(self, video_id: str, my_gen=None, notify: bool = True):
        if not self._soundcloud_enabled():
            return None
        if self._shutting_down or (my_gen is not None and self._stream_gen != my_gen):
            return None
        title, artist = self._get_song_query_meta(video_id)
        sc_url = self._extract_soundcloud_url(title, artist, my_gen=my_gen)
        if sc_url and (my_gen is None or self._stream_gen == my_gen):
            self._set_error("")
            self._set_stream_source("soundcloud")
            if notify:
                label = title.strip() or "this track"
                self._notify_user(
                    "Using SoundCloud",
                    f"YouTube couldn't stream \"{label}\" — playing from SoundCloud instead.",
                    "info",
                )
            return sc_url
        return None

    def _stream_song(self, videoId, my_gen=None):
        if my_gen is None:
            my_gen = self._stream_gen
        actual_id = videoId
        if videoId.startswith("demo_"):
            demo_map = {
                "demo_1": "3_g2un5M350",
                "demo_2": "suxP321fM5s",
                "demo_3": "kAw9xGI8vgk",
                "demo_4": "suxP321fM5s",
            }
            actual_id = demo_map.get(videoId, "3_g2un5M350")

        url = f"https://www.youtube.com/watch?v={actual_id}"
        print("Getting audio stream for:", url)

        try:
            active_source = "youtube"
            # Single smart YouTube extraction pass (no blind double-storm of 22 subprocess calls)
            stream_url = self._extract_stream_url(url, video_id=actual_id, my_gen=my_gen)
            if stream_url:
                self._set_stream_source("youtube")
            elif self._stream_gen == my_gen and self._current_video == videoId:
                stream_url = self._try_soundcloud_fallback(videoId, my_gen=my_gen, notify=True)
                if stream_url:
                    active_source = "soundcloud"
            if not stream_url or self._stream_gen != my_gen or self._current_video != videoId:
                if self._stream_gen == my_gen and self._current_video == videoId:
                    print("No stream URL returned after YouTube and SoundCloud fallbacks")
                    self._set_state("stopped")
                return

            self._active_stream_expire = 0.0 if active_source == "soundcloud" else self._parse_url_expiry(stream_url)

            with self._proc_lock:
                self._download_process = subprocess.Popen(
                    [
                        "ffmpeg",
                        "-hide_banner",
                        "-loglevel",
                        "error",
                        "-reconnect",
                        "1",
                        "-reconnect_streamed",
                        "1",
                        "-reconnect_delay_max",
                        "5",
                        "-i",
                        stream_url,
                        "-vn",
                        "-f",
                        "s16le",
                        "-acodec",
                        "pcm_s16le",
                        "-ar",
                        "48000",
                        "-ac",
                        "2",
                        "pipe:1"
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL
                )

            print("Streaming audio chunks...")
            started_playback = False
            prebuffer_target = 288000  # 1.5 seconds of 48kHz 16-bit stereo PCM before opening audio sink

            MAX_LOOKAHEAD_BYTES = 1_500_000  # ~8s buffer limit, drops RAM by ~50-200MB per track
            total_bytes_streamed = 0

            def _pump_ffmpeg_stdout():
                nonlocal started_playback, total_bytes_streamed
                while True:
                    if self._stream_gen != my_gen or self._current_video != videoId or self._playback_state == "stopped":
                        break

                    if self._playback_state == "paused":
                        threading.Event().wait(0.1)
                        continue

                    if self._resumed_after_long_pause:
                        break

                    proc = self._download_process
                    if not proc or not proc.stdout:
                        break

                    # Memory optimization: pause reading from ffmpeg if lookahead buffer has plenty of audio
                    dev = self._audio_device
                    if dev and dev.bytesAvailable() >= MAX_LOOKAHEAD_BYTES:
                        threading.Event().wait(0.06)
                        continue

                    try:
                        data = proc.stdout.read(8192)
                    except (ValueError, OSError):
                        break
                    if not data:
                        break

                    total_bytes_streamed += len(data)
                    dev = self._audio_device
                    if dev:
                        dev.feed(data)

                    # Pre-buffer check before starting hardware sink
                    if not started_playback:
                        current_bytes = dev.bytesAvailable() if dev else 0
                        if current_bytes >= prebuffer_target:
                            started_playback = True
                            self._set_state("playing")
                            self._set_stalled(False)
                            self._req_start_sink.emit()
                    elif self._audio_stalled:
                        # If previously stalled waiting for stream chunks, resume once 0.5s buffered
                        current_bytes = dev.bytesAvailable() if dev else 0
                        if current_bytes >= 96000:
                            self._set_stalled(False)
                            self._req_start_sink.emit()

            _pump_ffmpeg_stdout()

            # Fast HLS retry: if direct HTTPS audio (e.g. format 140) timed out on a bad CDN node, try HLS (234/233)
            if active_source == "youtube" and total_bytes_streamed == 0 and self._stream_gen == my_gen and self._current_video == videoId and self._playback_state != "stopped":
                print("[MusicPlayer] Direct stream yielded 0 bytes, trying HLS (234/233)...")
                self._invalidate_cached_stream_url(actual_id)
                self._kill_proc(self._download_process)
                cookies_file = self._find_cookies_file()
                hls_cmd = self._build_yt_dlp_cmd(
                    url,
                    fmt="234/233/93/94",
                    client="ios_producer",
                    cookies_file=cookies_file or None,
                )
                hls_res = self._run_tracked_cmd(hls_cmd, timeout=18, my_gen=my_gen)
                if hls_res and hls_res[0] == 0:
                    hls_lines = [ln.strip() for ln in hls_res[1].splitlines() if ln.strip()]
                    if hls_lines and self._stream_gen == my_gen and self._current_video == videoId and self._playback_state != "stopped":
                        hls_url = hls_lines[-1]
                        self._active_stream_expire = self._parse_url_expiry(hls_url)
                        with self._proc_lock:
                            self._download_process = subprocess.Popen(
                                [
                                    "ffmpeg", "-hide_banner", "-loglevel", "error",
                                    "-reconnect", "1", "-reconnect_streamed", "1", "-reconnect_delay_max", "5",
                                    "-i", hls_url, "-vn", "-f", "s16le", "-acodec", "pcm_s16le",
                                    "-ar", "48000", "-ac", "2", "pipe:1"
                                ],
                                stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL
                            )
                        _pump_ffmpeg_stdout()

            # Fallback: if direct + HLS YouTube streams yielded 0 bytes, try yt-dlp pipe (and then SoundCloud)
            if active_source == "youtube" and total_bytes_streamed == 0 and self._stream_gen == my_gen and self._current_video == videoId and self._playback_state != "stopped":
                print("[MusicPlayer] HLS stream yielded 0 bytes, refreshing via yt-dlp pipe...")
                self._invalidate_cached_stream_url(actual_id)
                self._kill_proc(self._download_process)
                cookies_file = self._find_cookies_file()
                pipe_client = None
                if self._last_working_client and not self._last_working_client.startswith("cookies:") and self._last_working_client != "default":
                    pipe_client = self._last_working_client
                elif not self._last_working_client:
                    pipe_client = "ios_producer"
                yt_cmd = self._build_yt_dlp_cmd(
                    url,
                    fmt="234/233/140/bestaudio/ba/18/93/b",
                    client=pipe_client,
                    cookies_file=cookies_file or None,
                    pipe_stdout=True,
                )
                yt_proc = subprocess.Popen(
                    yt_cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL
                )
                with self._proc_lock:
                    self._yt_pipe_proc = yt_proc
                    self._download_process = subprocess.Popen(
                        [
                            "ffmpeg", "-hide_banner", "-loglevel", "error",
                            "-i", "pipe:0", "-vn", "-f", "s16le", "-acodec", "pcm_s16le",
                            "-ar", "48000", "-ac", "2", "pipe:1"
                        ],
                        stdin=yt_proc.stdout,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.DEVNULL
                    )
                if yt_proc.stdout:
                    yt_proc.stdout.close()
                _pump_ffmpeg_stdout()
                with self._proc_lock:
                    if self._yt_pipe_proc is yt_proc:
                        self._yt_pipe_proc = None
                self._kill_proc(yt_proc)

            # Final 0-byte fallback: switch to SoundCloud if YouTube yielded nothing
            if active_source == "youtube" and total_bytes_streamed == 0 and self._stream_gen == my_gen and self._current_video == videoId and self._playback_state != "stopped":
                sc_url = self._try_soundcloud_fallback(videoId, my_gen=my_gen, notify=True)
                if sc_url and self._stream_gen == my_gen and self._current_video == videoId and self._playback_state != "stopped":
                    active_source = "soundcloud"
                    self._active_stream_expire = 0.0
                    self._kill_proc(self._download_process)
                    with self._proc_lock:
                        self._download_process = subprocess.Popen(
                            [
                                "ffmpeg", "-hide_banner", "-loglevel", "error",
                                "-reconnect", "1", "-reconnect_streamed", "1", "-reconnect_delay_max", "5",
                                "-i", sc_url, "-vn", "-f", "s16le", "-acodec", "pcm_s16le",
                                "-ar", "48000", "-ac", "2", "pipe:1"
                            ],
                            stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL
                        )
                    _pump_ffmpeg_stdout()

            # Reconnect cleanly at current offset if paused >60s, URL expired, or mid-stream HTTP drop (up to 3 refreshes)
            reconnects = 0
            while reconnects < 3 and total_bytes_streamed > 0 and self._stream_gen == my_gen and self._current_video == videoId and self._playback_state != "stopped":
                rc = self._download_process.poll() if self._download_process else 0
                near_expiry = bool(self._active_stream_expire and (self._active_stream_expire - time.time()) < 60.0)
                if not (self._resumed_after_long_pause or near_expiry or (rc not in (0, None))):
                    break
                reconnects += 1
                self._resumed_after_long_pause = False
                # Use actual played audio position (not buffered lookahead bytes) so reconnect doesn't skip ahead
                sink = self._audio_sink
                if sink is not None:
                    try:
                        elapsed_sec = max(0.0, sink.processedUSecs() / 1_000_000.0)
                    except Exception:
                        dev = self._audio_device
                        buffered = dev.bytesAvailable() if dev else 0
                        elapsed_sec = max(0.0, (total_bytes_streamed - buffered) / 192000.0)
                else:
                    dev = self._audio_device
                    buffered = dev.bytesAvailable() if dev else 0
                    elapsed_sec = max(0.0, (total_bytes_streamed - buffered) / 192000.0)
                print(f"[MusicPlayer] Stream reset/refresh #{reconnects} ({active_source}) at {elapsed_sec:.1f}s...")
                self._kill_proc(self._download_process)
                if active_source == "soundcloud":
                    fresh_url = self._try_soundcloud_fallback(videoId, my_gen=my_gen, notify=False)
                else:
                    self._invalidate_cached_stream_url(actual_id)
                    fresh_url = self._extract_stream_url(url, video_id=actual_id, my_gen=my_gen, force_refresh=True)
                    if not fresh_url:
                        fresh_url = self._try_soundcloud_fallback(videoId, my_gen=my_gen, notify=True)
                        if fresh_url:
                            active_source = "soundcloud"
                if not fresh_url or self._stream_gen != my_gen or self._current_video != videoId or self._playback_state == "stopped":
                    break
                self._active_stream_expire = 0.0 if active_source == "soundcloud" else self._parse_url_expiry(fresh_url)
                with self._proc_lock:
                    self._download_process = subprocess.Popen(
                        [
                            "ffmpeg", "-hide_banner", "-loglevel", "error",
                            "-ss", f"{elapsed_sec:.2f}",
                            "-reconnect", "1", "-reconnect_streamed", "1", "-reconnect_delay_max", "5",
                            "-i", fresh_url, "-vn", "-f", "s16le", "-acodec", "pcm_s16le",
                            "-ar", "48000", "-ac", "2", "pipe:1"
                        ],
                        stdout=subprocess.PIPE,
                        stderr=subprocess.DEVNULL
                    )
                prev_bytes = total_bytes_streamed
                _pump_ffmpeg_stdout()
                if total_bytes_streamed == prev_bytes and not self._resumed_after_long_pause:
                    break

            if self._stream_gen != my_gen or self._current_video != videoId:
                return

            if total_bytes_streamed == 0:
                print("[MusicPlayer] Stream failed with 0 bytes for:", videoId)
                if not self._last_error:
                    self._set_error("Stream failed with 0 bytes received.")
                self._set_stalled(False)
                self._set_state("stopped")
                return

            # If stream reached EOF before prebuffer target (e.g. very short audio file)
            if not started_playback and self._playback_state != "stopped":
                started_playback = True
                self._set_state("playing")
                self._set_stalled(False)
                self._req_start_sink.emit()

            print("Stream finished buffering for:", videoId)
            if self._playback_state != "stopped":
                self._stream_finished_buffering = True
                # If audio buffer is already completely drained and sink is idle, complete now
                if self._audio_device and self._audio_device.bytesAvailable() == 0 and not self._song_finished_emitted:
                    self._song_finished_emitted = True
                    self._set_stalled(False)
                    self._set_state("stopped")
                    self.songFinished.emit(videoId)
        except Exception as e:
            print("Streaming error:", e)
            if self._stream_gen == my_gen and self._current_video == videoId:
                self._set_error(f"Streaming error: {e}")
                self._set_stalled(False)
                self._set_state("stopped")

    @Slot()
    def pause(self):
        if self._playback_state == "playing":
            self._paused_at = time.time()
            if self._audio_sink:
                self._audio_sink.suspend()
            self._set_stalled(False)
            self._set_state("paused")

    @Slot()
    def resume(self):
        if self._playback_state == "paused":
            paused_dur = (time.time() - self._paused_at) if self._paused_at else 0.0
            near_expiry = bool(self._active_stream_expire and (self._active_stream_expire - time.time()) < 60.0)
            self._paused_at = 0.0
            if paused_dur > 60.0 or near_expiry:
                # Immediately reset stale ffmpeg connection so pump loop refreshes URL cleanly at elapsed_sec
                self._resumed_after_long_pause = True
                with self._proc_lock:
                    dl_proc = self._download_process
                    self._download_process = None
                self._kill_proc(dl_proc)
            if self._audio_sink:
                self._audio_sink.resume()
            self._set_stalled(False)
            self._set_state("playing")

    @Slot()
    def toggle_play_pause(self):
        if self._playback_state == "playing":
            self.pause()
        elif self._playback_state == "paused":
            self.resume()
        elif self._current_video:
            self.play_song(self._current_video)
        elif hasattr(self, "_last_video") and self._last_video:
            self.play_song(self._last_video)

    @Slot()
    def stop(self):
        self._stop_stream()
        self._set_state("stopped")

    def _stop_stream(self):
        self._stream_gen += 1
        self._resumed_after_long_pause = False
        self._active_stream_expire = 0.0
        self._set_stalled(False)
        if self._current_video:
            self._last_video = self._current_video
        self._current_video = None

        with self._proc_lock:
            dl_proc = self._download_process
            self._download_process = None
            yt_proc = self._yt_pipe_proc
            self._yt_pipe_proc = None
            ex_proc = self._extract_proc
            self._extract_proc = None
        self._kill_proc(dl_proc)
        self._kill_proc(yt_proc)
        self._kill_proc(ex_proc)

        sink = self._audio_sink
        cb = self._sink_state_cb
        self._audio_sink = None
        self._sink_state_cb = None
        if sink is not None:
            if cb is not None:
                try:
                    sink.stateChanged.disconnect(cb)
                except Exception:
                    pass
            try:
                sink.stop()
            except Exception:
                pass
            try:
                sink.deleteLater()
            except Exception:
                pass

        dev = self._audio_device
        self._audio_device = None
        if dev is not None:
            try:
                dev.clear()
            except Exception:
                pass
            try:
                dev.close()
            except Exception:
                pass
            try:
                dev.deleteLater()
            except Exception:
                pass

    def _set_state(self, new_state):
        if self._playback_state != new_state:
            self._playback_state = new_state
            self.playbackStateChanged.emit(new_state)

    @Slot(float)
    def volume_change(self, value):
        self._volume = max(0.0, min(1.0, float(value)))
        if self._audio_sink:
            self._audio_sink.setVolume(self._volume)
        self.volumeChanged.emit(self._volume)

    @Slot(float)
    def set_volume(self, value):
        self.volume_change(value)

    def shutdown(self):
        self._shutting_down = True
        try:
            self._stop_stream()
            self._set_state("stopped")
        except Exception:
            pass
        t = getattr(self, "_stream_thread", None)
        if t is not None and t.is_alive():
            t.join(timeout=1.0)
