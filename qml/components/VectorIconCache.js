.pragma library

var _uriCache = {};
var _cacheCount = 0;
var MAX_CACHE = 512;

function _buildBody(n, s, sNoFill, f, c) {
    if (n === "file") {
        return "<path " + s + " d='M5 3h8.5L19 8.5V21H5z'/><path " + s + " d='M13.5 3v5.5H19'/>";
    } else if (n === "files" || n === "explorer") {
        return "<rect " + s + " x='8' y='3' width='11' height='14' rx='1'/><rect " + s + " x='4' y='7' width='11' height='14' rx='1'/>";
    } else if (n === "git" || n === "branch" || n === "source-control") {
        return "<circle " + s + " cx='8' cy='5.5' r='2.2'/><circle " + s + " cx='8' cy='18.5' r='2.2'/><circle " + s + " cx='16.5' cy='10.5' r='2.2'/><path " + s + " d='M8 7.7v8.6M8 15c0-3 3-4.5 6.3-4.5'/>";
    } else if (n === "folder" || n === "folder-closed") {
        return "<path " + sNoFill + " fill='" + c + "' fill-opacity='0.22' d='M3 6.5h6.5l2.5 2.5h9v11H3z'/>";
    } else if (n === "folder-open") {
        return "<path " + sNoFill + " fill='" + c + "' fill-opacity='0.18' d='M3 6.5h6.5l2 2.5h9.5v11H3z'/><path " + sNoFill + " fill='" + c + "' fill-opacity='0.28' d='M2.5 20l2-8.5h17l-2 8.5z'/>";
    } else if (n === "new-file") {
        return "<path " + s + " d='M4 3h10l5 5v6M4 3v18h9M17.5 15v6M14.5 18h6'/>";
    } else if (n === "new-folder") {
        return "<path " + s + " d='M3 6.5h6l2.5 2.5h9.5v5M3 6.5v14h10M17.5 15v6M14.5 18h6'/>";
    } else if (n === "refresh") {
        return "<path " + s + " d='M19 10a7 7 0 1 0 0 4'/><path " + s + " d='M16.5 5l3 4-4 1'/>";
    } else if (n === "play") {
        return "<polygon " + f + " points='6,4 20,12 6,20'/>";
    } else if (n === "pause") {
        return "<rect " + f + " x='6' y='4' width='4.2' height='16' rx='0.6'/><rect " + f + " x='13.8' y='4' width='4.2' height='16' rx='0.6'/>";
    } else if (n === "stop") {
        return "<rect " + f + " x='5' y='5' width='14' height='14' rx='1'/>";
    } else if (n === "next") {
        return "<polygon " + f + " points='4,4 14,12 4,20'/><rect " + f + " x='16' y='4' width='3.2' height='16'/>";
    } else if (n === "prev") {
        return "<polygon " + f + " points='20,4 10,12 20,20'/><rect " + f + " x='4.8' y='4' width='3.2' height='16'/>";
    } else if (n === "volume" || n === "volume-high") {
        return "<polygon " + f + " points='3,9 7,9 12,4 12,20 7,15 3,15'/><path " + s + " d='M15 8.5a5 5 0 0 1 0 7M18 5.5a9 9 0 0 1 0 13'/>";
    } else if (n === "mute" || n === "volume-mute") {
        return "<polygon " + f + " points='3,9 7,9 12,4 12,20 7,15 3,15'/><path " + s + " d='M15.5 9l5.5 6M21 9l-5.5 6'/>";
    } else if (n === "search") {
        return "<circle " + s + " cx='10.5' cy='10.5' r='6.2'/><path " + s + " d='M15.2 15.2L20.5 20.5'/>";
    } else if (n === "settings" || n === "gear") {
        return "<circle " + s + " cx='12' cy='12' r='3.2'/><path " + s + " d='M12 2.5v2.4M12 19.1v2.4M4.9 4.9l1.7 1.7M17.4 17.4l1.7 1.7M2.5 12h2.4M19.1 12h2.4M4.9 19.1l1.7-1.7M17.4 6.6l1.7-1.7'/><circle " + s + " cx='12' cy='12' r='6.8'/>";
    } else if (n === "split-horizontal" || n === "split" || n === "split-editor") {
        return "<rect " + s + " x='3' y='4' width='18' height='16' rx='1.2'/><path " + s + " d='M12 4v16'/>";
    } else if (n === "sparkles" || n === "ai") {
        return "<path " + f + " d='M12 3Q12 12 21 12Q12 12 12 21Q12 12 3 12Q12 12 12 3z'/><path " + f + " d='M19 3.5Q19 6 21.5 6Q19 6 19 8.5Q19 6 16.5 6Q19 6 19 3.5z'/>";
    } else if (n === "puzzle" || n === "extension" || n === "plugin") {
        return "<path " + s + " d='M4 5h5.5a2.3 2.3 0 1 1 5 0H20v5a2.3 2.3 0 1 1 0 4.6V20h-5.5a2.3 2.3 0 1 0-5 0H4v-5.4a2.3 2.3 0 1 0 0-4.6z'/>";
    } else if (n === "bolt" || n === "lightning" || n === "flash") {
        return "<polygon " + f + " points='13.2,2.5 4.8,12.8 11.4,12.8 10.2,21.5 19.2,10.6 12.8,10.6'/>";
    } else if (n === "download" || n === "install") {
        return "<path " + s + " d='M12 3.5v12M7.5 11l4.5 4.5 4.5-4.5M4 20h16'/>";
    } else if (n === "code" || n === "brackets" || n === "syntax") {
        return "<path " + s + " d='M8.5 7L3 12l5.5 5M15.5 7L21 12l-5.5 5M13.8 5l-3.6 14'/>";
    } else if (n === "terminal") {
        return "<rect " + s + " x='3' y='4' width='18' height='16' rx='1.5'/><path " + s + " d='M6.5 9l4 3-4 3M11.5 15h6'/>";
    } else if (n === "close" || n === "x") {
        return "<path " + s + " d='M5.5 5.5l13 13M18.5 5.5l-13 13'/>";
    } else if (n === "minimize" || n === "minus") {
        return "<path " + s + " d='M4.5 12h15'/>";
    } else if (n === "maximize") {
        return "<rect " + s + " x='4.5' y='4.5' width='15' height='15' rx='1'/>";
    } else if (n === "restore") {
        return "<rect " + s + " x='7.5' y='4' width='12.5' height='12.5' rx='1'/><rect " + s + " x='4' y='7.5' width='12.5' height='12.5' rx='1'/>";
    } else if (n === "chevron-right") {
        return "<path " + s + " d='M8.5 5l7 7-7 7'/>";
    } else if (n === "chevron-down") {
        return "<path " + s + " d='M5 8.5l7 7 7-7'/>";
    } else if (n === "check") {
        return "<path " + s + " d='M4.5 12.8l5 5.2L19.5 6.5'/>";
    } else if (n === "copy") {
        return "<rect " + s + " x='8' y='3.5' width='12' height='14' rx='1'/><path " + s + " d='M6.5 7.5H4v13h12.5V18'/>";
    } else if (n === "zen" || n === "focus") {
        return "<circle " + s + " cx='12' cy='12' r='7.8'/><circle " + f + " cx='12' cy='12' r='2.6'/>";
    } else if (n === "vinyl" || n === "record" || n === "disc") {
        return "<circle " + s + " cx='12' cy='12' r='9'/><circle " + s + " cx='12' cy='12' r='6.2'/><circle " + s + " cx='12' cy='12' r='3.2'/><circle " + f + " cx='12' cy='12' r='1.3'/>";
    } else if (n === "music") {
        return "<ellipse " + f + " cx='7.5' cy='17.5' rx='3' ry='2.1' transform='rotate(-15 7.5 17.5)'/><ellipse " + f + " cx='17' cy='15.5' rx='3' ry='2.1' transform='rotate(-15 17 15.5)'/><path " + s + " d='M10 17V6l9.5-2v11'/>";
    } else if (n === "undo") {
        return "<path " + s + " d='M6.5 10.5A7 7 0 1 1 12 20'/><path " + s + " d='M4.5 7.5l2 3.5 3.5-1.8'/>";
    } else if (n === "redo") {
        return "<path " + s + " d='M17.5 10.5A7 7 0 1 0 12 20'/><path " + s + " d='M19.5 7.5l-2 3.5-3.5-1.8'/>";
    } else if (n === "save") {
        return "<path " + s + " d='M4 4h12l4 4v12H4z'/><rect " + f + " x='7' y='4' width='7' height='5'/>";
    } else if (n === "keyboard") {
        return "<rect " + s + " x='2.5' y='5.5' width='19' height='13' rx='1.8'/><path " + f + " d='M5.5 8.5h2v2h-2zM9.5 8.5h2v2h-2zM13.5 8.5h2v2h-2zM17 8.5h1.8v2H17zM6 12.2h2v2H6zM10 12.2h2v2h-2zM14 12.2h2v2h-2zM7.5 15.4h9v1.5h-9z'/>";
    } else if (n === "info") {
        return "<circle " + s + " cx='12' cy='12' r='8.5'/><circle " + f + " cx='12' cy='8' r='1.1'/><path " + s + " d='M12 11.2v5.8'/>";
    } else if (n === "back" || n === "arrow-left") {
        return "<path " + s + " d='M19.5 12H4.5M10.5 6l-6 6 6 6'/>";
    } else if (n === "board" || n === "whiteboard") {
        return "<rect " + s + " x='3' y='4' width='18' height='11.5' rx='1'/><path " + s + " d='M2 15.5h20M7.5 15.5L4.5 21M16.5 15.5l3 5.5'/>";
    } else if (n === "hand" || n === "pan") {
        return "<path " + s + " d='M7 14l-2.5-2.5a1.4 1.4 0 0 1 2-2L8 11V5.5a1.3 1.3 0 1 1 2.6 0V10V3.8a1.3 1.3 0 1 1 2.6 0V10V4.6a1.3 1.3 0 1 1 2.6 0V11V6.8a1.3 1.3 0 1 1 2.6 0V14c0 4.5-2.5 6.8-6 6.8S7.5 18.5 7 14z'/>";
    } else if (n === "pencil" || n === "edit") {
        return "<path " + s + " d='M4.5 19.5l1.3-4.6L16.3 4.4l3.3 3.3L9.1 18.2zM14.2 6.5l3.3 3.3'/>";
    } else if (n === "text" || n === "type") {
        return "<path " + s + " d='M5 6h14M12 6v13M8.5 19h7'/>";
    } else if (n === "plus" || n === "add") {
        return "<path " + s + " d='M12 4.5v15M4.5 12h15'/>";
    } else if (n === "trash" || n === "bin") {
        return "<path " + s + " d='M4.5 6.5h15M9 6.5V4.2h6v2.3M6.5 6.5l1.2 13.5h8.6l1.2-13.5M10.5 10v6.5M13.5 10v6.5'/>";
    } else if (n === "todo" || n === "checklist") {
        return "<rect " + s + " x='3.8' y='3.8' width='16.4' height='16.4' rx='2.5'/><path " + s + " d='M7.2 12.5l3.4 3.4 6.2-7.2'/>";
    } else if (n === "image") {
        return "<rect " + s + " x='3.5' y='4.5' width='17' height='15' rx='1.8'/><path " + s + " d='M4.5 17.2l5-5.2 3.8 3.6 2.8-2.8 3.4 4.4'/>";
    } else if (n === "connect" || n === "link") {
        return "<circle " + s + " cx='6.8' cy='17.2' r='3'/><circle " + s + " cx='17.2' cy='6.8' r='3'/><path " + s + " d='M9 15l6-6'/>";
    } else if (n === "eraser") {
        return "<g transform='translate(12 12) rotate(-45)'><rect " + s + " x='-7.5' y='-4.2' width='15' height='8.4' rx='1'/><path " + s + " d='M0 -4.2v8.4'/></g>";
    } else if (n === "target" || n === "center") {
        return "<circle " + s + " cx='12' cy='12' r='6.8'/><circle " + f + " cx='12' cy='12' r='1.8'/><path " + s + " d='M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3'/>";
    } else if (n === "heart" || n === "like") {
        return "<path " + s + " d='M12 20C3 13.5 2 6.5 7 5.2c2.8-.7 4.4 1.3 5 2.8.6-1.5 2.2-3.5 5-2.8 5 1.3 4 8.3-5 14.8z'/>";
    } else if (n === "heart-filled" || n === "liked") {
        return "<path " + f + " d='M12 20C3 13.5 2 6.5 7 5.2c2.8-.7 4.4 1.3 5 2.8.6-1.5 2.2-3.5 5-2.8 5 1.3 4 8.3-5 14.8z'/>";
    } else if (n === "equalizer" || n === "waveform") {
        return "<rect " + f + " x='3' y='11' width='3' height='10' rx='0.6'/><rect " + f + " x='8' y='4' width='3' height='17' rx='0.6'/><rect " + f + " x='13' y='8.5' width='3' height='12.5' rx='0.6'/><rect " + f + " x='18' y='13.5' width='3' height='7.5' rx='0.6'/>";
    } else if (n === "file-code") {
        return "<path " + s + " d='M5 3h8.5L19 8.5V21H5z'/><path " + s + " d='M10.4 11L8 13.8l2.4 2.8M13.6 11l2.4 2.8-2.4 2.8'/>";
    } else if (n === "file-image") {
        return "<rect " + s + " x='3.5' y='4.5' width='17' height='15' rx='1.2'/><circle " + f + " cx='8.6' cy='9.2' r='1.8'/><path " + s + " d='M3.8 18.2l5.8-5.8 4.2 4.2 3-3 3.4 4.6'/>";
    } else if (n === "file-audio" || n === "file-music") {
        return "<path " + s + " d='M5 3h8.5L19 8.5V21H5z'/><circle " + f + " cx='10' cy='16.3' r='2'/><path " + s + " d='M12 16.3V10l4-1.3v3.5'/>";
    } else if (n === "file-binary" || n === "file-exe") {
        return "<rect " + s + " x='3.5' y='4.5' width='17' height='15' rx='1.2'/><path " + s + " d='M6.5 9.5l3.5 2.8-3.5 2.8M11 15h6'/>";
    } else if (n === "file-archive" || n === "file-zip") {
        return "<path " + s + " d='M5 3h8.5L19 8.5V21H5z'/><path " + f + " d='M10.8 5h2.2v1.6h-2.2zM10.8 8h2.2v1.6h-2.2zM10.8 11h2.2v1.6h-2.2zM10.8 14h2.2v1.6h-2.2z'/>";
    }
    return "<circle " + f + " cx='12' cy='12' r='4.2'/>";
}

