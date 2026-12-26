import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "../components"

Rectangle {
    id: root

    property string playbackState: "stopped" // "playing", "paused", "stopped"
    property string currentTitle: "No Track Selected"
    property string currentArtist: "Ready to Play"
    property string currentVideoId: ""
    property string currentCoverUrl: ""
    property bool isAudioStalled: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.audioStalled !== undefined) ? musicPlayer.audioStalled : false
    property string playbackErrorText: ""
    property string streamSource: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.streamSource) ? musicPlayer.streamSource : ""
    property string streamNoticeText: ""
    property string updateStatusText: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.updateStatus) ? musicPlayer.updateStatus : ""
    property bool isUpdatingEngine: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.updateBusy) ? musicPlayer.updateBusy : false
    property string engineVersionsText: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.engineVersions) ? musicPlayer.engineVersions : ""
    property real currentVolume: 0.8
    property string viewMode: "search" // "player" or "search"
    property string activeCategory: "feed" // "feed", "liked", "playlists"
    property string playbackOrigin: "feed" // "feed", "search", "playlist", "liked"
    property bool showInfoCard: false
    property bool isCurrentLiked: false
    property var likedMap: ({})

    function _syncLikedMap(songs) {
        var nextMap = {};
        if (songs && songs.length > 0) {
            for (var i = 0; i < songs.length; i++) {
                var vid = songs[i] && songs[i].videoId ? songs[i].videoId : "";
                if (vid) nextMap[vid] = true;
            }
        }
        root.likedMap = nextMap;
    }

    // Playlists State
    property string selectedPlaylistId: ""
    property string selectedPlaylistName: ""
    property int selectedPlaylistTrackCount: 0
    property bool showImportBox: false
    property bool isImportingPlaylist: false
    property string importStatusText: ""
    property bool importSuccess: true
    property var songHistory: []
    property var activePlaylistTracks: []
    property bool _isAdvancingSong: false

    // Playback Progress Tracking (in seconds)
    property int currentPositionSec: 0
    property int totalDurationSec: 225 // 3m 45s default

    // Responsive layout check
    // readonly property bool isTallLayout (disabled to prevent stacking)

    signal closeRequested()

    color: theme ? theme.bgSidebar : "#181818"

    Component.onCompleted: {
        if (typeof settingsBackend !== "undefined" && settingsBackend) {
            var savedVol = settingsBackend.get_value("music_volume", "0.8");
            if (savedVol) {
                var v = parseFloat(savedVol);
                if (!isNaN(v)) {
                    if (v > 1.0) v = v / 100.0;
                    v = Math.max(0.0, Math.min(1.0, v));
                    root.currentVolume = v;
                    if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.set_volume) {
                        musicPlayer.set_volume(v);
                    }
                }
            }
        }
        if (typeof musicPlayer !== "undefined" && musicPlayer) {
            root.playbackState = musicPlayer.playbackState || "stopped";
            root.isAudioStalled = (musicPlayer.audioStalled !== undefined) ? musicPlayer.audioStalled : false;
            if (musicPlayer.get_liked_songs) {
                root._syncLikedMap(musicPlayer.get_liked_songs());
            }
            if (musicPlayer.currentVideoId) {
                root.currentVideoId = musicPlayer.currentVideoId;
                root.currentTitle = musicPlayer.currentTitle || "No Track Selected";
                root.currentArtist = musicPlayer.currentArtist || "Ready to Play";
                root.totalDurationSec = musicPlayer.currentDuration || 210;
                if (musicPlayer.get_position_sec) {
                    root.currentPositionSec = musicPlayer.get_position_sec();
                }
                root.isCurrentLiked = Boolean(root.likedMap[root.currentVideoId]) || (musicPlayer.is_liked ? musicPlayer.is_liked(root.currentVideoId) : false);
            }
        }
        root.loadPlaylists();
        root.loadRecommendations();
    }

    onCurrentVolumeChanged: {
        if (typeof settingsBackend !== "undefined" && settingsBackend) {
            settingsBackend.set_value("music_volume", "" + root.currentVolume);
        }
    }

    // Dreamy, Gloomy Animated Ambient Floating Gradient Background
    Item {
        anchors.fill: parent
        z: 0
        clip: true

        Canvas {
            id: dreamyBgCanvas
            anchors.fill: parent

            property real timePhase: 0.0

            function _rgba(c, fallbackHex, alpha) {
                var col = c ? Qt.color(c) : Qt.color(fallbackHex);
                var r = Math.round(Math.max(0, Math.min(1, col.r)) * 255);
                var g = Math.round(Math.max(0, Math.min(1, col.g)) * 255);
                var b = Math.round(Math.max(0, Math.min(1, col.b)) * 255);
                var a = Math.max(0, Math.min(1, alpha));
                return "rgba(" + r + "," + g + "," + b + "," + a.toFixed(3) + ")";
            }

            function _mixColor(c1, c2, t) {
                var a = Qt.color(c1);
                var b = Qt.color(c2);
                return Qt.rgba(
                    a.r + (b.r - a.r) * t,
                    a.g + (b.g - a.g) * t,
                    a.b + (b.b - a.b) * t,
                    1.0
                );
            }

            function _isLightSurface() {
                if (!theme || !theme.bgSidebar) return false;
                var c = Qt.color(theme.bgSidebar);
                var luma = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
                return luma > 0.52;
            }

            onVisibleChanged: {
                if (visible) dreamyBgCanvas.requestPaint();
            }

            Connections {
                target: root
                function onPlaybackStateChanged() {
                    if (root.visible) dreamyBgCanvas.requestPaint();
                }
            }

            Connections {
                target: (typeof theme !== "undefined" && theme) ? theme : null
                ignoreUnknownSignals: true
                function onCurrentThemeChanged() {
                    if (dreamyBgCanvas.visible) dreamyBgCanvas.requestPaint();
                }
                function onAccentChanged() {
                    if (dreamyBgCanvas.visible) dreamyBgCanvas.requestPaint();
                }
                function onBgSidebarChanged() {
                    if (dreamyBgCanvas.visible) dreamyBgCanvas.requestPaint();
                }
                function onSynFunctionChanged() {
                    if (dreamyBgCanvas.visible) dreamyBgCanvas.requestPaint();
                }
            }

            Timer {
                interval: 40
                running: root.playbackState === "playing" && root.visible && Qt.application.state === Qt.ApplicationActive
                repeat: true
                onTriggered: {
                    dreamyBgCanvas.timePhase += 0.007; // ultra-smooth, slow dreamy breathing speed
                    dreamyBgCanvas.requestPaint();
                }
            }

            onPaint: {
                var ctx = getContext("2d");
                ctx.reset();
                ctx.clearRect(0, 0, width, height);

                var isLight = dreamyBgCanvas._isLightSurface();
                var baseColor = (theme && theme.bgSidebar) ? theme.bgSidebar : "#121018";
                var orb1Color = (theme && theme.accent) ? theme.accent : "#701a75";
                var orb2Color = (theme && theme.synFunction) ? theme.synFunction : ((theme && theme.accentHover) ? theme.accentHover : "#0891b2");
                var orb3Color = (theme && theme.synType) ? theme.synType : ((theme && theme.accentActive) ? theme.accentActive : "#4338ca");
                var orb1Mid = dreamyBgCanvas._mixColor(orb1Color, baseColor, isLight ? 0.35 : 0.45);
                var orb2Mid = dreamyBgCanvas._mixColor(orb2Color, baseColor, isLight ? 0.40 : 0.50);

                // Base vertical gradient: transparent at top -> subtle theme surface depth at bottom
                var baseGrad = ctx.createLinearGradient(0, 0, 0, height);
                baseGrad.addColorStop(0.0, "rgba(0,0,0,0)");
                baseGrad.addColorStop(0.25, "rgba(0,0,0,0)");
                baseGrad.addColorStop(0.6, dreamyBgCanvas._rgba(baseColor, "#150d24", isLight ? 0.22 : 0.38));
                baseGrad.addColorStop(1.0, dreamyBgCanvas._rgba(baseColor, "#0c0817", isLight ? 0.38 : 0.62));
                ctx.fillStyle = baseGrad;
                ctx.fillRect(0, 0, width, height);

                // Floating Glowing Ambient Aurora Orbs (slow organic floating motion)
                var p = dreamyBgCanvas.timePhase;

                // Orb 1: Primary theme accent aura behind vinyl & controls
                var orb1X = width * (0.4 + 0.3 * Math.sin(p * 0.8));
                var orb1Y = height * (0.65 + 0.18 * Math.cos(p * 0.6));
                var orb1R = Math.max(140, width * 0.85);

                var grad1 = ctx.createRadialGradient(orb1X, orb1Y, 15, orb1X, orb1Y, orb1R);
                grad1.addColorStop(0.0, dreamyBgCanvas._rgba(orb1Color, "#701a75", isLight ? 0.28 : 0.42));
                grad1.addColorStop(0.45, dreamyBgCanvas._rgba(orb1Mid, "#3b0764", isLight ? 0.14 : 0.24));
                grad1.addColorStop(1.0, "rgba(0,0,0,0)");
                ctx.fillStyle = grad1;
                ctx.beginPath();
                ctx.arc(orb1X, orb1Y, orb1R, 0, Math.PI * 2);
                ctx.fill();

                // Orb 2: Secondary complementary theme glow
                var orb2X = width * (0.6 - 0.28 * Math.cos(p * 0.7));
                var orb2Y = height * (0.78 + 0.14 * Math.sin(p * 0.9));
                var orb2R = Math.max(150, width * 0.9);

                var grad2 = ctx.createRadialGradient(orb2X, orb2Y, 15, orb2X, orb2Y, orb2R);
                grad2.addColorStop(0.0, dreamyBgCanvas._rgba(orb2Color, "#0891b2", isLight ? 0.24 : 0.34));
                grad2.addColorStop(0.5, dreamyBgCanvas._rgba(orb2Mid, "#155e75", isLight ? 0.12 : 0.18));
                grad2.addColorStop(1.0, "rgba(0,0,0,0)");
                ctx.fillStyle = grad2;
                ctx.beginPath();
                ctx.arc(orb2X, orb2Y, orb2R, 0, Math.PI * 2);
                ctx.fill();

                // Orb 3: Soft subtle bottom theme-type glow
                var orb3X = width * 0.5;
                var orb3Y = height * 0.92;
                var orb3R = width * 0.8;
                var grad3 = ctx.createRadialGradient(orb3X, orb3Y, 10, orb3X, orb3Y, orb3R);
                grad3.addColorStop(0.0, dreamyBgCanvas._rgba(orb3Color, "#4338ca", isLight ? 0.18 : 0.26));
                grad3.addColorStop(1.0, "rgba(0,0,0,0)");
                ctx.fillStyle = grad3;
                ctx.beginPath();
                ctx.arc(orb3X, orb3Y, orb3R, 0, Math.PI * 2);
                ctx.fill();
            }
        }
    }

    Timer {
        id: playbackTimer
        interval: 500
        running: (root.playbackState === "playing") && !root.isAudioStalled
        repeat: true
        onTriggered: {
            if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.get_position_sec) {
                var pos = musicPlayer.get_position_sec();
                if (pos >= 0) {
                    root.currentPositionSec = pos;
                    return;
                }
            }
            if (root.currentPositionSec < root.totalDurationSec) {
                root.currentPositionSec += 1;
            }
        }
    }

    function formatTime(sec) {
        var m = Math.floor(sec / 60);
        var s = sec % 60;
        return (m < 10 ? "0" + m : m) + ":" + (s < 10 ? "0" + s : s);
    }

    ListModel {
        id: songListModel
    }

    ListModel {
        id: playlistsModel
    }

    ListModel {
        id: playlistTracksModel
    }

    Timer {
        id: advanceDebounceTimer
        interval: 1200
        repeat: false
        onTriggered: root._isAdvancingSong = false
    }

    Connections {
        target: typeof musicPlayer !== "undefined" ? musicPlayer : null
        ignoreUnknownSignals: true

        function onPlaylistsChanged(playlists) {
            playlistsModel.clear();
            if (playlists && playlists.length > 0) {
                for (var i = 0; i < playlists.length; i++) {
                    playlistsModel.append(playlists[i]);
                }
            }
        }

        function onPlaylistImportStarted(url) {
            root.isImportingPlaylist = true;
            root.importStatusText = "Fetching playlist from YouTube...";
            root.importSuccess = true;
        }

        function onPlaylistImportCompleted(success, msg, pl) {
            root.isImportingPlaylist = false;
            root.importStatusText = msg;
            root.importSuccess = success;
            if (success && pl && pl.id) {
                root.openPlaylist(pl.id, pl.name, pl.trackCount);
                root.showImportBox = false;
            }
        }

        function onSearchResults(songs) {
            if (root.activeCategory !== "feed" && root.activeCategory !== "search") return;
            songListModel.clear();
            if (!songs || songs.length === 0) return;
            for (var i = 0; i < songs.length; i++) {
                songListModel.append(songs[i]);
            }
        }

        function onLikedSongsChanged(songs) {
            root._syncLikedMap(songs);
            if (root.currentVideoId) {
                root.isCurrentLiked = Boolean(root.likedMap[root.currentVideoId]);
            }
            if (root.activeCategory === "liked") {
                songListModel.clear();
                if (songs && songs.length > 0) {
                    for (var i = 0; i < songs.length; i++) {
                        songListModel.append(songs[i]);
                    }
                }
            }
        }

        function onRecommendationsReady(songs) {
            if (root.activeCategory === "feed" || root.activeCategory === "recommended") {
                if (musicSearchInput.text.trim().length === 0) {
                    songListModel.clear();
                    if (songs && songs.length > 0) {
                        for (var i = 0; i < songs.length; i++) {
                            songListModel.append(songs[i]);
                        }
                    }
                }
            }
        }

        function onPlaybackStateChanged(state) {
            root.playbackState = state;
            if (state === "playing") {
                root.playbackErrorText = "";
                playbackTimer.restart();
            } else if (state === "loading") {
                root.playbackErrorText = "";
            }
        }

        function onAudioStalledChanged(stalled) {
            root.isAudioStalled = stalled;
        }

        function onPlaybackError(err) {
            root.playbackErrorText = err || "";
        }

        function onStreamSourceChanged(src) {
            root.streamSource = src || "";
            if (src !== "soundcloud") {
                root.streamNoticeText = "";
            }
        }

        function onPlaybackNotice(title, msg) {
            root.streamNoticeText = msg || title || "";
        }

        function onUpdateStatusChanged(status, busy, versions) {
            root.updateStatusText = status || "";
            root.isUpdatingEngine = Boolean(busy);
            if (versions) root.engineVersionsText = versions;
        }

        function onCurrentSongChanged(title, artist, videoId, duration) {
            var isSameSong = Boolean(root.currentVideoId && root.currentVideoId === videoId);
            var isPlaceholder = Boolean(title && title.indexOf("Track ") === 0);
            var hasRealLocal = Boolean(isSameSong && root.currentTitle && root.currentTitle !== "No Track Selected" && root.currentTitle.indexOf("Track ") !== 0);
            if (!isPlaceholder || !hasRealLocal) {
                root.currentTitle = title;
                root.currentArtist = artist;
            }
            root.currentVideoId = videoId;
            root.totalDurationSec = duration || 210;
            if (!isSameSong) {
                root.currentPositionSec = 0;
            }
            root.viewMode = "player";
            if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.is_liked) {
                root.isCurrentLiked = musicPlayer.is_liked(videoId);
            }
            if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.coverUrl) {
                root.currentCoverUrl = musicPlayer.coverUrl;
            } else if (!hasRealLocal) {
                root.currentCoverUrl = "";
            }
        }

        function onCoverUrlChanged(url) {
            if (url) {
                root.currentCoverUrl = url;
            }
        }

        function onSongFinished(videoId) {
            root.playNextSong();
        }

        function onVolumeChanged(vol) {
            root.currentVolume = vol;
            volumeKnob.value = vol;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // =====================================================================
        // 1. HEADER (Back <, Title / Search Box, Close X)
        // =====================================================================
        Rectangle {
            Layout.fillWidth: true
            height: 34
            color: theme ? theme.bgHeader : "#181818"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 6

                // Header Title
                Text {
                    text: root.viewMode === "player" ? (root.currentTitle ? root.currentTitle : "Now Playing") : "Search Songs"
                    color: theme ? theme.textBright : "#ffffff"
                    font.pixelSize: 11
                    font.bold: true
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }

                // Check & Apply YT Music Updates Button
                Rectangle {
                    width: 22
                    height: 22
                    radius: (theme && theme.currentTheme === "glass") ? 5 : 3
                    visible: typeof musicPlayer !== "undefined" && musicPlayer
                    color: updateMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        id: updateIcon
                        anchors.centerIn: parent
                        name: "refresh"
                        size: 11
                        color: root.isUpdatingEngine ? (theme ? (theme.accent || "#38bdf8") : "#38bdf8") : (theme ? theme.textSecondary : "#858585")

                        RotationAnimation on rotation {
                            from: 0
                            to: 360
                            duration: 900
                            loops: Animation.Infinite
                            running: root.isUpdatingEngine && root.visible
                        }
                    }

                    ToolTip.visible: updateMa.containsMouse
                    ToolTip.text: {
                        var head = root.isUpdatingEngine ? "Updating YT Music..." : "Check YT Music Updates";
                        var parts = [head];
                        if (root.updateStatusText) parts.push(root.updateStatusText);
                        if (root.engineVersionsText) parts.push(root.engineVersionsText);
                        return parts.join("\n");
                    }

                    MouseArea {
                        id: updateMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: !root.isUpdatingEngine
                        onClicked: {
                            if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.check_for_updates) {
                                musicPlayer.check_for_updates();
                            }
                        }
                    }
                }

                // View Mode Toggle (Disc for player, Search for song search)
                Rectangle {
                    width: 22
                    height: 22
                    radius: (theme && theme.currentTheme === "glass") ? 5 : 3
                    color: modeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                    visible: true

                    VectorIcon {
                        anchors.centerIn: parent
                        name: root.viewMode === "player" ? "search" : "disc"
                        size: 11
                        color: theme ? theme.textSecondary : "#858585"
                    }

                    ToolTip.visible: modeMa.containsMouse
                    ToolTip.text: root.viewMode === "player" ? "Search Songs" : "Now Playing"

                    MouseArea {
                        id: modeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.viewMode = (root.viewMode === "player") ? "search" : "player";
                        }
                    }
                }

                // Close Button (x)
                Rectangle {
                    width: 22
                    height: 22
                    radius: (theme && theme.currentTheme === "glass") ? 5 : 3
                    color: closeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: "close"
                        size: 9
                        color: theme ? theme.textSecondary : "#858585"
                    }

                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closeRequested()
                    }
                }
            }
        }

        // Header Divider
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: theme ? theme.borderSubtle : "#282828"
        }

        // =====================================================================
        // 2. NOW PLAYING HERO SECTION (Featured Vinyl + Progress Bar + Controls)
        // =====================================================================
        Rectangle {
            id: playerHeroSection
            Layout.fillWidth: true
            Layout.preferredHeight: (root.viewMode === "player") ? -1 : 0
            Layout.fillHeight: (root.viewMode === "player")
            visible: (root.viewMode === "player")
            color: "transparent"
            clip: true

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                anchors.topMargin: 8
                anchors.bottomMargin: 12
                spacing: 8

                // Top Atmosphere Spacer: absorbs tall panel height without AI panel and keeps CD down
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 8
                }

                // Center Spinning Vinyl Record (Kept down near track title and controls)
                Item {
                    id: vinylContainer
                    Layout.fillWidth: true
                    Layout.preferredHeight: heroVinyl.size + 14
                    Layout.alignment: Qt.AlignHCenter

                    VinylRecord {
                        id: heroVinyl
                        anchors.centerIn: parent
                        size: Math.min(156, Math.max(96, playerHeroSection.height > 520 ? 148 : (playerHeroSection.height > 380 ? 128 : 100)))
                        isPlaying: (root.playbackState === "playing") && !root.isAudioStalled
                        trackTitle: root.currentTitle
                        trackArtist: root.currentArtist
                        coverUrl: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.coverUrl) ? musicPlayer.coverUrl : (root.currentCoverUrl || "")
                    }
                }

                // Track Title & Artist Labels
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: root.currentTitle
                        color: theme ? theme.textBright : "#ffffff"
                        font.pixelSize: 12
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }

                    Text {
                        text: root.currentArtist
                        color: theme ? theme.textSecondary : "#858585"
                        font.pixelSize: 10
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }

                // Audio Frequency Style Gradient Visualizer & Progress Tracker
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    // Frequency Equalizer Wave Canvas with Radiant Gradient
                    Rectangle {
                        id: freqBox
                        Layout.fillWidth: true
                        height: 38
                        radius: 4
                        color: theme ? theme.bgSurface : "#202022"
                        border.color: theme ? theme.borderSubtle : "#282828"
                        border.width: 1
                        clip: true

                        Canvas {
                            id: freqCanvas
                            anchors.fill: parent
                            anchors.margins: 4
                            renderTarget: Canvas.Image

                            property real phase: 0.0
                            property bool isPlaying: (root.playbackState === "playing") && !root.isAudioStalled

                            onIsPlayingChanged: {
                                freqCanvas.requestPaint();
                            }

                            Timer {
                                interval: 40
                                running: freqCanvas.isPlaying && root.viewMode === "player" && root.visible && Qt.application.state === Qt.ApplicationActive
                                repeat: true
                                onTriggered: {
                                    freqCanvas.phase += 0.15;
                                    freqCanvas.requestPaint();
                                }
                            }

                            onPaint: {
                                var ctx = getContext("2d");
                                ctx.reset();
                                ctx.clearRect(0, 0, width, height);

                                var barCount = 28;
                                var barSpacing = 2.5;
                                var totalSpacing = (barCount - 1) * barSpacing;
                                var barWidth = Math.max(2, (width - totalSpacing) / barCount);

                                var grad = ctx.createLinearGradient(0, 0, 0, height);
                                grad.addColorStop(0.0, "#4ec9b0"); // Teal/Cyan
                                grad.addColorStop(0.5, "#0078d4"); // Electric Blue
                                grad.addColorStop(1.0, "#a855f7"); // Vibrant Purple

                                ctx.fillStyle = grad;

                                var progressRatio = root.totalDurationSec > 0 ? (root.currentPositionSec / root.totalDurationSec) : 0;

                                for (var i = 0; i < barCount; i++) {
                                    var x = i * (barWidth + barSpacing);
                                    var baseFactor = Math.sin((i / barCount) * Math.PI); // arch curve

                                    var h = 4;
                                    if (freqCanvas.isPlaying) {
                                        var wave1 = Math.sin(freqCanvas.phase + i * 0.4);
                                        var wave2 = Math.cos(freqCanvas.phase * 0.7 + i * 0.6);
                                        var norm = (wave1 + wave2 + 2) / 4; // 0 to 1
                                        h = Math.max(4, (height - 4) * baseFactor * norm);
                                    } else {
                                        h = Math.max(4, (height * 0.35) * baseFactor);
                                    }

                                    var y = height - h;
                                    ctx.beginPath();
                                    ctx.rect(x, y, barWidth, h);
                                    ctx.fill();
                                }

                                // Subtle Progress Line at bottom
                                ctx.fillStyle = "#ffffff30";
                                ctx.fillRect(0, height - 1.5, width, 1.5);
                                ctx.fillStyle = theme ? (theme.accent || "#0078d4") : "#0078d4";
                                ctx.fillRect(0, height - 1.5, width * progressRatio, 1.5);
                            }
                        }
                    }

                    // Duration Timestamps (e.g. 01:24 / 03:45) & Playing Indicator
                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: root.formatTime(root.currentPositionSec)
                            color: theme ? theme.textSecondary : "#94a3b8"
                            font.pixelSize: 9
                            font.bold: true
                            font.family: theme ? theme.fontFamilyMono : "monospace"
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: root.playbackErrorText.length > 0 ? "PLAYBACK ERROR" : (root.playbackState === "loading" ? "LOADING STREAM..." : (root.isAudioStalled ? "BUFFERING AUDIO..." : (root.streamSource === "soundcloud" ? "USING SOUNDCLOUD" : (root.playbackOrigin === "search" ? "✦ SMART SIMILAR AUTOPLAY" : (root.playbackState === "playing" ? "FREQUENCY EQ ON" : "STUDIO OFF")))))
                            color: root.playbackErrorText.length > 0 ? "#ef4444" : (root.playbackState === "loading" ? (theme ? (theme.accent || "#38bdf8") : "#38bdf8") : (root.isAudioStalled ? "#f59e0b" : (root.streamSource === "soundcloud" ? "#f97316" : (root.playbackOrigin === "search" ? (theme ? (theme.accent || "#38bdf8") : "#38bdf8") : (root.playbackState === "playing" ? (theme ? (theme.successMuted || "#5e817a") : "#5e817a") : (theme ? theme.textMuted : "#656565"))))))
                            font.pixelSize: 8
                            font.bold: true
                            font.letterSpacing: 0.5
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: root.formatTime(root.totalDurationSec)
                            color: theme ? theme.textMuted : "#656565"
                            font.pixelSize: 9
                            font.family: theme ? theme.fontFamilyMono : "monospace"
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.playbackErrorText.length === 0 && root.streamSource === "soundcloud" && root.streamNoticeText.length > 0
                        text: root.streamNoticeText
                        color: "#fb923c"
                        font.pixelSize: 9
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.playbackErrorText.length > 0
                        text: root.playbackErrorText
                        color: "#f87171"
                        font.pixelSize: 9
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        ToolTip.visible: errMa.containsMouse
                        ToolTip.text: root.playbackErrorText

                        MouseArea {
                            id: errMa
                            anchors.fill: parent
                            hoverEnabled: true
                        }
                    }
                }

                // Playback Controls Row (Prev, Play/Pause, Next, Stop, Rotary Volume, Info ⓘ)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    // Previous Track Button
                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: prevMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                        border.color: theme ? theme.borderNormal : "#333333"
                        border.width: 1

                        VectorIcon {
                            anchors.centerIn: parent
                            name: "undo"
                            size: 10
                            color: theme ? theme.textSecondary : "#858585"
                        }

                        ToolTip.visible: prevMa.containsMouse
                        ToolTip.text: "Previous Track"

                        MouseArea {
                            id: prevMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.playPrevSong()
                        }
                    }

                    // Play/Pause Button
                    Rectangle {
                        width: 32
                        height: 32
                        radius: 16
                        color: playMa.containsMouse ? (theme ? (theme.accentHover || "#106ebe") : "#106ebe") : (theme ? (theme.accent || "#0078d4") : "#0078d4")

                        VectorIcon {
                            anchors.centerIn: parent
                            name: root.playbackState === "playing" ? "pause" : "play"
                            size: 13
                            color: "#ffffff"
                        }

                        MouseArea {
                            id: playMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.togglePlayPause()
                        }
                    }

                    // Next Track Button
                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: nextMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                        border.color: theme ? theme.borderNormal : "#333333"
                        border.width: 1

                        VectorIcon {
                            anchors.centerIn: parent
                            name: "redo"
                            size: 10
                            color: theme ? theme.textSecondary : "#858585"
                        }

                        ToolTip.visible: nextMa.containsMouse
                        ToolTip.text: "Next Track"

                        MouseArea {
                            id: nextMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.playNextSong()
                        }
                    }

                    // Stop Button
                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: stopMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                        border.color: theme ? theme.borderNormal : "#333333"
                        border.width: 1

                        VectorIcon {
                            anchors.centerIn: parent
                            name: "stop"
                            size: 10
                            color: theme ? theme.textSecondary : "#858585"
                        }

                        MouseArea {
                            id: stopMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.stopPlayback()
                        }
                    }

                    // Like / Love Button
                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: likeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                        border.color: root.isCurrentLiked ? "#9e4a57" : (theme ? theme.borderNormal : "#333333")
                        border.width: 1

                        VectorIcon {
                            anchors.centerIn: parent
                            name: root.isCurrentLiked ? "heart-filled" : "heart"
                            size: 11
                            color: root.isCurrentLiked ? "#b85d6e" : (theme ? theme.textSecondary : "#858585")
                        }

                        ToolTip.visible: likeMa.containsMouse
                        ToolTip.text: root.isCurrentLiked ? "Liked Song (Click to Unlike)" : "Like Song"

                        MouseArea {
                            id: likeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleCurrentLike()
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Rotary Volume Knob
                    VolumeKnob {
                        id: volumeKnob
                        size: 32
                        value: root.currentVolume
                        onMoved: function(val) {
                            root.setVolume(val);
                        }
                    }

                    // Info Button (ⓘ)
                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: (infoMa.containsMouse || root.showInfoCard) ? (theme ? theme.bgSurfaceActive : "#37373d") : "transparent"
                        border.color: root.showInfoCard ? (theme ? (theme.accent || "#0078d4") : "#0078d4") : (theme ? theme.borderNormal : "#333333")
                        border.width: 1

                        VectorIcon {
                            anchors.centerIn: parent
                            name: "info"
                            size: 12
                            color: root.showInfoCard ? (theme ? (theme.accent || "#0078d4") : "#0078d4") : (theme ? theme.textSecondary : "#858585")
                        }

                        MouseArea {
                            id: infoMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.showInfoCard = !root.showInfoCard
                        }
                    }
                }

                // Toggleable Track Info Card
                Rectangle {
                    Layout.fillWidth: true
                    height: root.showInfoCard ? 54 : 0
                    visible: height > 0
                    radius: 4
                    color: theme ? theme.bgSurface : "#252526"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1
                    clip: true

                    Column {
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 2

                        Text {
                            text: "Track: " + root.currentTitle
                            color: theme ? theme.textPrimary : "#cccccc"
                            font.pixelSize: 10
                            font.bold: true
                            elide: Text.ElideRight
                            width: parent.width
                        }

                        Text {
                            text: "Artist: " + root.currentArtist
                            color: theme ? theme.textSecondary : "#858585"
                            font.pixelSize: 9
                            elide: Text.ElideRight
                            width: parent.width
                        }

                        Text {
                            text: "Bitrate: 320 kbps (High Quality PCM Audio Sink)"
                            color: theme ? theme.textMuted : "#656565"
                            font.pixelSize: 8
                            elide: Text.ElideRight
                            width: parent.width
                        }
                    }

                    Behavior on height {
                        NumberAnimation { duration: 150 }
                    }
                }
            }
        }

        // Divider between Hero Player and Song List (when tall layout)
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: theme ? theme.borderSubtle : "#282828"
            visible: false
        }

        // =====================================================================
        // 3. SEARCH & TRACK LIST SECTION (Shown below player if tall, or as tab)
        // =====================================================================
        Rectangle {
            id: searchListSection
            Layout.fillWidth: true
            Layout.fillHeight: (root.viewMode === "search")
            visible: (root.viewMode === "search")
            color: "transparent"

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // Category Selector Bar (Feed / Liked / Playlists)
                Rectangle {
                    Layout.fillWidth: true
                    height: 26
                    color: theme ? theme.bgHeader : "#141414"

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 2
                        spacing: 0

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Row {
                                anchors.centerIn: parent
                                spacing: 4

                                VectorIcon {
                                    name: "sparkles"
                                    size: 9
                                    color: root.activeCategory === "feed" ? (theme ? (theme.accent || "#38bdf8") : "#38bdf8") : (theme ? theme.textMuted : "#888888")
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    text: "Feed"
                                    color: root.activeCategory === "feed" ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#888888")
                                    font.pixelSize: 10
                                    font.bold: root.activeCategory === "feed"
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.activeCategory = "feed";
                                    if (musicSearchInput.text.trim().length === 0) {
                                        root.loadRecommendations();
                                    } else {
                                        root.searchMusic();
                                    }
                                }
                            }
                        }

                        Text {
                            text: "|"
                            color: (theme && theme.textMuted) ? Qt.rgba(1, 1, 1, 0.22) : "#444444"
                            font.pixelSize: 11
                            Layout.alignment: Qt.AlignVCenter
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Row {
                                anchors.centerIn: parent
                                spacing: 4

                                VectorIcon {
                                    name: "heart-filled"
                                    size: 8
                                    color: root.activeCategory === "liked" ? "#b85d6e" : (theme ? theme.textMuted : "#888888")
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    text: "Liked"
                                    color: root.activeCategory === "liked" ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#888888")
                                    font.pixelSize: 10
                                    font.bold: root.activeCategory === "liked"
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.activeCategory = "liked";
                                    root.loadLikedSongs();
                                }
                            }
                        }

                        Text {
                            text: "|"
                            color: (theme && theme.textMuted) ? Qt.rgba(1, 1, 1, 0.22) : "#444444"
                            font.pixelSize: 11
                            Layout.alignment: Qt.AlignVCenter
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Row {
                                anchors.centerIn: parent
                                spacing: 4

                                VectorIcon {
                                    name: "disc"
                                    size: 8
                                    color: root.activeCategory === "playlists" ? (theme ? (theme.accent || "#38bdf8") : "#38bdf8") : (theme ? theme.textMuted : "#888888")
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    text: "Playlists"
                                    color: root.activeCategory === "playlists" ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#888888")
                                    font.pixelSize: 10
                                    font.bold: root.activeCategory === "playlists"
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.activeCategory = "playlists";
                                    root.loadPlaylists();
                                }
                            }
                        }
                    }
                }

                // Search Input Field (Always available directly inside Feed)
                Rectangle {
                    Layout.fillWidth: true
                    height: 28
                    radius: (theme && theme.currentTheme === "glass") ? 6 : (theme ? theme.radiusSm : 3)
                    color: theme ? theme.bgInput : "#1e1e1e"
                    border.color: musicSearchInput.activeFocus ? (theme ? theme.accent : "#0078d4") : ((theme && theme.currentTheme === "glass") ? "#38ffffff" : (theme ? theme.borderSubtle : "#282828"))
                    border.width: 1
                    visible: root.activeCategory === "feed"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6

                        VectorIcon {
                            name: "search"
                            size: 11
                            color: musicSearchInput.activeFocus ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                        }

                        TextInput {
                            id: musicSearchInput
                            Layout.fillWidth: true
                            verticalAlignment: TextInput.AlignVCenter
                            color: theme ? theme.textBright : "#ffffff"
                            font.pixelSize: 11
                            font.family: theme ? theme.fontFamilyUi : "sans-serif"
                            selectByMouse: true

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                text: "Search"
                                color: theme ? theme.textMuted : "#656565"
                                font.pixelSize: 11
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                visible: !musicSearchInput.text && !musicSearchInput.activeFocus
                            }

                            onAccepted: root.searchMusic()
                        }
                    }
                }

                // =============================================================
                // PLAYLISTS HEADER & IMPORT BOX (Visible in playlists category)
                // =============================================================
                Rectangle {
                    Layout.fillWidth: true
                    height: 28
                    color: theme ? theme.bgHeader : "#161616"
                    visible: root.activeCategory === "playlists" && root.selectedPlaylistId === ""

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6

                        Text {
                            text: "Your Playlists"
                            color: theme ? theme.textBright : "#ffffff"
                            font.pixelSize: 10
                            font.bold: true
                            Layout.fillWidth: true
                        }

                        // "+ Import YT" Button
                        Rectangle {
                            height: 20
                            width: importBtnRow.width + 12
                            radius: 3
                            color: importMa.containsMouse ? (theme ? (theme.accentHover || "#106ebe") : "#106ebe") : (theme ? (theme.accent || "#0078d4") : "#0078d4")

                            Row {
                                id: importBtnRow
                                anchors.centerIn: parent
                                spacing: 4

                                VectorIcon {
                                    name: "download"
                                    size: 9
                                    color: "#ffffff"
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    text: root.showImportBox ? "Cancel" : "+ Import YT"
                                    color: "#ffffff"
                                    font.pixelSize: 9
                                    font.bold: true
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: importMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.showImportBox = !root.showImportBox;
                                    if (root.showImportBox) {
                                        root.importStatusText = "";
                                    }
                                }
                            }
                        }
                    }
                }

                // Expandable Import Box
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: (root.showImportBox && root.activeCategory === "playlists" && root.selectedPlaylistId === "") ? importCol.implicitHeight + 14 : 0
                    visible: (root.activeCategory === "playlists" && root.selectedPlaylistId === "" && root.showImportBox)
                    color: theme ? theme.bgSurface : "#202022"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1
                    radius: 3
                    clip: true

                    ColumnLayout {
                        id: importCol
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 6

                        Text {
                            text: "Paste YouTube / YT Music Playlist Link:"
                            color: theme ? theme.textSecondary : "#94a3b8"
                            font.pixelSize: 9
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Rectangle {
                                Layout.fillWidth: true
                                height: 24
                                radius: 3
                                color: theme ? theme.bgInput : "#181818"
                                border.color: ytPlaylistInput.activeFocus ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderSubtle : "#333333")
                                border.width: 1

                                TextInput {
                                    id: ytPlaylistInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 10
                                    selectByMouse: true

                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        text: "https://youtube.com/playlist?list=..."
                                        color: theme ? theme.textMuted : "#666666"
                                        font.pixelSize: 9
                                        visible: !ytPlaylistInput.text && !ytPlaylistInput.activeFocus
                                    }

                                    onAccepted: {
                                        if (ytPlaylistInput.text.trim()) {
                                            root.importYoutubePlaylist(ytPlaylistInput.text.trim());
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                width: 54
                                height: 24
                                radius: 3
                                color: root.isImportingPlaylist ? "#555555" : (doImportMa.containsMouse ? (theme ? theme.accentHover : "#106ebe") : (theme ? theme.accent : "#0078d4"))
                                enabled: !root.isImportingPlaylist && ytPlaylistInput.text.trim().length > 0

                                Text {
                                    anchors.centerIn: parent
                                    text: root.isImportingPlaylist ? "..." : "Import"
                                    color: "#ffffff"
                                    font.pixelSize: 10
                                    font.bold: true
                                }

                                MouseArea {
                                    id: doImportMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (ytPlaylistInput.text.trim()) {
                                            root.importYoutubePlaylist(ytPlaylistInput.text.trim());
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            text: root.importStatusText
                            color: root.importSuccess ? (theme ? theme.accent : "#38bdf8") : "#ef4444"
                            font.pixelSize: 9
                            visible: root.importStatusText.length > 0
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }

                    Behavior on Layout.preferredHeight {
                        NumberAnimation { duration: 150 }
                    }
                }

                // Playlist Detail Header Bar
                Rectangle {
                    Layout.fillWidth: true
                    height: 30
                    color: theme ? theme.bgHeader : "#161616"
                    visible: root.activeCategory === "playlists" && root.selectedPlaylistId !== ""

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 8
                        spacing: 6

                        // Back Button
                        Rectangle {
                            width: 22
                            height: 22
                            radius: 3
                            color: backPlMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                            VectorIcon {
                                anchors.centerIn: parent
                                name: "arrow-left"
                                size: 10
                                color: theme ? theme.textSecondary : "#858585"
                            }

                            MouseArea {
                                id: backPlMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectedPlaylistId = ""
                            }
                        }

                        Text {
                            text: root.selectedPlaylistName
                            color: theme ? theme.textBright : "#ffffff"
                            font.pixelSize: 11
                            font.bold: true
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Text {
                            text: playlistTracksModel.count + " tracks"
                            color: theme ? theme.textMuted : "#888888"
                            font.pixelSize: 9
                        }

                        // Play All Button
                        Rectangle {
                            height: 20
                            width: 48
                            radius: 3
                            color: playAllMa.containsMouse ? (theme ? theme.accentHover : "#106ebe") : (theme ? theme.accent : "#0078d4")

                            Row {
                                anchors.centerIn: parent
                                spacing: 3

                                VectorIcon {
                                    name: "play"
                                    size: 8
                                    color: "#ffffff"
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    text: "Play"
                                    color: "#ffffff"
                                    font.pixelSize: 9
                                    font.bold: true
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: playAllMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.playPlaylistAll(root.selectedPlaylistId)
                            }
                        }
                    }
                }

                // =============================================================
                // MAIN CONTENT LIST CONTAINER (Search / Liked / Playlists)
                // =============================================================
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    // ---------------------------------------------------------
                    // 1. STANDARD SEARCH / LIKED / RECOMMENDED LIST
                    // ---------------------------------------------------------
                    Item {
                        anchors.fill: parent
                        visible: root.activeCategory !== "playlists"

                        // Empty state indicator
                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width - 24
                            height: 80
                            color: "transparent"
                            visible: songListModel.count === 0

                            Column {
                                anchors.centerIn: parent
                                spacing: 6

                                VectorIcon {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    name: root.activeCategory === "liked" ? "heart" : (root.activeCategory === "recommended" ? "sparkles" : "music")
                                    size: 18
                                    color: theme ? theme.textMuted : "#555555"
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.activeCategory === "liked" ? "No liked songs yet" : (root.activeCategory === "recommended" ? "Finding recommendations..." : "No songs yet")
                                    color: theme ? theme.textSecondary : "#888888"
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.activeCategory === "liked" ? "Click the heart button to save favorite tracks." : (root.activeCategory === "recommended" ? "Signals based on your loved tracks and artists." : "Type above to search online tracks.")
                                    color: theme ? theme.textMuted : "#666666"
                                    font.pixelSize: 9
                                }
                            }
                        }

                        ScrollView {
                            anchors.fill: parent
                            clip: true

                            ListView {
                                id: musicListView
                                anchors.fill: parent
                                model: songListModel
                                spacing: 1
                                boundsBehavior: Flickable.StopAtBounds

                                delegate: Rectangle {
                                    width: musicListView.width
                                    height: 36
                                    color: model.videoId === root.currentVideoId ? (theme ? theme.bgSelected : "#04395e") : (songMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 8

                                        Rectangle {
                                            width: 24
                                            height: 24
                                            radius: 3
                                            color: theme ? theme.bgSurface : "#202022"
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                source: (model.coverUrl && model.coverUrl.length > 0) ? model.coverUrl : ""
                                                sourceSize: Qt.size(96, 96)
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                cache: true
                                                visible: status === Image.Ready
                                            }

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: (model.videoId === root.currentVideoId && root.playbackState === "playing") ? "disc" : "play"
                                                size: 10
                                                color: model.videoId === root.currentVideoId ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                                                visible: !model.coverUrl || model.coverUrl.length === 0
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                text: model.title || "Track"
                                                color: model.videoId === root.currentVideoId ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                                font.pixelSize: 11
                                                font.bold: model.videoId === root.currentVideoId
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }

                                            Text {
                                                text: model.artist || "Artist"
                                                color: theme ? theme.textMuted : "#656565"
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }

                                        VectorIcon {
                                            name: "heart-filled"
                                            size: 9
                                            color: "#b85d6e"
                                            visible: Boolean(root.likedMap[model.videoId])
                                        }
                                    }

                                    MouseArea {
                                        id: songMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.playSong(model.videoId, model.title, model.artist, model.duration || 210, root.activeCategory);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------------------------------------------------
                    // 2. PLAYLISTS OVERVIEW LIST (When selectedPlaylistId === "")
                    // ---------------------------------------------------------
                    Item {
                        anchors.fill: parent
                        visible: root.activeCategory === "playlists" && root.selectedPlaylistId === ""

                        // Empty state indicator
                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width - 24
                            height: 90
                            color: "transparent"
                            visible: playlistsModel.count === 0

                            Column {
                                anchors.centerIn: parent
                                spacing: 6

                                VectorIcon {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    name: "disc"
                                    size: 20
                                    color: theme ? theme.textMuted : "#555555"
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "No playlists yet"
                                    color: theme ? theme.textSecondary : "#888888"
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "Click '+ Import YT' above and paste any YouTube playlist URL."
                                    color: theme ? theme.textMuted : "#666666"
                                    font.pixelSize: 9
                                }
                            }
                        }

                        ScrollView {
                            anchors.fill: parent
                            clip: true

                            ListView {
                                id: playlistsListView
                                anchors.fill: parent
                                model: playlistsModel
                                spacing: 2
                                boundsBehavior: Flickable.StopAtBounds

                                delegate: Rectangle {
                                    width: playlistsListView.width
                                    height: 44
                                    radius: 3
                                    color: plMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 8

                                        Rectangle {
                                            width: 32
                                            height: 32
                                            radius: 3
                                            color: theme ? theme.bgSurface : "#202022"
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                source: (model.coverUrl && model.coverUrl.length > 0) ? model.coverUrl : ""
                                                sourceSize: Qt.size(96, 96)
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                cache: true
                                                visible: status === Image.Ready
                                            }

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: "disc"
                                                size: 13
                                                color: theme ? (theme.accent || "#0078d4") : "#0078d4"
                                                visible: !model.coverUrl || model.coverUrl.length === 0
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                text: model.name || "Untitled Playlist"
                                                color: theme ? theme.textBright : "#ffffff"
                                                font.pixelSize: 11
                                                font.bold: true
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }

                                            Text {
                                                text: (model.trackCount || 0) + " tracks • YouTube Import"
                                                color: theme ? theme.textMuted : "#858585"
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }

                                        // Play Playlist Button
                                        Rectangle {
                                            width: 24
                                            height: 24
                                            radius: 12
                                            color: plPlayMa.containsMouse ? (theme ? theme.accentHover : "#106ebe") : (theme ? theme.accent : "#0078d4")

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: "play"
                                                size: 9
                                                color: "#ffffff"
                                            }

                                            ToolTip.visible: plPlayMa.containsMouse
                                            ToolTip.text: "Play Playlist"

                                            MouseArea {
                                                id: plPlayMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.openPlaylist(model.id, model.name, model.trackCount);
                                                    root.playPlaylistAll(model.id);
                                                }
                                            }
                                        }

                                        // Delete Playlist Button
                                        Rectangle {
                                            width: 20
                                            height: 20
                                            radius: 2
                                            color: plDelMa.containsMouse ? "#ef444430" : "transparent"

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: "close"
                                                size: 8
                                                color: plDelMa.containsMouse ? "#ef4444" : (theme ? theme.textMuted : "#666666")
                                            }

                                            ToolTip.visible: plDelMa.containsMouse
                                            ToolTip.text: "Delete Playlist"

                                            MouseArea {
                                                id: plDelMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.deletePlaylist(model.id)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: plMa
                                        anchors.fill: parent
                                        anchors.rightMargin: 52
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.openPlaylist(model.id, model.name, model.trackCount)
                                    }
                                }
                            }
                        }
                    }

                    // ---------------------------------------------------------
                    // 3. PLAYLIST TRACKS DETAIL LIST (When selectedPlaylistId !== "")
                    // ---------------------------------------------------------
                    Item {
                        anchors.fill: parent
                        visible: root.activeCategory === "playlists" && root.selectedPlaylistId !== ""

                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width - 24
                            height: 70
                            color: "transparent"
                            visible: playlistTracksModel.count === 0

                            Column {
                                anchors.centerIn: parent
                                spacing: 4

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "No tracks in this playlist"
                                    color: theme ? theme.textSecondary : "#888888"
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                            }
                        }

                        ScrollView {
                            anchors.fill: parent
                            clip: true

                            ListView {
                                id: playlistTracksListView
                                anchors.fill: parent
                                model: playlistTracksModel
                                spacing: 1
                                boundsBehavior: Flickable.StopAtBounds

                                delegate: Rectangle {
                                    width: playlistTracksListView.width
                                    height: 36
                                    color: model.videoId === root.currentVideoId ? (theme ? theme.bgSelected : "#04395e") : (trackMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 8

                                        Rectangle {
                                            width: 24
                                            height: 24
                                            radius: 3
                                            color: theme ? theme.bgSurface : "#202022"
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                source: (model.coverUrl && model.coverUrl.length > 0) ? model.coverUrl : ""
                                                sourceSize: Qt.size(96, 96)
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                cache: true
                                                visible: status === Image.Ready
                                            }

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: (model.videoId === root.currentVideoId && root.playbackState === "playing") ? "disc" : "play"
                                                size: 10
                                                color: model.videoId === root.currentVideoId ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                                                visible: !model.coverUrl || model.coverUrl.length === 0
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                text: model.title || "Track"
                                                color: model.videoId === root.currentVideoId ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                                font.pixelSize: 11
                                                font.bold: model.videoId === root.currentVideoId
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }

                                            Text {
                                                text: model.artist || "Artist"
                                                color: theme ? theme.textMuted : "#656565"
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }

                                        Text {
                                            text: model.durationText || ""
                                            color: theme ? theme.textMuted : "#666666"
                                            font.pixelSize: 9
                                            font.family: theme ? theme.fontFamilyMono : "monospace"
                                        }

                                        VectorIcon {
                                            name: "heart-filled"
                                            size: 9
                                            color: "#b85d6e"
                                            visible: Boolean(root.likedMap[model.videoId])
                                        }

                                        // Remove track from playlist button (x)
                                        Rectangle {
                                            width: 18
                                            height: 18
                                            radius: 2
                                            color: delTrackMa.containsMouse ? "#ef444430" : "transparent"

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: "close"
                                                size: 7
                                                color: delTrackMa.containsMouse ? "#ef4444" : (theme ? theme.textMuted : "#666666")
                                            }

                                            ToolTip.visible: delTrackMa.containsMouse
                                            ToolTip.text: "Remove from playlist"

                                            MouseArea {
                                                id: delTrackMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.removeTrackFromPlaylist(root.selectedPlaylistId, model.videoId)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: trackMa
                                        anchors.fill: parent
                                        anchors.rightMargin: 46
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            var tList = [];
                                            for (var i = 0; i < playlistTracksModel.count; i++) {
                                                tList.push(playlistTracksModel.get(i));
                                            }
                                            root.activePlaylistTracks = tList;
                                            root.playSong(model.videoId, model.title, model.artist, model.duration || 210, "playlist");
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Compact Now-Playing Bar at bottom of search view
                Rectangle {
                    Layout.fillWidth: true
                    height: (root.currentVideoId !== "") ? 42 : 0
                    visible: height > 0
                    color: theme ? theme.bgSurface : "#202022"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        // Mini Cover or Disc Icon
                        Rectangle {
                            width: 26
                            height: 26
                            radius: 13
                            color: theme ? theme.bgHeader : "#181818"
                            border.color: theme ? theme.borderNormal : "#333333"
                            border.width: 1

                            VectorIcon {
                                anchors.centerIn: parent
                                name: root.playbackState === "playing" ? "disc" : "music"
                                size: 12
                                color: theme ? (theme.accent || "#0078d4") : "#0078d4"
                            }
                        }

                        // Track title & artist
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                                text: root.currentTitle
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 10
                                font.bold: true
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            Text {
                                text: root.currentArtist
                                color: theme ? theme.textMuted : "#858585"
                                font.pixelSize: 9
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }

                        // Mini Play / Pause
                        Rectangle {
                            width: 24
                            height: 24
                            radius: 12
                            color: miniPlayMa.containsMouse ? (theme ? (theme.accentHover || "#106ebe") : "#106ebe") : (theme ? (theme.accent || "#0078d4") : "#0078d4")

                            VectorIcon {
                                anchors.centerIn: parent
                                name: root.playbackState === "playing" ? "pause" : "play"
                                size: 10
                                color: "#ffffff"
                            }

                            MouseArea {
                                id: miniPlayMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.togglePlayPause()
                            }
                        }

                        // Open Player View Button
                        Rectangle {
                            width: 24
                            height: 24
                            radius: 4
                            color: expandMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                            VectorIcon {
                                anchors.centerIn: parent
                                name: "disc"
                                size: 11
                                color: theme ? theme.textSecondary : "#858585"
                            }

                            ToolTip.visible: expandMa.containsMouse
                            ToolTip.text: "Open Vinyl Player"

                            MouseArea {
                                id: expandMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.viewMode = "player"
                            }
                        }
                    }

                    // Click area on bar to open full player
                    MouseArea {
                        anchors.fill: parent
                        anchors.rightMargin: 60
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.viewMode = "player"
                    }
                }
            }
        }
    }

    function toggleCurrentLike() {
        if (!root.currentVideoId) return;
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.toggle_like) {
            root.isCurrentLiked = musicPlayer.toggle_like(
                root.currentVideoId,
                root.currentTitle,
                root.currentArtist,
                root.totalDurationSec,
                root.currentCoverUrl
            );
        }
    }

    function loadLikedSongs() {
        songListModel.clear();
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.get_liked_songs) {
            var liked = musicPlayer.get_liked_songs();
            if (liked && liked.length > 0) {
                for (var i = 0; i < liked.length; i++) {
                    songListModel.append(liked[i]);
                }
            }
        }
    }

    function loadRecommendations() {
        songListModel.clear();
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.fetch_recommendations) {
            musicPlayer.fetch_recommendations();
        }
    }

    function loadPlaylists() {
        playlistsModel.clear();
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.get_playlists) {
            var pls = musicPlayer.get_playlists();
            if (pls && pls.length > 0) {
                for (var i = 0; i < pls.length; i++) {
                    playlistsModel.append(pls[i]);
                }
            }
        }
    }

    function openPlaylist(plId, plName, count) {
        root.selectedPlaylistId = plId;
        root.selectedPlaylistName = plName;
        root.selectedPlaylistTrackCount = count || 0;
        root.loadPlaylistTracks(plId);
    }

    function loadPlaylistTracks(plId) {
        playlistTracksModel.clear();
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.get_playlist_tracks) {
            var tracks = musicPlayer.get_playlist_tracks(plId);
            if (tracks && tracks.length > 0) {
                for (var i = 0; i < tracks.length; i++) {
                    playlistTracksModel.append(tracks[i]);
                }
            }
        }
    }

    function deletePlaylist(plId) {
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.delete_playlist) {
            musicPlayer.delete_playlist(plId);
        }
        if (root.selectedPlaylistId === plId) {
            root.selectedPlaylistId = "";
        }
        root.loadPlaylists();
        root.loadRecommendations();
    }

    function removeTrackFromPlaylist(plId, videoId) {
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.remove_track_from_playlist) {
            musicPlayer.remove_track_from_playlist(plId, videoId);
        }
        root.loadPlaylistTracks(plId);
        root.loadPlaylists();
        root.loadRecommendations();
    }

    function importYoutubePlaylist(url) {
        var u = (url || "").trim();
        if (!u) return;
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.import_youtube_playlist) {
            musicPlayer.import_youtube_playlist(u);
        }
    }

    function playPlaylistAll(plId) {
        if (playlistTracksModel.count > 0) {
            var tList = [];
            for (var i = 0; i < playlistTracksModel.count; i++) {
                tList.push(playlistTracksModel.get(i));
            }
            root.activePlaylistTracks = tList;
            var first = playlistTracksModel.get(0);
            root.playSong(first.videoId, first.title, first.artist, first.duration || 210, "playlist");
        }
    }

    function searchMusic() {
        var q = musicSearchInput.text.trim();
        if (!q) return;
        var ytMatch = q.match(/(?:https?:\/\/)?(?:(?:www|m|music)\.)?(?:youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|live\/|embed\/)|youtu\.be\/)([A-Za-z0-9_-]{11})/i);
        if (ytMatch && ytMatch[1]) {
            root.playSong(ytMatch[1], "", "", 0, "search");
            return;
        }
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.search_music) {
            musicPlayer.search_music(q);
        }
    }

    function playSong(vid, title, artist, dur, origin) {
        if (!vid || typeof vid !== "string") {
            return;
        }
        if (origin) {
            root.playbackOrigin = origin;
        }
        root.currentVideoId = String(vid);
        root.currentTitle = title || "Track";
        root.currentArtist = artist || "Artist";
        root.totalDurationSec = dur || 210;
        root.currentPositionSec = 0;
        root.currentCoverUrl = "";
        root.viewMode = "player";
        root.playbackState = "loading";
        root.playbackErrorText = "";
        root.streamSource = "";
        root.streamNoticeText = "";

        // Track playback history
        root.songHistory.push({
            videoId: vid,
            title: root.currentTitle,
            artist: root.currentArtist,
            duration: root.totalDurationSec,
            origin: root.playbackOrigin
        });
        if (root.songHistory.length > 50) {
            root.songHistory.shift();
        }

        // If playing from feed or search, pre-fetch similar tracks for smart autoplay!
        if ((root.playbackOrigin === "feed" || root.playbackOrigin === "search") && typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.prepare_similar_songs) {
            musicPlayer.prepare_similar_songs(vid, root.currentTitle, root.currentArtist);
        }

        if (typeof musicPlayer !== "undefined" && musicPlayer) {
            if (musicPlayer.play_song_with_metadata) {
                musicPlayer.play_song_with_metadata(vid, root.currentTitle, root.currentArtist, root.totalDurationSec, root.currentCoverUrl);
            } else if (musicPlayer.play_song) {
                musicPlayer.play_song(vid);
            } else {
                root.playbackState = "playing";
            }
        } else {
            root.playbackState = "playing";
        }
    }

    function togglePlayPause() {
        if (root.playbackState === "stopped" && root.currentVideoId) {
            root.playSong(root.currentVideoId, root.currentTitle, root.currentArtist, root.totalDurationSec, root.playbackOrigin);
            return;
        }
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.toggle_play_pause) {
            musicPlayer.toggle_play_pause();
        } else {
            root.playbackState = (root.playbackState === "playing") ? "paused" : "playing";
        }
    }

    function stopPlayback() {
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.stop) {
            musicPlayer.stop();
        } else {
            root.playbackState = "stopped";
        }
    }

    function setVolume(vol) {
        root.currentVolume = vol;
        if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.volume_change) {
            musicPlayer.volume_change(vol);
        }
    }

    function playNextSong() {
        if (root._isAdvancingSong) return;
        root._isAdvancingSong = true;
        advanceDebounceTimer.restart();

        // 1. PLAYLIST AUTOPLAY: Next track in active playlist
        if (root.playbackOrigin === "playlist") {
            var list = root.activePlaylistTracks;
            if (!list || list.length === 0) {
                if (playlistTracksModel.count > 0) {
                    var fallbackList = [];
                    for (var m = 0; m < playlistTracksModel.count; m++) fallbackList.push(playlistTracksModel.get(m));
                    list = fallbackList;
                    root.activePlaylistTracks = fallbackList;
                }
            }
            if (list && list.length > 0) {
                var curPlIdx = -1;
                for (var p = 0; p < list.length; p++) {
                    if (list[p].videoId === root.currentVideoId) {
                        curPlIdx = p;
                        break;
                    }
                }
                var nextPlIdx = curPlIdx + 1;
                if (nextPlIdx < list.length) {
                    var plSong = list[nextPlIdx];
                    root.playSong(plSong.videoId, plSong.title, plSong.artist, plSong.duration || 210, "playlist");
                } else {
                    // Reached end of playlist -> loop to first track
                    var firstPl = list[0];
                    root.playSong(firstPl.videoId, firstPl.title, firstPl.artist, firstPl.duration || 210, "playlist");
                }
                return;
            }
            root.stopPlayback();
            return;
        }

        // 2. FEED & SEARCH AUTOPLAY: Next track is random from similar recommendations or feed
        if (root.playbackOrigin === "feed" || root.playbackOrigin === "search") {
            // First check smart similar recommendations queue
            if (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.get_next_similar_song) {
                var sim = musicPlayer.get_next_similar_song();
                if (sim && sim.videoId) {
                    root.playSong(sim.videoId, sim.title, sim.artist, sim.duration || 210, root.playbackOrigin);
                    return;
                }
            }
            // Fallback: Pick random song from active feed / search list (excluding current)
            if (songListModel.count > 0) {
                var eligible = [];
                for (var i = 0; i < songListModel.count; i++) {
                    var item = songListModel.get(i);
                    if (item.videoId !== root.currentVideoId) {
                        eligible.push(item);
                    }
                }
                if (eligible.length > 0) {
                    var randIdx = Math.floor(Math.random() * eligible.length);
                    var randSong = eligible[randIdx];
                    root.playSong(randSong.videoId, randSong.title, randSong.artist, randSong.duration || 210, root.playbackOrigin);
                    return;
                }
            }
            root.stopPlayback();
            return;
        }

        // 3. LIKED LIST AUTOPLAY
        if (songListModel.count === 0) return;
        var curIdx = -1;
        for (var k = 0; k < songListModel.count; k++) {
            if (songListModel.get(k).videoId === root.currentVideoId) {
                curIdx = k;
                break;
            }
        }
        var nextIdx = curIdx + 1;
        if (nextIdx < songListModel.count) {
            var nextSong = songListModel.get(nextIdx);
            root.playSong(nextSong.videoId, nextSong.title, nextSong.artist, nextSong.duration || 210, root.playbackOrigin);
        } else {
            if (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.get_value("music_loop", "false") === "true") {
                var firstSong = songListModel.get(0);
                root.playSong(firstSong.videoId, firstSong.title, firstSong.artist, firstSong.duration || 210, root.playbackOrigin);
            } else {
                root.stopPlayback();
            }
        }
    }

    function playPrevSong() {
        if (root.playbackOrigin === "playlist" && playlistTracksModel.count > 0) {
            var curPlIdx = -1;
            for (var p = 0; p < playlistTracksModel.count; p++) {
                if (playlistTracksModel.get(p).videoId === root.currentVideoId) {
                    curPlIdx = p;
                    break;
                }
            }
            var prevPlIdx = curPlIdx - 1;
            if (prevPlIdx >= 0) {
                var plSong = playlistTracksModel.get(prevPlIdx);
                root.playSong(plSong.videoId, plSong.title, plSong.artist, plSong.duration || 210, "playlist");
            } else {
                var lastPl = playlistTracksModel.get(playlistTracksModel.count - 1);
                root.playSong(lastPl.videoId, lastPl.title, lastPl.artist, lastPl.duration || 210, "playlist");
            }
            return;
        }

        // Check history
        if (root.songHistory.length > 1) {
            root.songHistory.pop(); // current
            var prevItem = root.songHistory.pop(); // previous
            if (prevItem && prevItem.videoId) {
                root.playSong(prevItem.videoId, prevItem.title, prevItem.artist, prevItem.duration, prevItem.origin || root.playbackOrigin);
                return;
            }
        }

        if (songListModel.count === 0) return;
        var curIdx = -1;
        for (var i = 0; i < songListModel.count; i++) {
            if (songListModel.get(i).videoId === root.currentVideoId) {
                curIdx = i;
                break;
            }
        }
        var prevIdx = curIdx - 1;
        if (prevIdx >= 0) {
            var prevSong = songListModel.get(prevIdx);
            root.playSong(prevSong.videoId, prevSong.title, prevSong.artist, prevSong.duration || 210, root.playbackOrigin);
        } else {
            var lastSong = songListModel.get(songListModel.count - 1);
            root.playSong(lastSong.videoId, lastSong.title, lastSong.artist, lastSong.duration || 210, root.playbackOrigin);
        }
    }
}
