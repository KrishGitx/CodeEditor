import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Rectangle {
    id: root

    property int activeCategoryIndex: 0
    property string searchQuery: ""

    function matchesSearch(title, subtitle) {
        if (!root.searchQuery || !root.searchQuery.trim()) return true;
        var q = root.searchQuery.toLowerCase().trim();
        var t = (title || "").toLowerCase();
        var s = (subtitle || "").toLowerCase();
        return t.indexOf(q) !== -1 || s.indexOf(q) !== -1;
    }

    signal closeRequested()
    signal themeSelected(string themeName)
    signal extensionsRequested()
    signal openAsTabRequested()
    signal openAsPopupRequested()

    property bool isTabMode: false

    width: isTabMode ? undefined : 760
    height: isTabMode ? undefined : 560
    radius: isTabMode ? 0 : ((theme && theme.currentTheme === "glass") ? 10 : (theme ? theme.radiusMd : 6))
    color: isTabMode ? (theme ? theme.bgEditor : "#1e1e1e") : (theme ? theme.bgPopup : "#252526")
    border.color: (theme && theme.currentTheme === "glass") ? "#40ffffff" : (theme ? theme.borderNormal : "#333333")
    border.width: isTabMode ? 0 : 1

    property var categories: [
        { name: "General", icon: "settings" },
        { name: "Appearance", icon: "sparkles" },
        { name: "Editor", icon: "file" },
        { name: "Shortcuts", icon: "keyboard" },
        { name: "Radial Menu", icon: "zen" },
        { name: "Extensions", icon: "puzzle" }
    ]

    function matchesShortcutFilter(t, s, sc) {
        if (!shortcutSearchInput || !shortcutSearchInput.text || shortcutSearchInput.text.trim() === "") return true;
        var q = shortcutSearchInput.text.toLowerCase().trim();
        if (t && t.toLowerCase().indexOf(q) !== -1) return true;
        if (s && s.toLowerCase().indexOf(q) !== -1) return true;
        if (sc && sc.toLowerCase().indexOf(q) !== -1) return true;
        return false;
    }

    property var radialConfigItems: []
    property var customActions: []
    property var extensionRadialActions: []
    property int selectedRadialSlot: 0
    property string editingCustomActionId: ""

    readonly property var standardAvailableActions: [
        { id: "format", label: "Formatter", icon: "sparkles", shortcut: "Shift+Alt+F", custom: false, action: "" },
        { id: "run", label: "Run", icon: "play", shortcut: "F5", custom: false, action: "" },
        { id: "copy", label: "Copy", icon: "copy", shortcut: "Ctrl+C", custom: false, action: "" },
        { id: "cut", label: "Cut", icon: "close", shortcut: "Ctrl+X", custom: false, action: "" },
        { id: "paste", label: "Paste", icon: "file", shortcut: "Ctrl+V", custom: false, action: "" },
        { id: "undo", label: "Undo", icon: "undo", shortcut: "Ctrl+Z", custom: false, action: "" },
        { id: "find", label: "Find", icon: "search", shortcut: "Ctrl+F", custom: false, action: "" },
        { id: "save", label: "Save", icon: "save", shortcut: "Ctrl+S", custom: false, action: "" },
        { id: "redo", label: "Redo", icon: "redo", shortcut: "Ctrl+Y", custom: false, action: "" },
        { id: "ai", label: "AI Copilot", icon: "sparkles", shortcut: "AI Panel", custom: false, action: "" },
        { id: "music", label: "Music", icon: "music", shortcut: "Music Panel", custom: false, action: "" },
        { id: "zen", label: "Zen Mode", icon: "zen", shortcut: "Ctrl+Shift+Z", custom: false, action: "" },
        { id: "terminal", label: "Terminal", icon: "terminal", shortcut: "Ctrl+`", custom: false, action: "" },
        { id: "settings", label: "Settings", icon: "settings", shortcut: "Ctrl+,", custom: false, action: "" },
        { id: "rename", label: "Rename Symbol", icon: "file", shortcut: "F2", custom: false, action: "" },
        { id: "quickopen", label: "Quick Open", icon: "search", shortcut: "Ctrl+P", custom: false, action: "" }
    ]

    readonly property var allAvailableActions: {
        var list = [];
        for (var i = 0; i < standardAvailableActions.length; i++) {
            list.push(standardAvailableActions[i]);
        }
        if (customActions) {
            for (var c = 0; c < customActions.length; c++) {
                list.push(customActions[c]);
            }
        }
        if (extensionRadialActions) {
            for (var e = 0; e < extensionRadialActions.length; e++) {
                list.push(extensionRadialActions[e]);
            }
        }
        return list;
    }

    function loadRadialConfig() {
        if (typeof settingsBackend !== "undefined" && settingsBackend) {
            if (settingsBackend.get_radial_menu_config) {
                var cfg = settingsBackend.get_radial_menu_config() || [];
                if (cfg && cfg.length > 0) {
                    radialConfigItems = cfg;
                } else {
                    radialConfigItems = settingsBackend.reset_radial_menu_config() || [];
                }
            }
            if (settingsBackend.get_custom_actions) {
                customActions = settingsBackend.get_custom_actions() || [];
            }
        }
        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.get_contributed_radial_actions) {
            var extRaw = extensionManager.get_contributed_radial_actions() || [];
            var mapped = [];
            for (var i = 0; i < extRaw.length; i++) {
                var ra = extRaw[i];
                if (!ra) continue;
                var cmd = ra.command || "";
                mapped.push({
                    id: ra.id || cmd || ("ext_radial_" + i),
                    label: ra.title || ra.label || cmd || "Extension Action",
                    name: ra.title || ra.label || cmd || "Extension Action",
                    icon: ra.icon || "puzzle",
                    shortcut: ra.extension_id || "Extension",
                    custom: false,
                    isExtensionAction: true,
                    command: cmd,
                    action: cmd,
                    action_type: "extension",
                    type: "extension",
                    commands: []
                });
            }
            extensionRadialActions = mapped;
        } else {
            extensionRadialActions = [];
        }
    }

    function saveRadialConfig() {
        if (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.save_radial_menu_config) {
            settingsBackend.save_radial_menu_config(JSON.stringify(radialConfigItems));
        }
    }

    function saveCustomActions() {
        if (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.save_custom_actions) {
            settingsBackend.save_custom_actions(JSON.stringify(customActions));
        }
    }

    function resetRadialConfig() {
        if (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.reset_radial_menu_config) {
            radialConfigItems = settingsBackend.reset_radial_menu_config() || [];
        }
    }

    function assignActionToSelectedSlot(actionObj) {
        if (!actionObj || selectedRadialSlot < 0 || selectedRadialSlot >= radialConfigItems.length) return;
        var arr = radialConfigItems.slice();
        var cmds = actionObj.commands;
        if (!cmds || !Array.isArray(cmds) || cmds.length === 0) {
            if (actionObj.action) {
                cmds = actionObj.action.split("\n");
            } else {
                cmds = [];
            }
        }
        arr[selectedRadialSlot] = {
            slot: selectedRadialSlot + 1,
            id: actionObj.id,
            label: actionObj.label || actionObj.name || "Action",
            name: actionObj.name || actionObj.label || "Action",
            icon: actionObj.icon || "file",
            shortcut: actionObj.shortcut || "",
            custom: actionObj.custom === true,
            action: actionObj.action || (cmds ? cmds.join("\n") : ""),
            commands: cmds,
            action_type: actionObj.action_type || actionObj.type || "bash",
            type: actionObj.type || actionObj.action_type || "bash"
        };
        radialConfigItems = arr;
        saveRadialConfig();
    }

    function addCustomAction(name, cmdOrCmds, actionType) {
        if (!name || !cmdOrCmds) return;
        var list = customActions.slice();
        var cmdList = [];
        if (Array.isArray(cmdOrCmds)) {
            for (var i = 0; i < cmdOrCmds.length; i++) {
                var c = (cmdOrCmds[i] || "").trim();
                if (c.length > 0) cmdList.push(c);
            }
        } else if (typeof cmdOrCmds === "string") {
            var rawLines = cmdOrCmds.split("\n");
            for (var j = 0; j < rawLines.length; j++) {
                var l = rawLines[j].trim();
                if (l.length > 0) cmdList.push(l);
            }
        }
        if (cmdList.length === 0) return;

        var actType = (actionType || "bash").toLowerCase();
        var newAction = {
            id: "custom_" + Date.now(),
            name: name,
            label: name,
            icon: "code",
            shortcut: (actType === "cmd" ? "CMD" : "Bash"),
            action_type: actType,
            type: actType,
            custom: true,
            action: cmdList.join("\n"),
            commands: cmdList
        };
        list.push(newAction);
        customActions = list;
        saveCustomActions();
        if (selectedRadialSlot >= 0 && selectedRadialSlot < radialConfigItems.length) {
            assignActionToSelectedSlot(newAction);
        }
    }

    function updateCustomAction(actionId, name, cmdOrCmds, actionType) {
        if (!actionId || !name || !cmdOrCmds) return;
        var cmdList = [];
        if (Array.isArray(cmdOrCmds)) {
            for (var i = 0; i < cmdOrCmds.length; i++) {
                var c = (cmdOrCmds[i] || "").trim();
                if (c.length > 0) cmdList.push(c);
            }
        } else if (typeof cmdOrCmds === "string") {
            var rawLines = cmdOrCmds.split("\n");
            for (var j = 0; j < rawLines.length; j++) {
                var l = rawLines[j].trim();
                if (l.length > 0) cmdList.push(l);
            }
        }
        if (cmdList.length === 0) return;

        var actType = (actionType || "bash").toLowerCase();
        var updatedObj = null;
        var list = customActions.slice();
        for (var k = 0; k < list.length; k++) {
            if (list[k].id === actionId) {
                updatedObj = {
                    id: actionId,
                    name: name,
                    label: name,
                    icon: list[k].icon || "code",
                    shortcut: (actType === "cmd" ? "CMD" : "Bash"),
                    action_type: actType,
                    type: actType,
                    custom: true,
                    action: cmdList.join("\n"),
                    commands: cmdList
                };
                list[k] = updatedObj;
                break;
            }
        }
        if (!updatedObj) return;
        customActions = list;
        saveCustomActions();

        // Sync any radial slots already using this custom action
        var slotsArr = radialConfigItems.slice();
        var slotsChanged = false;
        for (var s = 0; s < slotsArr.length; s++) {
            if (slotsArr[s] && slotsArr[s].id === actionId) {
                slotsArr[s] = {
                    slot: slotsArr[s].slot || (s + 1),
                    id: updatedObj.id,
                    label: updatedObj.label,
                    name: updatedObj.name,
                    icon: updatedObj.icon,
                    shortcut: updatedObj.shortcut,
                    custom: true,
                    action: updatedObj.action,
                    commands: updatedObj.commands,
                    action_type: updatedObj.action_type,
                    type: updatedObj.type
                };
                slotsChanged = true;
            }
        }
        if (slotsChanged) {
            radialConfigItems = slotsArr;
            saveRadialConfig();
        }
    }

    function removeCustomAction(actionId) {
        var list = customActions.slice();
        var idx = -1;
        for (var i = 0; i < list.length; i++) {
            if (list[i].id === actionId) {
                idx = i;
                break;
            }
        }
        if (idx !== -1) {
            list.splice(idx, 1);
            customActions = list;
            saveCustomActions();
        }
    }

    Component.onCompleted: {
        loadRadialConfig();
    }

    onVisibleChanged: {
        if (visible) {
            loadRadialConfig();
            if (theme && theme.refreshAvailableThemes) {
                theme.refreshAvailableThemes();
            }
        }
    }

    property int iconThemeVersion: 0

    Connections {
        target: typeof extensionManager !== "undefined" ? extensionManager : null
        ignoreUnknownSignals: true
        function onIconThemeChanged() {
            root.iconThemeVersion++;
        }
    }

    property var themeList: (theme && theme.availableThemes && theme.availableThemes.length > 0)
        ? theme.availableThemes
        : (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.get_available_themes
            ? settingsBackend.get_available_themes()
            : [
                { id: "obsidian", name: "Obsidian Dark", color: "#181818" },
                { id: "midnight", name: "Midnight Navy", color: "#0f131a" },
                { id: "dracula", name: "Dracula", color: "#282a36" },
                { id: "nord", name: "Nord Arctic", color: "#2e3440" },
                { id: "monokai", name: "Monokai Pro", color: "#272822" },
                { id: "light", name: "Clean Light", color: "#f8f9fa" },
                { id: "paper", name: "Paper Warm", color: "#f5f2eb" },
                { id: "glass", name: "Frosted Glass", color: "#141822" }
            ])

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // 1. Settings Header Bar (Draggable)
        Rectangle {
            id: headerRect
            Layout.fillWidth: true
            height: 42
            color: theme ? theme.bgHeader : "#181818"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 12
                spacing: 8
                z: 0

                VectorIcon {
                    name: "settings"
                    size: 14
                    color: theme ? theme.accent : "#0078d4"
                }

                Text {
                    text: "Preferences"
                    color: theme ? theme.textBright : "#ffffff"
                    font.pixelSize: 13
                    font.bold: true
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                    Layout.fillWidth: true
                }

                Item {
                    width: 26
                    height: 26
                    z: 10

                    Rectangle {
                        anchors.fill: parent
                        radius: 3
                        color: closeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                        VectorIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 10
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

            // Draggable Header Area
            MouseArea {
                anchors.fill: parent
                anchors.rightMargin: 40
                drag.target: root.isTabMode ? null : root
                drag.axis: Drag.XAndYAxis
                cursorShape: root.isTabMode ? Qt.ArrowCursor : Qt.SizeAllCursor
                acceptedButtons: Qt.LeftButton
                enabled: !root.isTabMode
                z: 5
            }
        }

        // Header Divider
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: theme ? theme.borderSubtle : "#282828"
        }

        // 1.5 Interactive Inset Search Bar
        Rectangle {
            Layout.fillWidth: true
            height: 42
            color: theme ? theme.bgSidebar : "#181818"
            border.color: theme ? theme.borderSubtle : "#282828"
            border.width: 1

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                radius: 4
                color: theme ? theme.bgSurface : "#252526"
                border.color: searchInput.activeFocus ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderSubtle : "#333333")
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    VectorIcon {
                        name: "search"
                        size: 11
                        color: searchInput.activeFocus ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                    }

                    TextInput {
                        id: searchInput
                        Layout.fillWidth: true
                        text: root.searchQuery
                        color: theme ? theme.textBright : "#ffffff"
                        font.pixelSize: 11
                        font.family: theme ? theme.fontFamilyUi : "sans-serif"
                        selectByMouse: true
                        clip: true

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: "Search settings, themes, shortcuts..."
                            color: theme ? theme.textMuted : "#656565"
                            font.pixelSize: 11
                            font.italic: true
                            visible: !searchInput.text && !searchInput.activeFocus
                        }

                        onTextChanged: {
                            root.searchQuery = text;
                        }
                    }

                    Rectangle {
                        width: 18
                        height: 18
                        radius: 9
                        color: clearSearchMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                        visible: root.searchQuery.length > 0

                        VectorIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 8
                            color: theme ? theme.textSecondary : "#858585"
                        }

                        MouseArea {
                            id: clearSearchMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                searchInput.text = "";
                                root.searchQuery = "";
                            }
                        }
                    }
                }
            }
        }

        // 2. Main Content Split
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Category Sidebar
            Rectangle {
                Layout.preferredWidth: 170
                Layout.fillHeight: true
                color: theme ? theme.bgSidebar : "#181818"

                ListView {
                    anchors.fill: parent
                    anchors.margins: 8
                    model: root.categories
                    spacing: 4

                    delegate: Rectangle {
                        width: parent ? parent.width : 154
                        height: 34
                        radius: theme ? theme.radiusSm : 4
                        color: (root.searchQuery.length === 0 && index === root.activeCategoryIndex) ? (theme ? theme.bgSurfaceActive : "#37373d") : (catMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                        // Active category accent indicator strip
                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 4
                            anchors.bottomMargin: 4
                            width: 3
                            radius: 1.5
                            color: theme ? theme.accent : "#0078d4"
                            visible: (root.searchQuery.length === 0 && index === root.activeCategoryIndex)
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10

                            VectorIcon {
                                name: modelData.icon
                                size: 13
                                color: (root.searchQuery.length === 0 && index === root.activeCategoryIndex) ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textSecondary : "#858585")
                            }

                            Text {
                                text: modelData.name
                                color: (root.searchQuery.length === 0 && index === root.activeCategoryIndex) ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                font.pixelSize: 12
                                font.bold: (root.searchQuery.length === 0 && index === root.activeCategoryIndex)
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                Layout.fillWidth: true
                            }
                        }

                        MouseArea {
                            id: catMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                searchInput.text = "";
                                root.searchQuery = "";
                                root.activeCategoryIndex = index;
                            }
                        }
                    }
                }
            }

            // Vertical Sidebar Divider
            Rectangle {
                Layout.fillHeight: true
                width: 1
                color: theme ? theme.borderSubtle : "#282828"
            }

            // Detail Settings View with StackLayout
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: theme ? theme.bgEditor : "#1e1e1e"
                border.color: theme ? theme.borderSubtle : "#282828"
                border.width: 1

                StackLayout {
                    anchors.fill: parent
                    anchors.margins: 24
                    currentIndex: root.searchQuery.length > 0 ? 6 : root.activeCategoryIndex

                    // =========================================================
                    // 0. GENERAL TAB
                    // =========================================================
                    ScrollView {
                        id: generalScroll
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Column {
                            width: Math.max(380, generalScroll.availableWidth)
                            spacing: 14

                            Text {
                                text: "General Settings"
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 15
                                font.bold: true
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                            }

                            Item { width: 1; height: 6 }


                            // AI Assistant (Beta) Toggle
                            SettingToggleItem {
                                width: parent.width
                                title: "AI Assistant (Beta)"
                                subtitle: "Enable ChatGPT AI code assistant, smart debugging, and workspace panel"
                                checked: theme ? theme.enableAI : true
                                onToggled: function(c) {
                                    if (theme) {
                                        theme.enableAI = c;
                                        theme.saveSettings();
                                    }
                                }
                            }

                            // HTML File Run Target Selector
                            Rectangle {
                                width: parent.width
                                height: 72
                                radius: theme ? theme.radiusSm : 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: theme ? theme.borderSubtle : "#282828"
                                border.width: 1

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            text: "HTML File Run Action (Radial Menu / F5)"
                                            color: theme ? theme.textPrimary : "#cccccc"
                                            font.pixelSize: 12
                                            font.bold: true
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        // Built-in Live Preview Button
                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 28
                                            radius: 3
                                            color: (!theme || theme.htmlRunTarget === "built_in") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgInput : "#1e1e1e")
                                            border.color: (!theme || theme.htmlRunTarget === "built_in") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 6
                                                VectorIcon { anchors.verticalCenter: parent.verticalCenter; name: "sparkles"; size: 10; color: "#ffffff" }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "Built-in Live Preview Tab"
                                                    color: (!theme || theme.htmlRunTarget === "built_in") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                                    font.pixelSize: 11
                                                    font.bold: (!theme || theme.htmlRunTarget === "built_in")
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (theme) {
                                                        theme.htmlRunTarget = "built_in";
                                                        theme.saveSettings();
                                                    }
                                                }
                                            }
                                        }

                                        // External Browser Button
                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 28
                                            radius: 3
                                            color: (theme && theme.htmlRunTarget === "browser") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgInput : "#1e1e1e")
                                            border.color: (theme && theme.htmlRunTarget === "browser") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 6
                                                VectorIcon { anchors.verticalCenter: parent.verticalCenter; name: "code"; size: 10; color: "#ffffff" }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "Default Web Browser"
                                                    color: (theme && theme.htmlRunTarget === "browser") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                                    font.pixelSize: 11
                                                    font.bold: (theme && theme.htmlRunTarget === "browser")
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (theme) {
                                                        theme.htmlRunTarget = "browser";
                                                        theme.saveSettings();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            SettingToggleItem {
                                width: parent.width
                                title: "Smooth UI Animations"
                                subtitle: "Enable smooth state transitions and micro-interactions"
                                checked: theme ? theme.enableAnimations : true
                                onToggled: function(c) { if (theme) theme.enableAnimations = c; }
                            }

                            SettingToggleItem {
                                width: parent.width
                                title: "Vinyl Spin Animation"
                                subtitle: "Rotate vinyl record cover during music playback"
                                checked: theme ? theme.enableVinylAnimation : true
                                onToggled: function(c) { if (theme) theme.enableVinylAnimation = c; }
                            }
                        }
                    }

                    // =========================================================
                    // 1. APPEARANCE TAB
                    // =========================================================
                    ScrollView {
                        id: appearanceScroll
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Column {
                            width: Math.max(380, appearanceScroll.availableWidth)
                            spacing: 14

                            Text {
                                text: "Appearance & Themes"
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 15
                                font.bold: true
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                            }

                            Item { width: 1; height: 6 }

                            Text {
                                text: "Color Theme"
                                color: theme ? theme.textSecondary : "#858585"
                                font.pixelSize: 11
                                font.bold: true
                            }

                            Grid {
                                width: parent.width
                                columns: 2
                                spacing: 10

                                Repeater {
                                    model: root.themeList

                                    delegate: Rectangle {
                                        width: (parent.width - 10) / 2
                                        height: 44
                                        radius: theme ? theme.radiusSm : 4
                                        color: (theme && theme.currentTheme === modelData.id) ? (theme ? theme.bgSurfaceActive : "#37373d") : (themeItemMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : (theme ? theme.bgSurface : "#252526"))
                                        border.color: (theme && theme.currentTheme === modelData.id) ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")
                                        border.width: 1

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            spacing: 10

                                            Rectangle {
                                                width: 16
                                                height: 16
                                                radius: 8
                                                color: modelData.color
                                                border.color: "#555555"
                                                border.width: 1
                                            }

                                            Text {
                                                text: modelData.name
                                                color: (theme && theme.currentTheme === modelData.id) ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                                font.pixelSize: 12
                                                font.bold: (theme && theme.currentTheme === modelData.id)
                                                Layout.fillWidth: true
                                            }
                                        }

                                        MouseArea {
                                            id: themeItemMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (theme) {
                                                    theme.setTheme(modelData.id);
                                                    root.themeSelected(modelData.id);
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Item { width: 1; height: 10 }

                            Text {
                                text: "File & Folder Icon Theme"
                                color: theme ? theme.textSecondary : "#858585"
                                font.pixelSize: 11
                                font.bold: true
                            }

                            Grid {
                                width: parent.width
                                columns: 2
                                spacing: 10

                                Repeater {
                                    model: (typeof extensionManager !== "undefined" && extensionManager && extensionManager.get_available_icon_themes)
                                        ? extensionManager.get_available_icon_themes()
                                        : [{ id: "none", label: "Minimalist (Built-in)" }]

                                    delegate: Rectangle {
                                        width: (parent.width - 10) / 2
                                        height: 44
                                        radius: theme ? theme.radiusSm : 4
                                        readonly property int iconThemeVer: root.iconThemeVersion
                                        readonly property bool isActiveTheme: {
                                            var _ = iconThemeVer;
                                            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.get_active_icon_theme) {
                                                return extensionManager.get_active_icon_theme() === modelData.id;
                                            }
                                            return modelData.id === "none";
                                        }
                                        color: isActiveTheme ? (theme ? theme.bgSurfaceActive : "#37373d") : (iconThemeItemMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : (theme ? theme.bgSurface : "#252526"))
                                        border.color: isActiveTheme ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")
                                        border.width: 1

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            spacing: 10

                                            VectorIcon {
                                                name: modelData.id === "none" ? "files" : "puzzle"
                                                size: 14
                                                color: isActiveTheme ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textSecondary : "#858585")
                                            }

                                            Text {
                                                text: modelData.label
                                                color: isActiveTheme ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                                font.pixelSize: 12
                                                font.bold: isActiveTheme
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MouseArea {
                                            id: iconThemeItemMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.set_active_icon_theme) {
                                                    extensionManager.set_active_icon_theme(modelData.id);
                                                    root.iconThemeVersion++;
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // =========================================================
                    // 2. EDITOR TAB
                    // =========================================================
                    ScrollView {
                        id: editorScroll
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Column {
                            width: Math.max(380, editorScroll.availableWidth)
                            spacing: 14

                            Text {
                                text: "Editor Preferences"
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 15
                                font.bold: true
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                            }

                            Item { width: 1; height: 6 }

                            // Context Menu Style Selector (Radial vs Standard)
                            Rectangle {
                                width: parent.width
                                height: 56
                                radius: theme ? theme.radiusSm : 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: theme ? theme.borderSubtle : "#282828"
                                border.width: 1

                                Column {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 3

                                    Text {
                                        text: "Right-Click Context Menu"
                                        color: theme ? theme.textPrimary : "#cccccc"
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                    Text {
                                        text: "Choose radial hold-and-drag gesture or classic popup menu"
                                        color: theme ? theme.textMuted : "#656565"
                                        font.pixelSize: 10
                                    }
                                }

                                Row {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 8

                                    // Radial Button
                                    Rectangle {
                                        width: 82
                                        height: 30
                                        radius: 3
                                        color: (theme && theme.contextMenuStyle === "radial") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgSurfaceHover : "#2a2d2e")

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Radial"
                                            color: (theme && theme.contextMenuStyle === "radial") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                            font.pixelSize: 11
                                            font.bold: (theme && theme.contextMenuStyle === "radial")
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (theme) theme.contextMenuStyle = "radial";
                                            }
                                        }
                                    }

                                    // Standard Button
                                    Rectangle {
                                        width: 82
                                        height: 30
                                        radius: 3
                                        color: (theme && theme.contextMenuStyle === "standard") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgSurfaceHover : "#2a2d2e")

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Standard"
                                            color: (theme && theme.contextMenuStyle === "standard") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                            font.pixelSize: 11
                                            font.bold: (theme && theme.contextMenuStyle === "standard")
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (theme) theme.contextMenuStyle = "standard";
                                            }
                                        }
                                    }
                                }
                            }

                            SettingToggleItem {
                                width: parent.width
                                title: "Code Minimap"
                                subtitle: "Display live code overview scroll minimap on the right edge"
                                checked: theme ? theme.enableMinimap : true
                                onToggled: function(c) { if (theme) theme.enableMinimap = c; }
                            }

                            SettingToggleItem {
                                width: parent.width
                                title: "Line Numbers Gutter"
                                subtitle: "Display line numbers in editor gutter"
                                checked: theme ? theme.enableLineNumbers : true
                                onToggled: function(c) { if (theme) theme.enableLineNumbers = c; }
                            }

                            SettingToggleItem {
                                width: parent.width
                                title: "Bracket Matching & Auto-Closing"
                                subtitle: "Automatically insert closing brackets and quotes"
                                checked: theme ? theme.enableBracketMatching : true
                                onToggled: function(c) { if (theme) theme.enableBracketMatching = c; }
                            }

                            SettingToggleItem {
                                width: parent.width
                                title: "Word Wrap"
                                subtitle: "Wrap long lines to fit within editor width"
                                checked: theme ? theme.enableWordWrap : false
                                onToggled: function(c) { if (theme) theme.enableWordWrap = c; }
                            }

                            // Font Size Stepper with Explicit Anchors
                            Rectangle {
                                width: parent.width
                                height: 52
                                radius: theme ? theme.radiusSm : 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: theme ? theme.borderSubtle : "#282828"
                                border.width: 1

                                Text {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Editor Font Size"
                                    color: theme ? theme.textPrimary : "#cccccc"
                                    font.pixelSize: 12
                                    font.bold: true
                                }

                                Row {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 8

                                    Rectangle {
                                        width: 28
                                        height: 28
                                        radius: 3
                                        color: theme ? theme.bgSurfaceHover : "#2a2d2e"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "−"
                                            color: theme ? theme.textBright : "#ffffff"
                                            font.pixelSize: 14
                                            font.bold: true
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (theme) theme.editorFontSize = Math.max(10, theme.editorFontSize - 1);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        width: 50
                                        height: 28
                                        color: "transparent"

                                        Text {
                                            anchors.centerIn: parent
                                            text: (theme ? theme.editorFontSize : 13) + " px"
                                            color: theme ? theme.textBright : "#ffffff"
                                            font.pixelSize: 12
                                            font.bold: true
                                        }
                                    }

                                    Rectangle {
                                        width: 28
                                        height: 28
                                        radius: 3
                                        color: theme ? theme.bgSurfaceHover : "#2a2d2e"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "+"
                                            color: theme ? theme.textBright : "#ffffff"
                                            font.pixelSize: 14
                                            font.bold: true
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (theme) theme.editorFontSize = Math.min(32, theme.editorFontSize + 1);
                                            }
                                        }
                                    }
                                }
                            }

                            // Setting: Mouse Wheel Zoom
                            SettingToggleItem {
                                width: parent.width
                                title: "Mouse Wheel Zoom"
                                subtitle: "Zoom font size when scrolling with mouse wheel and holding Ctrl"
                                checked: (typeof theme !== "undefined" && theme && typeof theme.enableMouseWheelZoom !== "undefined") ? theme.enableMouseWheelZoom : true
                                onToggled: function(c) {
                                    if (typeof theme !== "undefined" && theme) {
                                        theme.enableMouseWheelZoom = c;
                                        if (theme.saveSettings) theme.saveSettings();
                                    }
                                }
                            }

                            // Setting: Auto Close Brackets/Quotes
                            SettingToggleItem {
                                width: parent.width
                                title: "Auto Close Brackets & Quotes"
                                subtitle: "Automatically insert matching closing brackets and quotes when typing (, [, {, \", '"
                                checked: (typeof theme !== "undefined" && theme && typeof theme.autoCloseBracketsQuotes !== "undefined") ? theme.autoCloseBracketsQuotes : true
                                onToggled: function(c) {
                                    if (typeof theme !== "undefined" && theme) {
                                        theme.autoCloseBracketsQuotes = c;
                                        if (theme.saveSettings) theme.saveSettings();
                                    }
                                }
                            }
                            // Setting: Enable Breadcrumbs
                            SettingToggleItem {
                                width: parent.width
                                title: "Enable Breadcrumbs"
                                subtitle: "Show file path and document symbol navigation bar above editor"
                                checked: (typeof theme !== "undefined" && theme && typeof theme.enableBreadcrumbs !== "undefined") ? theme.enableBreadcrumbs : true
                                onToggled: function(c) {
                                    if (typeof theme !== "undefined" && theme) {
                                        theme.enableBreadcrumbs = c;
                                        if (theme.saveSettings) theme.saveSettings();
                                    }
                                }
                            }
                        }
                    }



                    // =========================================================
                    // 4. SHORTCUTS TAB
                    // =========================================================
                    ScrollView {
                        id: shortcutsScroll
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Column {
                            width: Math.max(380, shortcutsScroll.availableWidth)
                            spacing: 10

                            RowLayout {
                                width: parent.width
                                spacing: 8

                                Text {
                                    text: "Keyboard Shortcuts"
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 15
                                    font.bold: true
                                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                    Layout.fillWidth: true
                                }

                                // Reset All Shortcuts Button
                                Rectangle {
                                    width: 130
                                    height: 26
                                    radius: theme ? theme.radiusSm : 3
                                    color: resetScMa.containsMouse ? (theme ? theme.bgSurfaceActive : "#37373d") : (theme ? theme.bgSurface : "#252526")
                                    border.color: theme ? theme.borderNormal : "#333333"
                                    border.width: 1

                                    RowLayout {
                                        anchors.centerIn: parent
                                        spacing: 6

                                        VectorIcon {
                                            name: "undo"
                                            size: 11
                                            color: theme ? theme.accent : "#0078d4"
                                        }

                                        Text {
                                            text: "Reset Defaults"
                                            color: theme ? theme.textPrimary : "#cccccc"
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }

                                    MouseArea {
                                        id: resetScMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (theme && theme.resetShortcuts) {
                                                theme.resetShortcuts();
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                text: "Click any shortcut box to edit its keybinding."
                                color: theme ? theme.textMuted : "#656565"
                                font.pixelSize: 11
                            }

                            // Interactive Shortcuts Search Bar
                            Rectangle {
                                width: parent.width
                                height: 32
                                radius: theme ? theme.radiusSm : 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: shortcutSearchInput.activeFocus ? (theme ? theme.borderFocus : "#0078d4") : (theme ? theme.borderSubtle : "#333333")
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 6

                                    VectorIcon {
                                        name: "search"
                                        size: 13
                                        color: theme ? theme.textMuted : "#656565"
                                    }

                                    TextInput {
                                        id: shortcutSearchInput
                                        Layout.fillWidth: true
                                        color: theme ? theme.textBright : "#ffffff"
                                        font.pixelSize: 12
                                        font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                        selectByMouse: true
                                        clip: true

                                        Text {
                                            text: "Search shortcuts by name, key, or category..."
                                            color: theme ? theme.textMuted : "#656565"
                                            font.pixelSize: 12
                                            font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                            visible: !shortcutSearchInput.text && !shortcutSearchInput.activeFocus
                                        }
                                    }

                                    Rectangle {
                                        width: 16
                                        height: 16
                                        radius: 8
                                        visible: shortcutSearchInput.text.length > 0
                                        color: clearScSearchMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : "transparent"

                                        VectorIcon {
                                            anchors.centerIn: parent
                                            name: "close"
                                            size: 8
                                            color: theme ? theme.textMuted : "#656565"
                                        }

                                        MouseArea {
                                            id: clearScSearchMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: shortcutSearchInput.text = ""
                                        }
                                    }
                                }
                            }

                            Item { width: 1; height: 4 }

                            // Navigation Shortcuts Section Header
                            Text {
                                text: "Navigation & Search"
                                color: theme ? theme.accent : "#38bdf8"
                                font.pixelSize: 12
                                font.bold: true
                                visible: !shortcutSearchInput.text || shortcutSearchInput.text.trim() === ""
                                height: visible ? implicitHeight : 0
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Quick Open File"
                                subtitle: "Search files by name/path and open instantly"
                                currentShortcut: theme ? theme.shortcutQuickOpen : "Ctrl+P"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutQuickOpen = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Go to Line"
                                subtitle: "Jump directly to a specific line number"
                                currentShortcut: theme ? theme.shortcutGoToLine : "Ctrl+G"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutGoToLine = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Rename Symbol"
                                subtitle: "Semantic symbol rename across the document"
                                currentShortcut: theme ? theme.shortcutRenameSymbol : "F2"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutRenameSymbol = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Find in Buffer"
                                subtitle: "Search for text matching query in active editor"
                                currentShortcut: theme ? theme.shortcutFind : "Ctrl+F"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutFind = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Find & Replace"
                                subtitle: "Search and replace occurrences in active editor"
                                currentShortcut: theme ? theme.shortcutReplace : "Ctrl+H"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutReplace = val; }
                            }

                            Item { width: 1; height: 4 }

                            // Editing & Multi-Cursor Section Header
                            Text {
                                text: "Editing & Multi-Cursor"
                                color: theme ? theme.accent : "#38bdf8"
                                font.pixelSize: 12
                                font.bold: true
                                visible: !shortcutSearchInput.text || shortcutSearchInput.text.trim() === ""
                                height: visible ? implicitHeight : 0
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Undo"
                                subtitle: "Undo last edit in active buffer"
                                currentShortcut: theme ? theme.shortcutUndo : "Ctrl+Z"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutUndo = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Redo"
                                subtitle: "Redo previously undone edit"
                                currentShortcut: theme ? theme.shortcutRedo : "Ctrl+Y"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutRedo = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Copy / Copy Line"
                                subtitle: "Copy selection, or copy entire line when no selection"
                                currentShortcut: theme ? theme.shortcutCopy : "Ctrl+C"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutCopy = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Paste"
                                subtitle: "Paste clipboard contents at cursor"
                                currentShortcut: theme ? theme.shortcutPaste : "Ctrl+V"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutPaste = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Add Next Occurrence (Multi-Cursor)"
                                subtitle: "Select next matching word occurrence and add a cursor"
                                currentShortcut: theme ? theme.shortcutMultiCursor : "Ctrl+D"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutMultiCursor = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Add Cursor (Mouse Gesture)"
                                subtitle: "Add another cursor at clicked position (Alt + Left Click)"
                                isGesture: true
                                currentShortcut: theme ? theme.shortcutAddCursor : "Alt + Left Click"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutAddCursor = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Toggle Line Comment"
                                subtitle: "Comment or uncomment current line / selection"
                                currentShortcut: theme ? theme.shortcutComment : "Ctrl+/"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutComment = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Format Document"
                                subtitle: "Auto-format active code buffer according to language standard"
                                currentShortcut: theme ? theme.shortcutFormat : "Shift+Alt+F"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutFormat = val; }
                            }

                            Item { width: 1; height: 4 }

                            // General Shortcuts
                            Text {
                                text: "General & Workspace"
                                color: theme ? theme.accent : "#38bdf8"
                                font.pixelSize: 12
                                font.bold: true
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Run Active File"
                                subtitle: "Compile / execute active file in integrated terminal"
                                currentShortcut: theme ? theme.shortcutRun : "F5"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutRun = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Save File"
                                subtitle: "Save modifications in active buffer to disk"
                                currentShortcut: theme ? theme.shortcutSave : "Ctrl+S"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutSave = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Save As"
                                subtitle: "Save active buffer with a new filename"
                                currentShortcut: theme ? theme.shortcutSaveAs : "Ctrl+Shift+S"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutSaveAs = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Toggle Integrated Terminal"
                                subtitle: "Show or hide bottom PowerShell / CMD terminal"
                                currentShortcut: theme ? theme.shortcutToggleTerminal : "Ctrl+`"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleTerminal = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Toggle Explorer Panel"
                                subtitle: "Show or hide left project file tree"
                                currentShortcut: theme ? theme.shortcutToggleExplorer : "Ctrl+B"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleExplorer = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "New File"
                                subtitle: "Create an empty unsaved document tab"
                                currentShortcut: theme ? theme.shortcutNewFile : "Ctrl+N"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutNewFile = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Open File"
                                subtitle: "Open an existing source code file"
                                currentShortcut: theme ? theme.shortcutOpenFile : "Ctrl+O"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutOpenFile = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Open Workspace Folder"
                                subtitle: "Open directory in project explorer tree"
                                currentShortcut: theme ? theme.shortcutOpenFolder : "Ctrl+Shift+O"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutOpenFolder = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Close Tab"
                                subtitle: "Close currently active document tab"
                                currentShortcut: theme ? theme.shortcutCloseTab : "Ctrl+W"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutCloseTab = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Toggle Zen Focus Mode"
                                subtitle: "Hide all sidebars and chrome for distraction-free coding"
                                currentShortcut: theme ? theme.shortcutZenMode : "Ctrl+Shift+Z"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutZenMode = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Toggle AI Assistant"
                                subtitle: "Open or close AI coding assistant panel"
                                currentShortcut: theme ? theme.shortcutToggleAI : "Ctrl+Shift+A"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleAI = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Toggle Music Player"
                                subtitle: "Open or close music player streaming panel"
                                currentShortcut: theme ? theme.shortcutToggleMusic : "Ctrl+Shift+M"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleMusic = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Whiteboard Architecture Canvas"
                                subtitle: "Open or close visual architecture design & plan canvas"
                                currentShortcut: theme ? theme.shortcutWhiteboard : "Ctrl+Alt+W"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutWhiteboard = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                title: "Preferences / Settings"
                                subtitle: "Open IDE Preferences modal"
                                currentShortcut: theme ? theme.shortcutSettings : "Ctrl+,"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutSettings = val; }
                            }

                            Item { width: 1; height: 16 }
                        }
                    }
                    // =========================================================
                    // 5. RADIAL CONTEXT MENU TAB (Slot Assignment & Live Preview)
                    // =========================================================
                    ScrollView {
                        id: radialSettingsTab
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        ColumnLayout {
                            width: Math.max(480, radialSettingsTab.availableWidth - 16)
                            spacing: 16

                            // Header Title & Reset
                            RowLayout {
                                Layout.fillWidth: true
                                Text {
                                    text: "Radial Context Menu"
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 15
                                    font.bold: true
                                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                    Layout.fillWidth: true
                                }

                                // Reset to Defaults Button
                                Rectangle {
                                    width: 68
                                    height: 26
                                    radius: 4
                                    color: resetMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#333333") : (theme ? theme.bgSurface : "#252526")
                                    border.color: theme ? theme.borderNormal : "#3c3c3c"
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Reset"
                                        color: theme ? theme.textSecondary : "#cccccc"
                                        font.pixelSize: 11
                                    }

                                    MouseArea {
                                        id: resetMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.resetRadialConfig()
                                    }
                                }
                            }

                            // 1. TOP: RADIAL MENU PREVIEW
                            Rectangle {
                                Layout.fillWidth: true
                                height: 190
                                radius: 8
                                color: theme ? theme.bgPanel : "#1e1e1e"
                                border.color: theme ? theme.borderSubtle : "#333333"
                                border.width: 1

                                Text {
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.margins: 10
                                    text: "RADIAL MENU PREVIEW"
                                    color: theme ? theme.textMuted : "#656565"
                                    font.pixelSize: 10
                                    font.bold: true
                                    font.letterSpacing: 1
                                }

                                // Radial Preview Center Container
                                Item {
                                    id: radialPreviewBox
                                    anchors.centerIn: parent
                                    width: 170
                                    height: 170

                                    // Center Hub
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 48
                                        height: 48
                                        radius: 24
                                        color: theme ? theme.bgPopup : "#252526"
                                        border.color: theme ? theme.borderSubtle : "#333333"
                                        border.width: 1

                                        Column {
                                            anchors.centerIn: parent
                                            spacing: 1
                                            VectorIcon {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                name: "zen"
                                                size: 13
                                                color: theme ? theme.accent : "#0078d4"
                                            }
                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                text: "POD"
                                                color: theme ? theme.textPrimary : "#cccccc"
                                                font.pixelSize: 8
                                                font.bold: true
                                            }
                                        }
                                    }

                                    // Fixed Radial Node Previews
                                    Repeater {
                                        model: root.radialConfigItems

                                        delegate: Item {
                                            readonly property real angle: (index / Math.max(1, root.radialConfigItems.length)) * (2 * Math.PI) - (Math.PI / 2)
                                            readonly property real nodeX: (radialPreviewBox.width / 2) + Math.cos(angle) * 58 - 18
                                            readonly property real nodeY: (radialPreviewBox.height / 2) + Math.sin(angle) * 58 - 18

                                            x: nodeX
                                            y: nodeY
                                            width: 36
                                            height: 36

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 18
                                                color: index === root.selectedRadialSlot ? (theme ? theme.accent : "#0078d4") : (prevNodeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : (theme ? theme.bgSurface : "#252526"))
                                                border.color: index === root.selectedRadialSlot ? (theme ? theme.textBright : "#ffffff") : (modelData.custom ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderSubtle : "#333333"))
                                                border.width: index === root.selectedRadialSlot ? 2 : 1
                                                scale: (index === root.selectedRadialSlot || prevNodeMa.containsMouse) ? 1.10 : 1.0
                                                Behavior on scale { NumberAnimation { duration: 100 } }

                                                Column {
                                                    anchors.centerIn: parent
                                                    width: parent.width - 4
                                                    spacing: 1
                                                    VectorIcon {
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        name: modelData.icon || "file"
                                                        size: 10
                                                        color: (index === root.selectedRadialSlot || prevNodeMa.containsMouse) ? "#ffffff" : (theme ? theme.textPrimary : "#cccccc")
                                                    }
                                                    Text {
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        text: modelData.label || ("Slot " + (index + 1))
                                                        color: (index === root.selectedRadialSlot || prevNodeMa.containsMouse) ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                                        font.pixelSize: 7
                                                        font.bold: index === root.selectedRadialSlot
                                                        elide: Text.ElideRight
                                                        width: parent.width
                                                        horizontalAlignment: Text.AlignHCenter
                                                    }
                                                }

                                                ToolTip.visible: prevNodeMa.containsMouse
                                                ToolTip.text: "Slot " + (index + 1) + ": " + (modelData.label || "") + (modelData.action ? " [" + modelData.action + "]" : "")

                                                MouseArea {
                                                    id: prevNodeMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: root.selectedRadialSlot = index
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 2. MIDDLE: RADIAL SLOTS (8 Fixed Slots)
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        text: "Radial Slots"
                                        color: theme ? theme.textBright : "#ffffff"
                                        font.pixelSize: 12
                                        font.bold: true
                                    }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        text: "Active: Slot " + (root.selectedRadialSlot + 1)
                                        color: theme ? theme.accent : "#38bdf8"
                                        font.pixelSize: 11
                                        font.bold: true
                                    }
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 10
                                    rowSpacing: 6

                                    Repeater {
                                        model: root.radialConfigItems

                                        delegate: Rectangle {
                                            Layout.fillWidth: true
                                            height: 38
                                            radius: 6
                                            color: index === root.selectedRadialSlot ? (theme ? theme.bgSurfaceActive : "#1f293d") : (slotMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#282d3b") : (theme ? theme.bgSurface : "#1e222d"))
                                            border.color: index === root.selectedRadialSlot ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333a4d")
                                            border.width: index === root.selectedRadialSlot ? 1.5 : 1

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 10
                                                spacing: 8

                                                Text {
                                                    text: "Radial Slot " + (index + 1)
                                                    color: index === root.selectedRadialSlot ? (theme ? theme.accent : "#38bdf8") : (theme ? theme.textMuted : "#888888")
                                                    font.pixelSize: 11
                                                    font.bold: index === root.selectedRadialSlot
                                                }

                                                Item { Layout.fillWidth: true }

                                                Rectangle {
                                                    height: 24
                                                    width: Math.max(90, slotLabelText.contentWidth + 24)
                                                    radius: 4
                                                    color: index === root.selectedRadialSlot ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgInput : "#141822")
                                                    border.color: theme ? theme.borderNormal : "#2c3345"
                                                    border.width: 1

                                                    RowLayout {
                                                        anchors.centerIn: parent
                                                        spacing: 4
                                                        VectorIcon {
                                                            name: modelData.icon || "file"
                                                            size: 10
                                                            color: index === root.selectedRadialSlot ? "#ffffff" : (theme ? theme.accent : "#38bdf8")
                                                        }
                                                        Text {
                                                            id: slotLabelText
                                                            text: modelData.label || "Empty"
                                                            color: index === root.selectedRadialSlot ? "#ffffff" : (theme ? theme.textPrimary : "#e2e8f0")
                                                            font.pixelSize: 11
                                                            font.bold: true
                                                        }
                                                    }
                                                }
                                            }

                                            MouseArea {
                                                id: slotMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.selectedRadialSlot = index
                                            }
                                        }
                                    }
                                }
                            }

                            // 3. BELOW: AVAILABLE ACTIONS
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: "Available Actions (Click an action to assign to Slot " + (root.selectedRadialSlot + 1) + ")"
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 12
                                    font.bold: true
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 10
                                    rowSpacing: 6

                                    Repeater {
                                        model: root.allAvailableActions

                                        delegate: Rectangle {
                                            id: actionCard
                                            readonly property bool isCardHovered: actionMa.containsMouse || editCustomMa.containsMouse || delCustomMa.containsMouse
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.preferredHeight: 44
                                            clip: true
                                            radius: 6
                                            color: isCardHovered ? (theme ? theme.bgSurfaceHover : "#282d3b") : (theme ? theme.bgSurface : "#1e222d")
                                            border.color: modelData.custom ? "#38bdf8" : (isCardHovered ? (theme ? theme.borderFocus : "#4b5563") : (theme ? theme.borderNormal : "#333a4d"))
                                            border.width: 1

                                            MouseArea {
                                                id: actionMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                z: 0
                                                onClicked: {
                                                    root.assignActionToSelectedSlot(modelData);
                                                }
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 10
                                                spacing: 8
                                                z: 1

                                                VectorIcon {
                                                    Layout.preferredWidth: 14
                                                    Layout.preferredHeight: 14
                                                    Layout.minimumWidth: 14
                                                    Layout.alignment: Qt.AlignVCenter
                                                    name: modelData.icon || "file"
                                                    size: 14
                                                    color: modelData.custom ? "#38bdf8" : (theme ? theme.accent : "#0078d4")
                                                }

                                                Column {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    Layout.alignment: Qt.AlignVCenter
                                                    clip: true
                                                    spacing: 1
                                                    Text {
                                                        width: parent.width
                                                        text: modelData.label
                                                        color: theme ? theme.textPrimary : "#ffffff"
                                                        font.pixelSize: 11
                                                        font.bold: true
                                                        elide: Text.ElideRight
                                                        maximumLineCount: 1
                                                    }
                                                    Text {
                                                        width: parent.width
                                                        text: modelData.custom ? ((modelData.action_type === "cmd" ? "CMD: " : "Bash: ") + (modelData.commands && modelData.commands.length > 1 ? (modelData.commands.length + " cmds: " + modelData.commands.join(" && ")) : (modelData.action || (modelData.commands ? modelData.commands.join(" ") : "")))) : (modelData.shortcut || "")
                                                        color: theme ? theme.textMuted : "#888888"
                                                        font.pixelSize: 9
                                                        elide: Text.ElideRight
                                                        maximumLineCount: 1
                                                    }
                                                }

                                                // Edit button for custom actions
                                                Rectangle {
                                                    visible: modelData.custom === true
                                                    Layout.preferredWidth: 22
                                                    Layout.minimumWidth: 22
                                                    Layout.preferredHeight: 22
                                                    Layout.alignment: Qt.AlignVCenter
                                                    radius: 3
                                                    color: editCustomMa.containsMouse ? (theme ? theme.accent : "#38bdf8") : "transparent"
                                                    VectorIcon {
                                                        anchors.centerIn: parent
                                                        name: "pencil"
                                                        size: 10
                                                        color: editCustomMa.containsMouse ? "#ffffff" : (theme ? theme.textMuted : "#888888")
                                                    }
                                                    ToolTip.visible: editCustomMa.containsMouse
                                                    ToolTip.text: "Edit commands"
                                                    MouseArea {
                                                        id: editCustomMa
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: function(mouse) {
                                                            mouse.accepted = true;
                                                            root.editingCustomActionId = modelData.id;
                                                            customNameInput.text = modelData.label || modelData.name || "";
                                                            customTypeCombo.currentIndex = ((modelData.action_type || "").toLowerCase() === "cmd") ? 1 : 0;
                                                            customCmdsInput.text = (modelData.commands && modelData.commands.length > 0)
                                                                ? modelData.commands.join("\n")
                                                                : (modelData.action || "");
                                                            customCmdsInput.forceActiveFocus();
                                                        }
                                                    }
                                                }

                                                // Delete button for custom actions
                                                Rectangle {
                                                    visible: modelData.custom === true
                                                    Layout.preferredWidth: 22
                                                    Layout.minimumWidth: 22
                                                    Layout.preferredHeight: 22
                                                    Layout.alignment: Qt.AlignVCenter
                                                    radius: 3
                                                    color: delCustomMa.containsMouse ? (theme ? theme.error : "#ef4444") : "transparent"
                                                    VectorIcon {
                                                        anchors.centerIn: parent
                                                        name: "close"
                                                        size: 9
                                                        color: delCustomMa.containsMouse ? "#ffffff" : (theme ? theme.textMuted : "#888888")
                                                    }
                                                    ToolTip.visible: delCustomMa.containsMouse
                                                    ToolTip.text: "Delete action"
                                                    MouseArea {
                                                        id: delCustomMa
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: function(mouse) {
                                                            mouse.accepted = true;
                                                            root.removeCustomAction(modelData.id);
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.preferredWidth: 56
                                                    Layout.minimumWidth: 56
                                                    Layout.preferredHeight: 22
                                                    Layout.alignment: Qt.AlignVCenter
                                                    radius: 4
                                                    color: actionMa.containsMouse ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgInput : "#141822")
                                                    border.color: theme ? theme.borderNormal : "#333a4d"
                                                    border.width: 1
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "Assign"
                                                        color: actionMa.containsMouse ? "#ffffff" : (theme ? theme.textSecondary : "#cccccc")
                                                        font.pixelSize: 10
                                                        font.bold: true
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 4. ADD CUSTOM ACTION (Supports Single or Multi-Command Sequences)
                            Rectangle {
                                Layout.fillWidth: true
                                radius: 6
                                color: theme ? theme.bgSurface : "#1e222d"
                                border.color: theme ? theme.borderNormal : "#333a4d"
                                border.width: 1
                                implicitHeight: customActionCol.implicitHeight + 20

                                ColumnLayout {
                                    id: customActionCol
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 8

                                    Text {
                                        text: root.editingCustomActionId !== ""
                                              ? ("Edit Custom Action: " + (customNameInput.text || "Custom"))
                                              : "+ Add Custom Action (Bash script or CMD sequence)"
                                        color: theme ? theme.accent : "#38bdf8"
                                        font.pixelSize: 11
                                        font.bold: true
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        TextField {
                                            id: customNameInput
                                            Layout.fillWidth: true
                                            height: 28
                                            placeholderText: "Action Name (e.g. Git Update, Deploy Script)"
                                            font.pixelSize: 11
                                            color: theme ? theme.textPrimary : "#ffffff"
                                            placeholderTextColor: theme ? theme.textMuted : "#666666"
                                            background: Rectangle {
                                                color: theme ? theme.bgInput : "#141822"
                                                border.color: theme ? theme.borderNormal : "#333a4d"
                                                radius: 4
                                            }
                                        }

                                        ComboBox {
                                            id: customTypeCombo
                                            Layout.preferredWidth: 90
                                            height: 28
                                            model: ["Bash", "CMD"]
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Text {
                                            text: "Commands (single command or multi-command sequence, one per line):"
                                            color: theme ? theme.textSecondary : "#a0a0a0"
                                            font.pixelSize: 10
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 76
                                            radius: 4
                                            color: theme ? theme.bgInput : "#141822"
                                            border.color: theme ? theme.borderNormal : "#333a4d"
                                            border.width: 1

                                            ScrollView {
                                                anchors.fill: parent
                                                anchors.margins: 6
                                                clip: true

                                                TextArea {
                                                    id: customCmdsInput
                                                    placeholderText: "git add .\ngit commit -m \"Update\"\ngit push"
                                                    font.pixelSize: 11
                                                    font.family: (theme && theme.fontFamily) ? theme.fontFamily : "Consolas, monospace"
                                                    color: theme ? theme.textPrimary : "#ffffff"
                                                    placeholderTextColor: theme ? theme.textMuted : "#666666"
                                                    wrapMode: TextEdit.NoWrap
                                                    selectByMouse: true
                                                    background: null
                                                }
                                            }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Item { Layout.fillWidth: true }

                                        Rectangle {
                                            visible: root.editingCustomActionId !== ""
                                            width: 72
                                            height: 28
                                            radius: 4
                                            color: cancelEditMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2f3d") : (theme ? theme.bgInput : "#141822")
                                            border.color: theme ? theme.borderNormal : "#333a4d"
                                            border.width: 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: "Cancel"
                                                color: theme ? theme.textPrimary : "#ffffff"
                                                font.pixelSize: 11
                                            }

                                            MouseArea {
                                                id: cancelEditMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.editingCustomActionId = "";
                                                    customNameInput.text = "";
                                                    customCmdsInput.text = "";
                                                    customTypeCombo.currentIndex = 0;
                                                }
                                            }
                                        }

                                        Rectangle {
                                            width: 108
                                            height: 28
                                            radius: 4
                                            color: addCustomBtnMa.containsMouse ? (theme ? theme.accentHover : "#1084d8") : (theme ? theme.accent : "#0078d4")

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.editingCustomActionId !== "" ? "Save Changes" : "Add Action"
                                                color: "#ffffff"
                                                font.pixelSize: 11
                                                font.bold: true
                                            }

                                            MouseArea {
                                                id: addCustomBtnMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    var name = (customNameInput.text || "").trim();
                                                    var rawCmds = (customCmdsInput.text || "").trim();
                                                    if (name.length > 0 && rawCmds.length > 0) {
                                                        var lines = rawCmds.split("\n");
                                                        var cmdList = [];
                                                        for (var i = 0; i < lines.length; i++) {
                                                            var line = lines[i].trim();
                                                            if (line.length > 0) {
                                                                cmdList.push(line);
                                                            }
                                                        }
                                                        if (cmdList.length > 0) {
                                                            if (root.editingCustomActionId !== "") {
                                                                root.updateCustomAction(root.editingCustomActionId, name, cmdList, customTypeCombo.currentText.toLowerCase());
                                                                root.editingCustomActionId = "";
                                                            } else {
                                                                root.addCustomAction(name, cmdList, customTypeCombo.currentText.toLowerCase());
                                                            }
                                                            customNameInput.text = "";
                                                            customCmdsInput.text = "";
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Item { Layout.fillHeight: true; Layout.preferredHeight: 16 }
                        }
                    }

                    // =========================================================
                    // 5. EXTENSIONS SETTINGS TAB
                    // =========================================================
                    ScrollView {
                        id: extensionsSettingsScroll
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Column {
                            width: Math.max(380, extensionsSettingsScroll.availableWidth)
                            spacing: 14

                            Text {
                                text: "Extension Settings"
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 15
                                font.bold: true
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                            }

                            Text {
                                text: "Configuration settings contributed by active Python extensions."
                                color: theme ? theme.textSecondary : "#858585"
                                font.pixelSize: 12
                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                            }

                            Item { width: 1; height: 4 }

                            // Empty State when no custom settings are registered
                            Rectangle {
                                width: parent.width
                                height: 70
                                radius: 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: theme ? theme.borderSubtle : "#333333"
                                visible: !extensionManager || !extensionManager.customSettings || extensionManager.customSettings.length === 0

                                RowLayout {
                                    anchors.centerIn: parent
                                    spacing: 10
                                    VectorIcon {
                                        name: "puzzle"
                                        size: 16
                                        color: theme ? theme.textMuted : "#656565"
                                    }
                                    Text {
                                        text: "No extension settings registered yet. When a Python extension calls api.settings, its controls appear here."
                                        color: theme ? theme.textMuted : "#656565"
                                        font.pixelSize: 11
                                        font.italic: true
                                    }
                                }
                            }

                            // Dynamic Settings Contributed by Extensions
                            Repeater {
                                model: (typeof extensionManager !== "undefined" && extensionManager && extensionManager.customSettings) ? extensionManager.customSettings : []
                                delegate: Rectangle {
                                    width: parent.width
                                    height: modelData.type === "slider" ? 64 : 52
                                    radius: theme ? theme.radiusSm : 4
                                    color: theme ? theme.bgSurface : "#252526"
                                    border.color: theme ? theme.borderSubtle : "#282828"
                                    border.width: 1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 16
                                        anchors.rightMargin: 16
                                        spacing: 12

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 2
                                            Text {
                                                text: modelData.title || modelData.key
                                                color: theme ? theme.textBright : "#ffffff"
                                                font.pixelSize: 12
                                                font.bold: true
                                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                            }
                                            Text {
                                                text: modelData.subtitle || ("Contributed by: " + (modelData.extension_id || ""))
                                                color: theme ? theme.textSecondary : "#858585"
                                                font.pixelSize: 11
                                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                                elide: Text.ElideRight
                                            }
                                        }

                                        // 1. Boolean Toggle Switch
                                        Rectangle {
                                            visible: modelData.type === "boolean"
                                            width: 36
                                            height: 20
                                            radius: 10
                                            color: modelData.value ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#444444")
                                            Behavior on color { ColorAnimation { duration: 120 } }

                                            Rectangle {
                                                width: 16
                                                height: 16
                                                radius: 8
                                                color: "#ffffff"
                                                y: 2
                                                x: modelData.value ? 18 : 2
                                                Behavior on x { NumberAnimation { duration: 120 } }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    extensionManager.setCustomSetting(modelData.extension_id, modelData.key, !modelData.value);
                                                }
                                            }
                                        }

                                        // 2. Slider
                                        RowLayout {
                                            visible: modelData.type === "slider"
                                            spacing: 8
                                            Slider {
                                                from: modelData.min_value !== undefined ? modelData.min_value : 0
                                                to: modelData.max_value !== undefined ? modelData.max_value : 100
                                                value: modelData.value !== undefined ? modelData.value : (modelData.default || 50)
                                                onMoved: extensionManager.setCustomSetting(modelData.extension_id, modelData.key, value)
                                            }
                                            Text {
                                                text: "" + Math.round(modelData.value || 0)
                                                font.pixelSize: 11
                                                font.bold: true
                                                color: theme ? theme.textBright : "#ffffff"
                                            }
                                        }

                                        // 3. Dropdown Selector
                                        ComboBox {
                                            visible: modelData.type === "select"
                                            model: modelData.options || []
                                            currentIndex: Math.max(0, model.indexOf(modelData.value || ""))
                                            onActivated: extensionManager.setCustomSetting(modelData.extension_id, modelData.key, currentText)
                                        }

                                        // 4. String Input
                                        Rectangle {
                                            visible: modelData.type === "string"
                                            width: 160
                                            height: 28
                                            radius: 4
                                            color: theme ? theme.bgPanel : "#181818"
                                            border.color: theme ? theme.borderNormal : "#333333"

                                            TextInput {
                                                anchors.fill: parent
                                                anchors.margins: 6
                                                verticalAlignment: Text.AlignVCenter
                                                text: "" + (modelData.value !== undefined ? modelData.value : "")
                                                color: theme ? theme.textBright : "#ffffff"
                                                font.pixelSize: 11
                                                onAccepted: extensionManager.setCustomSetting(modelData.extension_id, modelData.key, text)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // =========================================================
                    // 6. SEARCH RESULTS TAB (Lazy-instantiated only when searching)
                    // =========================================================
                    ScrollView {
                        id: searchScroll
                        clip: true
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Loader {
                            width: Math.max(380, searchScroll.availableWidth)
                            active: root.searchQuery.trim().length > 0
                            visible: active
                            sourceComponent: searchResultsContentComponent
                        }

                        Component {
                            id: searchResultsContentComponent

                            Column {
                                width: Math.max(380, searchScroll.availableWidth)
                                spacing: 12

                            RowLayout {
                                width: parent.width
                                spacing: 8

                                Text {
                                    text: "Search Results"
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 15
                                    font.bold: true
                                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                }

                                Text {
                                    text: "for '" + root.searchQuery + "'"
                                    color: theme ? theme.accent : "#0078d4"
                                    font.pixelSize: 13
                                    font.italic: true
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }
                            }

                            Item { width: 1; height: 4 }

                            // 1. AI Assistant (Beta)
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("AI Assistant (Beta)", "ChatGPT AI code assistant smart debugging inline chat workspace")
                                title: "AI Assistant (Beta)"
                                subtitle: "Enable ChatGPT AI code assistant, smart debugging, and workspace panel"
                                checked: theme ? theme.enableAI : true
                                onToggled: function(c) {
                                    if (theme) {
                                        theme.enableAI = c;
                                        theme.saveSettings();
                                    }
                                }
                            }

                            // 2. HTML File Run Target
                            Rectangle {
                                width: parent.width
                                height: 72
                                visible: root.matchesSearch("HTML File Run Target", "html htm run action radial menu f5 browser built-in live preview sandbox")
                                radius: theme ? theme.radiusSm : 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: theme ? theme.borderSubtle : "#282828"
                                border.width: 1

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            text: "HTML File Run Action (Radial Menu / F5)"
                                            color: theme ? theme.textPrimary : "#cccccc"
                                            font.pixelSize: 12
                                            font.bold: true
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 28
                                            radius: 3
                                            color: (!theme || theme.htmlRunTarget === "built_in") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgInput : "#1e1e1e")
                                            border.color: (!theme || theme.htmlRunTarget === "built_in") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 6
                                                VectorIcon { anchors.verticalCenter: parent.verticalCenter; name: "sparkles"; size: 10; color: "#ffffff" }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "Built-in Live Preview Tab"
                                                    color: (!theme || theme.htmlRunTarget === "built_in") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                                    font.pixelSize: 11
                                                    font.bold: (!theme || theme.htmlRunTarget === "built_in")
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (theme) {
                                                        theme.htmlRunTarget = "built_in";
                                                        theme.saveSettings();
                                                    }
                                                }
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 28
                                            radius: 3
                                            color: (theme && theme.htmlRunTarget === "browser") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgInput : "#1e1e1e")
                                            border.color: (theme && theme.htmlRunTarget === "browser") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 6
                                                VectorIcon { anchors.verticalCenter: parent.verticalCenter; name: "code"; size: 10; color: "#ffffff" }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "Default Web Browser"
                                                    color: (theme && theme.htmlRunTarget === "browser") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                                    font.pixelSize: 11
                                                    font.bold: (theme && theme.htmlRunTarget === "browser")
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (theme) {
                                                        theme.htmlRunTarget = "browser";
                                                        theme.saveSettings();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 3. Right-Click Context Menu Style
                            Rectangle {
                                width: parent.width
                                height: 56
                                visible: root.matchesSearch("Right-Click Context Menu", "radial hold and drag gesture standard popup menu mouse")
                                radius: theme ? theme.radiusSm : 4
                                color: theme ? theme.bgSurface : "#252526"
                                border.color: theme ? theme.borderSubtle : "#282828"
                                border.width: 1

                                Column {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 3

                                    Text {
                                        text: "Right-Click Context Menu"
                                        color: theme ? theme.textPrimary : "#cccccc"
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                    Text {
                                        text: "Choose radial gesture or classic popup menu"
                                        color: theme ? theme.textMuted : "#656565"
                                        font.pixelSize: 10
                                    }
                                }

                                Row {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 8

                                    Rectangle {
                                        width: 82
                                        height: 30
                                        radius: 3
                                        color: (theme && theme.contextMenuStyle === "radial") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgSurfaceHover : "#2a2d2e")

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Radial"
                                            color: (theme && theme.contextMenuStyle === "radial") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                            font.pixelSize: 11
                                            font.bold: (theme && theme.contextMenuStyle === "radial")
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: { if (theme) theme.contextMenuStyle = "radial"; }
                                        }
                                    }

                                    Rectangle {
                                        width: 82
                                        height: 30
                                        radius: 3
                                        color: (theme && theme.contextMenuStyle === "standard") ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgSurfaceHover : "#2a2d2e")

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Standard"
                                            color: (theme && theme.contextMenuStyle === "standard") ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                                            font.pixelSize: 11
                                            font.bold: (theme && theme.contextMenuStyle === "standard")
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: { if (theme) theme.contextMenuStyle = "standard"; }
                                        }
                                    }
                                }
                            }

                            // 4. Smooth Animations
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("Smooth UI Animations", "state transitions micro-interactions speed")
                                title: "Smooth UI Animations"
                                subtitle: "Enable smooth state transitions and micro-interactions"
                                checked: theme ? theme.enableAnimations : true
                                onToggled: function(c) { if (theme) theme.enableAnimations = c; }
                            }

                            // 5. Vinyl Spin Animation
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("Vinyl Spin Animation", "rotate record cover music playback spinning")
                                title: "Vinyl Spin Animation"
                                subtitle: "Rotate vinyl record cover during music playback"
                                checked: theme ? theme.enableVinylAnimation : true
                                onToggled: function(c) { if (theme) theme.enableVinylAnimation = c; }
                            }

                            // 6. Code Minimap
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("Code Minimap", "overview scroll minimap right edge code preview")
                                title: "Code Minimap"
                                subtitle: "Display live code overview scroll minimap on the right edge"
                                checked: theme ? theme.enableMinimap : true
                                onToggled: function(c) { if (theme) theme.enableMinimap = c; }
                            }

                            // 7. Line Numbers
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("Line Numbers Gutter", "display line numbers in editor gutter margin")
                                title: "Line Numbers Gutter"
                                subtitle: "Display line numbers in editor gutter"
                                checked: theme ? theme.enableLineNumbers : true
                                onToggled: function(c) { if (theme) theme.enableLineNumbers = c; }
                            }

                            // 8. Bracket Matching
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("Bracket Matching", "auto-closing quotes parenthesis curly brackets tags")
                                title: "Bracket Matching & Auto-Closing"
                                subtitle: "Automatically insert closing brackets and quotes"
                                checked: theme ? theme.enableBracketMatching : true
                                onToggled: function(c) { if (theme) theme.enableBracketMatching = c; }
                            }

                            // 9. Word Wrap
                            SettingToggleItem {
                                width: parent.width
                                visible: root.matchesSearch("Word Wrap", "wrap long lines fit editor width")
                                title: "Word Wrap"
                                subtitle: "Wrap long lines to fit within editor width"
                                checked: theme ? theme.enableWordWrap : false
                                onToggled: function(c) { if (theme) theme.enableWordWrap = c; }
                            }

                            // 10. Searchable Keyboard Shortcuts
                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Run Active File", "execute compile terminal runner f5")
                                title: "Run Active File"
                                subtitle: "Compile / execute active file in integrated terminal"
                                currentShortcut: theme ? theme.shortcutRun : "F5"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutRun = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Format Document", "prettify beautify indent language code formatting")
                                title: "Format Document"
                                subtitle: "Auto-format active code buffer according to language standard"
                                currentShortcut: theme ? theme.shortcutFormat : "Shift+Alt+F"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutFormat = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Save File", "save buffer to disk write")
                                title: "Save File"
                                subtitle: "Save modifications in active buffer to disk"
                                currentShortcut: theme ? theme.shortcutSave : "Ctrl+S"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutSave = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Save As", "save active buffer new filename")
                                title: "Save As"
                                subtitle: "Save active buffer with a new filename"
                                currentShortcut: theme ? theme.shortcutSaveAs : "Ctrl+Shift+S"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutSaveAs = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Toggle Integrated Terminal", "terminal powershell bash prompt")
                                title: "Toggle Integrated Terminal"
                                subtitle: "Show or hide bottom PowerShell / CMD terminal"
                                currentShortcut: theme ? theme.shortcutToggleTerminal : "Ctrl+`"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleTerminal = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Toggle Explorer Panel", "file tree project sidebar")
                                title: "Toggle Explorer Panel"
                                subtitle: "Show or hide left project file tree"
                                currentShortcut: theme ? theme.shortcutToggleExplorer : "Ctrl+B"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleExplorer = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Find in Buffer", "search find text occurrences")
                                title: "Find in Buffer"
                                subtitle: "Search for text matching query in active editor"
                                currentShortcut: theme ? theme.shortcutFind : "Ctrl+F"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutFind = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Find & Replace", "replace text occurrences buffer")
                                title: "Find & Replace"
                                subtitle: "Search and replace occurrences in active editor"
                                currentShortcut: theme ? theme.shortcutReplace : "Ctrl+H"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutReplace = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("New File", "create unsaved empty document")
                                title: "New File"
                                subtitle: "Create an empty unsaved document tab"
                                currentShortcut: theme ? theme.shortcutNewFile : "Ctrl+N"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutNewFile = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Open File", "open existing source code document")
                                title: "Open File"
                                subtitle: "Open an existing source code file"
                                currentShortcut: theme ? theme.shortcutOpenFile : "Ctrl+O"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutOpenFile = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Toggle AI Assistant", "chatgpt ai coding assistant smart chat")
                                title: "Toggle AI Assistant"
                                subtitle: "Open or close AI coding assistant panel"
                                currentShortcut: theme ? theme.shortcutToggleAI : "Ctrl+Shift+A"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleAI = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Toggle Music Player", "music audio stream lo-fi synthwave")
                                title: "Toggle Music Player"
                                subtitle: "Open or close music player streaming panel"
                                currentShortcut: theme ? theme.shortcutToggleMusic : "Ctrl+Shift+M"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutToggleMusic = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Toggle Line Comment", "comment uncomment code lines")
                                title: "Toggle Line Comment"
                                subtitle: "Comment or uncomment current line / selection"
                                currentShortcut: theme ? theme.shortcutComment : "Ctrl+/"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutComment = val; }
                            }

                            ShortcutSettingRow {
                                width: parent.width
                                visible: root.matchesSearch("Whiteboard Architecture Canvas", "visual diagram architecture canvas plan drawings")
                                title: "Whiteboard Architecture Canvas"
                                subtitle: "Open or close visual architecture design & plan canvas"
                                currentShortcut: theme ? theme.shortcutWhiteboard : "Ctrl+Alt+W"
                                onShortcutChanged: function(val) { if (theme) theme.shortcutWhiteboard = val; }
                            }

                            Item { width: 1; height: 16 }
                        }
                        }
                    }
                }
            }
        }
    }

    // Component: SettingToggleItem with Clean Spacing & Anchors
    component SettingToggleItem: Rectangle {
        property string title: ""
        property string subtitle: ""
        property bool checked: false
        signal toggled(bool c)

        height: subtitle ? 54 : 44
        radius: theme ? theme.radiusSm : 4
        color: theme ? theme.bgSurface : "#252526"
        border.color: theme ? theme.borderSubtle : "#282828"
        border.width: 1

        Column {
            anchors.left: parent.left
            anchors.leftMargin: 16
            anchors.right: pillSwitch.left
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3

            Text {
                text: title
                color: theme ? theme.textPrimary : "#cccccc"
                font.pixelSize: 12
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
            }

            Text {
                text: subtitle
                color: theme ? theme.textMuted : "#656565"
                font.pixelSize: 10
                visible: subtitle.length > 0
                elide: Text.ElideRight
                width: parent.width
            }
        }

        // Animated Pill Switch
        Rectangle {
            id: pillSwitch
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            width: 40
            height: 22
            radius: 11
            color: checked ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")

            Behavior on color {
                ColorAnimation { duration: 120 }
            }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                color: "#ffffff"
                x: checked ? 20 : 2
                anchors.verticalCenter: parent.verticalCenter

                Behavior on x {
                    NumberAnimation { duration: 120 }
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: toggled(!checked)
            }
        }
    }

    // Component: ShortcutSettingRow with Interactive Keybinding Recorder & Gesture Input
    component ShortcutSettingRow: Rectangle {
        id: scRow
        property string title: ""
        property string subtitle: ""
        property string currentShortcut: ""
        property bool isGesture: false
        property bool isRecording: false
        signal shortcutChanged(string val)

        visible: (root.activeCategoryIndex === 3 && typeof shortcutSearchInput !== "undefined" && shortcutSearchInput && shortcutSearchInput.text.trim().length > 0) ? root.matchesShortcutFilter(title, subtitle, currentShortcut) : true
        height: visible ? 52 : 0
        radius: theme ? theme.radiusSm : 4
        color: scRow.isRecording ? (theme ? theme.bgSurfaceActive : "#2a2d3e") : (theme ? theme.bgSurface : "#252526")
        border.color: scRow.isRecording ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderSubtle : "#282828")
        border.width: scRow.isRecording ? 1.5 : 1

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            spacing: 12

            Column {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    text: scRow.title
                    color: theme ? theme.textPrimary : "#cccccc"
                    font.pixelSize: 12
                    font.bold: true
                    elide: Text.ElideRight
                }

                Text {
                    text: scRow.subtitle
                    color: theme ? theme.textMuted : "#656565"
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }

            // Key Recording Badge / Button
            Rectangle {
                id: recorderBadge
                width: Math.max(120, scBadgeText.contentWidth + 20)
                height: 28
                radius: 4
                color: scRow.isRecording ? (theme ? theme.accent : "#0078d4") : (badgeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : (theme ? theme.bgInput : "#181818"))
                border.color: scRow.isRecording ? "#ffffff" : (theme ? theme.borderNormal : "#333333")
                border.width: 1
                focus: scRow.isRecording

                Row {
                    anchors.centerIn: parent
                    spacing: 6

                    VectorIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: scRow.isRecording ? "sparkles" : "keyboard"
                        size: 11
                        color: scRow.isRecording ? "#ffffff" : (theme ? theme.accent : "#0078d4")
                    }

                    Text {
                        id: scBadgeText
                        anchors.verticalCenter: parent.verticalCenter
                        text: scRow.isRecording ? "Press Keys..." : (scRow.currentShortcut || "Not Set")
                        color: scRow.isRecording ? "#ffffff" : (theme ? theme.textBright : "#ffffff")
                        font.pixelSize: 11
                        font.bold: true
                        font.family: theme ? theme.fontFamilyMono : "monospace"
                    }
                }

                MouseArea {
                    id: badgeMa
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor

                    onPressed: function(mouse) {
                        if (!scRow.isRecording) {
                            scRow.isRecording = true;
                            recorderBadge.forceActiveFocus();
                            mouse.accepted = true;
                            return;
                        }

                        // Capture mouse button + modifier combination
                        var parts = [];
                        if (mouse.modifiers & Qt.AltModifier) parts.push("Alt");
                        if (mouse.modifiers & Qt.ControlModifier) parts.push("Ctrl");
                        if (mouse.modifiers & Qt.ShiftModifier) parts.push("Shift");
                        if (mouse.modifiers & Qt.MetaModifier) parts.push("Meta");

                        var btnName = "Left Click";
                        if (mouse.button === Qt.RightButton) btnName = "Right Click";
                        else if (mouse.button === Qt.MiddleButton) btnName = "Middle Click";

                        parts.push(btnName);
                        var fullCombo = parts.join(" + ");
                        scRow.currentShortcut = fullCombo;
                        scRow.shortcutChanged(fullCombo);
                        if (theme && theme.saveSettings) {
                            theme.saveSettings();
                        }
                        scRow.isRecording = false;
                        mouse.accepted = true;
                    }
                }

                Keys.onShortcutOverride: function(event) {
                    if (scRow.isRecording) {
                        event.accepted = true;
                    }
                }

                Keys.onReleased: function(event) {
                    if (scRow.isRecording && (event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr || (event.modifiers & Qt.AltModifier))) {
                        event.accepted = true;
                    }
                }

                Keys.onPressed: function(event) {
                    if (!scRow.isRecording) return;

                    // Allow Escape to cancel recording without modifying shortcut
                    if (event.key === Qt.Key_Escape && !event.modifiers) {
                        scRow.isRecording = false;
                        event.accepted = true;
                        return;
                    }

                    // Ignore standalone modifier presses (wait for key combo)
                    if (event.key === Qt.Key_Control || event.key === Qt.Key_Shift ||
                        event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr || event.key === Qt.Key_Meta) {
                        event.accepted = true;
                        return;
                    }

                    var keyStr = "";
                    if (event.key >= Qt.Key_F1 && event.key <= Qt.Key_F12) {
                        keyStr = "F" + (event.key - Qt.Key_F1 + 1);
                    } else if (event.key >= Qt.Key_A && event.key <= Qt.Key_Z) {
                        keyStr = String.fromCharCode(event.key);
                    } else if (event.key >= Qt.Key_0 && event.key <= Qt.Key_9) {
                        keyStr = String.fromCharCode(event.key);
                    } else if (event.key === Qt.Key_QuoteLeft || event.key === Qt.Key_AsciiTilde) {
                        keyStr = "`";
                    } else if (event.key === Qt.Key_Slash) {
                        keyStr = "/";
                    } else if (event.key === Qt.Key_Backslash) {
                        keyStr = "\\";
                    } else if (event.key === Qt.Key_Minus) {
                        keyStr = "-";
                    } else if (event.key === Qt.Key_Equal || event.key === Qt.Key_Plus) {
                        keyStr = "=";
                    } else if (event.key === Qt.Key_Comma) {
                        keyStr = ",";
                    } else if (event.key === Qt.Key_Period) {
                        keyStr = ".";
                    } else if (event.key === Qt.Key_Semicolon) {
                        keyStr = ";";
                    } else if (event.key === Qt.Key_Apostrophe) {
                        keyStr = "'";
                    } else if (event.key === Qt.Key_BracketLeft) {
                        keyStr = "[";
                    } else if (event.key === Qt.Key_BracketRight) {
                        keyStr = "]";
                    } else if (event.key === Qt.Key_Tab) {
                        keyStr = "Tab";
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        keyStr = "Return";
                    } else if (event.key === Qt.Key_Space) {
                        keyStr = "Space";
                    } else if (event.key === Qt.Key_Delete) {
                        keyStr = "Del";
                    } else if (event.key === Qt.Key_Backspace) {
                        keyStr = "Backspace";
                    } else if (event.key === Qt.Key_Up) {
                        keyStr = "Up";
                    } else if (event.key === Qt.Key_Down) {
                        keyStr = "Down";
                    } else if (event.key === Qt.Key_Left) {
                        keyStr = "Left";
                    } else if (event.key === Qt.Key_Right) {
                        keyStr = "Right";
                    } else if (event.text && event.text.length > 0) {
                        keyStr = event.text.toUpperCase();
                    }

                    if (keyStr.length > 0) {
                        var parts = [];
                        if (event.modifiers & Qt.ControlModifier) parts.push("Ctrl");
                        if (event.modifiers & Qt.AltModifier) parts.push("Alt");
                        if (event.modifiers & Qt.ShiftModifier) parts.push("Shift");
                        if (event.modifiers & Qt.MetaModifier) parts.push("Meta");
                        parts.push(keyStr);

                        var fullCombo = parts.join("+");
                        scRow.currentShortcut = fullCombo;
                        scRow.shortcutChanged(fullCombo);
                        if (theme && theme.saveSettings) {
                            theme.saveSettings();
                        }
                        scRow.isRecording = false;
                        event.accepted = true;
                    }
                }
            }
        }
    }
}