function getIconUri(name, colorObj, size, strokeWidth) {
    var colStr = colorObj ? colorObj.toString() : "#94a3b8";
    var hex = (colStr.length === 9 && colStr.charAt(0) === "#") ? ("#" + colStr.substring(3)) : colStr;
    var alpha = (colorObj && colorObj.a !== undefined) ? Number(colorObj.a).toFixed(2) : "1.00";
    var sw = (strokeWidth > 0) ? (strokeWidth * (24.0 / Math.max(8, size || 16))).toFixed(2) : "1.35";
    var key = name + "|" + hex + "|" + alpha + "|" + sw;
    if (_uriCache[key]) return _uriCache[key];

    var enc = hex.replace("#", "%23");
    var opS = (alpha !== "1.00") ? (" stroke-opacity='" + alpha + "'") : "";
    var opF = (alpha !== "1.00") ? (" fill-opacity='" + alpha + "'") : "";
    var sBase = "stroke='" + enc + "' stroke-width='" + sw + "' stroke-linecap='round' stroke-linejoin='round'" + opS;
    var sAttr = sBase + " fill='none'";
    var fAttr = "fill='" + enc + "'" + opF;
    var uri = "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'>" + _buildBody(name, sAttr, sBase, fAttr, enc) + "</svg>";
    if (_cacheCount >= MAX_CACHE) {
        _uriCache = {};
        _cacheCount = 0;
    }
    _uriCache[key] = uri;
    _cacheCount++;
    return uri;
}
