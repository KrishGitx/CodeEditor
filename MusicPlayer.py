"""Compatibility shim: YT Music Player now lives in extensions/yt_music/player.py."""
from extensions.yt_music.player import AudioBuffer, MusicPlayer

__all__ = ["AudioBuffer", "MusicPlayer"]
