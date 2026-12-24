import importlib.util
import json
import os
import sys

_EXT_DIR = os.path.dirname(os.path.abspath(__file__))
_updater_instance = None
_ctx_ref = None
_player_instance = None


def _load_sibling_module(module_name: str, filename: str):
    path = os.path.join(_EXT_DIR, filename)
    spec = importlib.util.spec_from_file_location(module_name, path)
    if not spec or not spec.loader:
        raise ImportError(f"Could not load {path}")
    mod = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = mod
    spec.loader.exec_module(mod)
    return mod


def _read_manifest_version() -> str:
    manifest_path = os.path.join(_EXT_DIR, "extension.json")
    try:
        with open(manifest_path, "r", encoding="utf-8") as f:
            return str(json.load(f).get("version") or "1.0.0")
    except Exception:
        return "1.0.0"


def activate(ctx):
    global _updater_instance, _ctx_ref, _player_instance
    _ctx_ref = ctx
    manager = ctx._manager

    # Register extension preferences (Preferences -> Extensions -> YT Music Player)
    ctx.settings.register_setting(
        key="auto_update",
        title="Auto-Update Engine (yt-dlp & ytmusicapi)",
        type="boolean",
        default=True,
        description="Automatically check and upgrade yt-dlp[default] and ytmusicapi in the background.",
    )
    ctx.settings.register_setting(
        key="auto_update_on_error",
        title="Auto-Update on Playback Error",
        type="boolean",
        default=True,
        description="Automatically check for extractor updates when YouTube playback fails.",
    )
    ctx.settings.register_setting(
        key="update_interval_hours",
        title="Update Check Interval (Hours)",
        type="slider",
        default=24,
        options={"min": 1, "max": 168, "step": 1},
        description="How often to check PyPI (and optional update URL) for updates.",
    )
    ctx.settings.register_setting(
        key="extension_update_url",
        title="Remote Extension Update Manifest URL",
        type="string",
        default="",
        description="Optional HTTPS JSON manifest URL ({version, download_url}) to auto-update the YT Music extension itself.",
    )
    ctx.settings.register_setting(
        key="cookies_file",
        title="YouTube Cookies File (Optional)",
        type="string",
        default="",
        description="Optional path to a Netscape cookies.txt file. Defaults to ~/.pod/youtube_cookies.txt.",
    )
    ctx.settings.register_setting(
        key="soundcloud_fallback",
        title="SoundCloud Fallback",
        type="boolean",
        default=True,
        description="Automatically play tracks from SoundCloud (with a notification) if YouTube cannot stream them.",
    )

    player_mod = _load_sibling_module("pod_ext_yt_music_player", "player.py")
    updater_mod = _load_sibling_module("pod_ext_yt_music_updater", "updater.py")

    # Reuse existing MusicPlayer QObject if already bound to QML rootContext
    player = getattr(manager, "music_player", None)
    if player is None:
        player = player_mod.MusicPlayer()
        manager.music_player = player
        root_ctx = getattr(manager, "_qml_root_context", None)
        if root_ctx is not None:
            try:
                root_ctx.setContextProperty("musicPlayer", player)
            except Exception:
                pass
    _player_instance = player
    player.set_cookies_file_getter(lambda: str(ctx.settings.get("cookies_file", "") or "").strip())
    player.set_soundcloud_fallback_getter(lambda: bool(ctx.settings.get("soundcloud_fallback", True)))

    def _on_status(msg: str, busy: bool, versions: str):
        if _player_instance is not None and hasattr(_player_instance, "_set_update_status"):
            _player_instance._set_update_status(msg, busy, versions)

    def _on_notify(title: str, msg: str, level: str = "info"):
        icon = "alert" if level in ("warning", "error") else "disc"
        try:
            ctx.notifications.show(title, msg, icon=icon)
        except Exception as ex:
            print(f"[YT Music] Notification error ({ex}) -> {title}: {msg}")

    player.set_notifier(_on_notify)

    def _on_packages_updated(updated_pkgs):
        if _player_instance is None:
            return
        try:
            _player_instance.clear_stream_cache()
        except Exception:
            pass
        if "ytmusicapi" in updated_pkgs and hasattr(_player_instance, "reload_ytmusicapi"):
            try:
                _player_instance.reload_ytmusicapi()
            except Exception:
                pass

    def _on_extension_updated(new_ver: str):
        if hasattr(manager, "_reqReloadExtensions"):
            manager._reqReloadExtensions.emit()

    updater = updater_mod.YTMusicUpdater(
        extension_id="pod.yt_music",
        extension_version=_read_manifest_version(),
        user_extensions_dir=manager.user_extensions_dir,
        get_setting=lambda k, d=None: ctx.settings.get(k, d),
        on_status=_on_status,
        on_notify=_on_notify,
        on_packages_updated=_on_packages_updated,
        on_extension_updated=_on_extension_updated,
    )
    _updater_instance = updater
    player.set_updater(updater)
    updater.emit_current_status()
    updater.schedule_startup_check(delay_sec=20.0)

    # Register command palette command
    def _cmd_check_updates():
        started = updater.check_for_updates(reason="manual", force=True)
        return "Checking for YT Music updates..." if started else "Update check already running."

    manager.register_extension_command("pod.yt_music", "ytMusic.checkUpdates", _cmd_check_updates)


def deactivate(ctx):
    global _updater_instance, _ctx_ref, _player_instance
    if _updater_instance is not None:
        try:
            _updater_instance.stop()
        except Exception:
            pass
        _updater_instance = None
    if _player_instance is not None:
        try:
            _player_instance.set_updater(None)
            _player_instance.set_notifier(None)
            _player_instance.set_soundcloud_fallback_getter(None)
            _player_instance.stop()
        except Exception:
            pass
    _ctx_ref = None
