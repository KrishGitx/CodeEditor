from ExtensionSDK import PODExtensionContext

_ctx = None
nm = 0.8


def activate(ctx: PODExtensionContext):
    global _ctx, nm
    _ctx = ctx

    ctx.shortcuts.register("Ctrl+Alt+C", say, "Toggle Volume Info")
    nm = ctx.audio.get_music_volume()
    ctx.notifications.show("Volume Control", f"Volume Control extension activated! Current volume: {int(round(nm * 100))}%")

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
        new_vol = min(1.0, curr_vol + 0.05)
        _ctx.audio.set_music_volume(new_vol)
        nm = new_vol
        print(f"[Volume Control] Scrolled UP -> Volume: {int(round(new_vol * 100))}%")
    elif dy < 0:
        new_vol = max(0.0, curr_vol - 0.05)
        _ctx.audio.set_music_volume(new_vol)
        nm = new_vol
        print(f"[Volume Control] Scrolled DOWN -> Volume: {int(round(new_vol * 100))}%")

def deactivate(ctx: PODExtensionContext):
    global _ctx
    _ctx = None
    print("[Volume Control] Extension deactivated.")

def say():
    global _ctx, nm
    if _ctx:
        curr_vol = _ctx.audio.get_music_volume()
        _ctx.notifications.show("Volume Control", f"Current Volume: {int(round(curr_vol * 100))}%")
        print(f"Custom extension shortcut triggered. Volume: {int(round(curr_vol * 100))}%")
