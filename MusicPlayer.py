from ytmusicapi import YTMusic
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

from PySide6.QtCore import (
    QObject,
    Slot,
    Signal,
    Property,
    QIODevice,
    QByteArray
)

from PySide6.QtMultimedia import (
    QAudio,
    QMediaPlayer,
    QAudioOutput,
    QAudioSink,
    QAudioFormat
)


class AudioBuffer(QIODevice):
    def __init__(self):
        super().__init__()
        self.buffer = bytearray()
        self.lock = threading.Lock()

    def start(self):
        self.open(QIODevice.ReadOnly)

    def feed(self, data):
        with self.lock:
            self.buffer.extend(data)
        self.readyRead.emit()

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
    _req_start_sink = Signal()

    def __init__(self):
        super().__init__()
        try:
            self.yt = YTMusic()
        except Exception:
            self.yt = None

        self.audio = QAudioOutput()
        self.player = QMediaPlayer()
        self.player.setAudioOutput(self.audio)
        self.audio.setVolume(0.8)

        self._volume = 0.8
        self._playback_state = "stopped"
        self._current_title = "No Track Selected"
        self._current_artist = "Ready to Play"
        self._current_video = None
        self._current_duration = 210
        self._current_cover_url = ""

        self._audio_sink = None
        self._audio_device = None
        self._download_process = None
        self._stream_thread = None
        self._stream_finished_buffering = False
        self._audio_stalled = False
        self._song_cache = {}
        self._req_start_sink.connect(self._do_start_sink)

        # Liked Songs Storage (~/.dgx/liked_songs.json)
        self._liked_file = os.path.join(os.path.expanduser("~"), ".dgx", "liked_songs.json")
        os.makedirs(os.path.dirname(self._liked_file), exist_ok=True)
        self._liked_songs = self._load_liked_songs()

        # Playlists Storage (~/.dgx/playlists.json)
        self._playlists_file = os.path.join(os.path.expanduser("~"), ".dgx", "playlists.json")
        self._playlists = self._load_playlists()

        # Similar Songs Recommendation Cache & Queue
        self._similar_queue = []
        self._similar_history = set()

    def _cache_song(self, vid, item):
        if not vid or not item:
            return
        if len(self._song_cache) >= 120:
            try:
                oldest = next(iter(self._song_cache))
                self._song_cache.pop(oldest, None)
            except Exception:
                pass
        self._song_cache[vid] = item

    def _load_liked_songs(self) -> list:
        if os.path.isfile(self._liked_file):
            try:
                with open(self._liked_file, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    if isinstance(data, list):
                        for s in data:
                            if isinstance(s, dict) and "videoId" in s:
                                self._song_cache[s["videoId"]] = s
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
                                        self._song_cache[s["videoId"]] = s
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

    @Slot(result=list)
    def get_liked_songs(self) -> list:
        return list(self._liked_songs)

    @Slot(str, result=bool)
    def is_liked(self, video_id: str) -> bool:
        if not video_id:
            return False
        return any(s.get("videoId") == video_id for s in self._liked_songs)

    @Slot(str, str, str, int, str, result=bool)
    def toggle_like(self, video_id: str, title: str = "", artist: str = "", duration: int = 0, cover_url: str = "") -> bool:
        if not video_id:
            return False

        existing_idx = next((i for i, s in enumerate(self._liked_songs) if s.get("videoId") == video_id), None)
        if existing_idx is not None:
            # Unlike
            self._liked_songs.pop(existing_idx)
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
            self._song_cache[video_id] = item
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
                self._song_cache[video_id] = item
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
                    if self.yt is None:
                        self.yt = YTMusic()
                    data = self.yt.get_playlist(pl_id, limit=200)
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
                            self._song_cache[vid] = item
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
                        res = subprocess.run(cmd, capture_output=True, text=True, timeout=40)
                        if res.returncode == 0 and res.stdout.strip():
                            data = json.loads(res.stdout)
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
                                self._song_cache[vid] = item
                                if not cover_url and t_cover:
                                    cover_url = t_cover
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
        self._similar_history.add(video_id)

        def _worker():
            try:
                if self.yt is None:
                    self.yt = YTMusic()
                similar_list = []
                try:
                    watch = self.yt.get_watch_playlist(videoId=video_id)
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
                        self._song_cache[vid] = item
                except Exception as ex_watch:
                    print("[MusicPlayer] Watch playlist error:", ex_watch)

                # Fallback to search query if watch playlist returned nothing
                if not similar_list and (artist or title):
                    q = f"{artist} songs" if artist else f"{title} mix"
                    try:
                        res = self.yt.search(q, filter="songs")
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
                            self._song_cache[vid] = item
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
                self._similar_history.add(vid)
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
                if self.yt is None:
                    self.yt = YTMusic()

                for q in queries[:2]:
                    try:
                        raw = self.yt.search(q, filter="songs")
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
                                self._song_cache[vid] = item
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
                if self.yt is None:
                    self.yt = YTMusic()
                results = self.yt.search(query, filter="songs")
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
                        self._song_cache[vid] = item

                self.searchResults.emit(songs)
            except Exception as e:
                print("Search error:", e)
                # No fake demo tracks on search failure
                self.searchResults.emit([])

        t = threading.Thread(target=_do_search, daemon=True)
        t.start()

    @Slot(str)
    def play_song(self, videoId):
        self._stop_stream()
        self._current_video = videoId

        # Update metadata and cover URL if available in cache
        if videoId in self._song_cache:
            song = self._song_cache[videoId]
            self._current_title = song.get("title", "Streaming Track")
            self._current_artist = song.get("artist", "Artist")
            self._current_duration = song.get("duration", 210)
            self._current_cover_url = song.get("coverUrl", "")
        else:
            self._current_title = f"Track {videoId[:8]}"
            self._current_artist = "YouTube Music"
            self._current_duration = 210
            self._current_cover_url = ""

        self.currentSongChanged.emit(self._current_title, self._current_artist, videoId, self._current_duration)
        self.coverUrlChanged.emit(self._current_cover_url)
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
                    if self._current_video == videoId:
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

        self._audio_sink.stateChanged.connect(_on_sink_state_changed)

        # Start network/FFmpeg stream thread
        self._stream_thread = threading.Thread(
            target=self._stream_song,
            args=(videoId,),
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

        # Include remaining browsers in fallback order
        for b in order:
            if b not in installed:
                installed.append(b)

        return installed

    def _extract_stream_url(self, url):
        # 1. Android / Mobile client extraction (Primary fast path)
        for client in ["android", "ios", "tv_embedded"]:
            cmd_client = [
                sys.executable,
                "-m",
                "yt_dlp",
                "-g",
                "--no-playlist",
                "--extractor-args",
                f"youtube:player_client={client}",
                url
            ]
            try:
                res = subprocess.run(cmd_client, capture_output=True, text=True, timeout=15)
                if res.returncode == 0 and res.stdout.strip():
                    print("Android client succeeded" if client == "android" else f"{client.capitalize()} client succeeded")
                    return res.stdout.strip()
            except Exception:
                pass

        # 2. Normal extraction fallback
        print("Android client failed -> trying normal extraction")
        cmd_normal = [
            sys.executable,
            "-m",
            "yt_dlp",
            "-f",
            "bestaudio/140/ba",
            "-g",
            "--no-playlist",
            url
        ]
        try:
            res = subprocess.run(cmd_normal, capture_output=True, text=True, timeout=20)
            if res.returncode == 0 and res.stdout.strip():
                print("Normal extraction succeeded")
                return res.stdout.strip()
        except Exception:
            pass

        # 3. Browser cookies fallback
        print("Normal extraction failed -> trying browser cookies")
        browsers = self._get_installed_browsers()

        for b in browsers:
            name = b.capitalize()
            print(f"Trying {name}...")
            cmd_browser = [
                sys.executable,
                "-m",
                "yt_dlp",
                "-f",
                "bestaudio/140/ba",
                "-g",
                "--no-playlist",
                "--cookies-from-browser",
                b,
                url
            ]
            try:
                res = subprocess.run(cmd_browser, capture_output=True, text=True, timeout=15)
                if res.returncode == 0 and res.stdout.strip():
                    print(f"{name} succeeded")
                    return res.stdout.strip()
                else:
                    print(f"{name} failed")
            except Exception:
                print(f"{name} failed")

        return None

    def _stream_song(self, videoId):
        actual_id = videoId
        if videoId.startswith("demo_"):
            demo_map = {
                "demo_1": "3_g2un5M350",
                "demo_2": "suxP321fM5s",
                "demo_3": "5qap5aO4i9A",
                "demo_4": "DWcJFNfaw90"
            }
            actual_id = demo_map.get(videoId, "3_g2un5M350")

        url = f"https://www.youtube.com/watch?v={actual_id}"
        print("Getting audio stream for:", url)

        try:
            stream_url = self._extract_stream_url(url)
            if not stream_url or self._current_video != videoId:
                print("No stream URL returned after all fallbacks")
                self._set_state("stopped")
                return

            self._download_process = subprocess.Popen(
                [
                    "ffmpeg",
                    "-hide_banner",
                    "-loglevel",
                    "error",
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
                stderr=subprocess.PIPE
            )

            print("Streaming audio chunks...")
            started_playback = False
            prebuffer_target = 288000  # 1.5 seconds of 48kHz 16-bit stereo PCM before opening audio sink

            MAX_LOOKAHEAD_BYTES = 1_500_000  # ~8s buffer limit, drops RAM by ~50-200MB per track

            while True:
                if self._current_video != videoId or self._playback_state == "stopped":
                    break

                if self._playback_state == "paused":
                    threading.Event().wait(0.1)
                    continue

                if not self._download_process or not self._download_process.stdout:
                    break

                # Memory optimization: pause reading from ffmpeg if lookahead buffer has plenty of audio
                if self._audio_device and self._audio_device.bytesAvailable() >= MAX_LOOKAHEAD_BYTES:
                    threading.Event().wait(0.06)
                    continue

                data = self._download_process.stdout.read(8192)
                if not data:
                    break

                if self._audio_device:
                    self._audio_device.feed(data)

                # Pre-buffer check before starting hardware sink
                if not started_playback:
                    current_bytes = self._audio_device.bytesAvailable() if self._audio_device else 0
                    if current_bytes >= prebuffer_target:
                        started_playback = True
                        self._set_state("playing")
                        self._set_stalled(False)
                        self._req_start_sink.emit()
                elif self._audio_stalled:
                    # If previously stalled waiting for stream chunks, resume once 0.5s buffered
                    current_bytes = self._audio_device.bytesAvailable() if self._audio_device else 0
                    if current_bytes >= 96000:
                        self._set_stalled(False)
                        self._req_start_sink.emit()

            # If stream reached EOF before prebuffer target (e.g. very short audio file)
            if not started_playback and self._current_video == videoId and self._playback_state != "stopped":
                started_playback = True
                self._set_state("playing")
                self._set_stalled(False)
                self._req_start_sink.emit()

            print("Stream finished buffering for:", videoId)
            if self._current_video == videoId and self._playback_state != "stopped":
                self._stream_finished_buffering = True
                # If audio buffer is already completely drained and sink is idle, complete now
                if self._audio_device and self._audio_device.bytesAvailable() == 0:
                    self._set_stalled(False)
                    self._set_state("stopped")
                    self.songFinished.emit(videoId)
        except Exception as e:
            print("Streaming error:", e)
            self._set_stalled(False)
            self._set_state("stopped")

    @Slot()
    def pause(self):
        if self._playback_state == "playing":
            if self._audio_sink:
                self._audio_sink.suspend()
            self._set_stalled(False)
            self._set_state("paused")

    @Slot()
    def resume(self):
        if self._playback_state == "paused":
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
        self._set_stalled(False)
        if self._current_video:
            self._last_video = self._current_video
        self._current_video = None
        if self._download_process:
            try:
                self._download_process.kill()
            except Exception:
                pass
            self._download_process = None
        if self._audio_device:
            self._audio_device.clear()

        if self._audio_sink:
            try:
                self._audio_sink.stop()
            except Exception:
                pass
            self._audio_sink = None

        self._audio_device = None

    def _set_state(self, new_state):
        if self._playback_state != new_state:
            self._playback_state = new_state
            self.playbackStateChanged.emit(new_state)

    @Slot(float)
    def volume_change(self, value):
        self._volume = max(0.0, min(1.0, float(value)))
        self.audio.setVolume(self._volume)
        if self._audio_sink:
            self._audio_sink.setVolume(self._volume)
        self.volumeChanged.emit(self._volume)

    @Slot(float)
    def set_volume(self, value):
        self.volume_change(value)
