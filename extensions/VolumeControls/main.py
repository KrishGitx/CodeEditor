from ExtensionSDK import DGXExtensionContext

_ctx = None
nm = 50


def activate(ctx: DGXExtensionContext):
    global _ctx, nm
    _ctx = ctx

    ctx.shortcuts.register("Ctrl+Alt+C", say, "Toggle Volume Info")
    nm = ctx.audio.get_music_volume()
    ctx.notifications.show("Volume Control", f"Volume Control extension activated! Current volume: {nm}%")

    # Native ExtensionSDK mouse scroll hook (in-IDE by default; avoids global WH_MOUSE_LL lag)
    ctx.mouse.on_scroll(on_scroll)
    print("Volume Control extension: listening for mouse scroll...")

def on_scroll(x, y, dx, dy):
    """
    Callback triggered whenever a scroll event occurs.
    dy > 0 means scrolling UP (increase volume)
    dy < 0 means scrolling DOWN (decrease volume)
    """
    global _ctx, nm
    if not _ctx:
        return

    curr_vol = _ctx.audio.get_music_volume()
    if dy > 0:
        new_vol = min(100, curr_vol + 5)
        _ctx.audio.set_music_volume(new_vol)
        nm = new_vol
        print(f"[Volume Control] Scrolled UP -> Volume: {new_vol}%")
    elif dy < 0:
        new_vol = max(0, curr_vol - 5)
        _ctx.audio.set_music_volume(new_vol)
        nm = new_vol
        print(f"[Volume Control] Scrolled DOWN -> Volume: {new_vol}%")

def deactivate(ctx: DGXExtensionContext):
    global _ctx
    _ctx = None
    print("[Volume Control] Extension deactivated.")

def say():
    global _ctx, nm
    if _ctx:
        curr_vol = _ctx.audio.get_music_volume()
        _ctx.notifications.show("Volume Control", f"Current Volume: {curr_vol}%")
        print(f"Custom extension shortcut triggered. Volume: {curr_vol}%")
