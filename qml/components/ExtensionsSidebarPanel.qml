import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtQuick.Dialogs
import QtCore
import "."

Rectangle {
    id: root

    color: (typeof theme !== "undefined" && theme) ? theme.bgSidebar : "#181818"
    clip: true

    signal extensionSelected(var extensionData)

    property string searchQuery: ""
    property string selectedCategory: "all" // "all", "installed", "marketplace", "frameworks", "formatters"
    property var allExtensions: []
    property var openVsxExtensions: []
    property var filteredExtensions: []
    property bool isSearchingOpenVsx: false
    property var installingMap: ({})
    property var statusMsgMap: ({})
    property var statusTypeMap: ({})

    Timer {
        id: filterDebounceTimer
        interval: 60
        repeat: false
        onTriggered: root._rebuildFilteredExtensions()
    }

    function _rebuildFilteredExtensions() {
        var list = root.allExtensions || [];
        var q = root.searchQuery.toLowerCase().trim();
        var cat = root.selectedCategory;

        var installedMap = {};
        for (var k = 0; k < list.length; k++) {
            var eid = (list[k].id || "").toLowerCase();
            installedMap[eid] = list[k];
            if (eid.startsWith("pod.") || eid.startsWith("dgx.")) {
                installedMap[eid.substring(4)] = list[k];
            } else {
                installedMap["pod." + eid] = list[k];
                installedMap["dgx." + eid] = list[k];
            }
        }

        if (cat === "marketplace") {
            var mList = root.openVsxExtensions || [];
            var mFiltered = [];
            for (var m = 0; m < mList.length; m++) {
                var mItem = Object.assign({}, mList[m]);
                var mKey = (mItem.id || "").toLowerCase();
                var isInst = Boolean(installedMap[mKey]) || ((typeof extensionManager !== "undefined" && extensionManager && extensionManager.is_extension_installed) ? extensionManager.is_extension_installed(mItem.id) : false);
                if (isInst) {
                    mItem.installed = true;
                    mItem.enabled = installedMap[mKey] ? installedMap[mKey].enabled : true;
                }
                if (q.length > 0) {
                    var mName = (mItem.name || "").toLowerCase();
                    var mDesc = (mItem.description || "").toLowerCase();
                    var mAuth = (mItem.author || "").toLowerCase();
                    if (mName.indexOf(q) === -1 && mDesc.indexOf(q) === -1 && mAuth.indexOf(q) === -1) {
                        continue;
                    }
                }
                mFiltered.push(mItem);
            }
            root.filteredExtensions = mFiltered;
            return;
        }

        var filtered = [];
        for (var i = 0; i < list.length; i++) {
            var ext = list[i];
            var name = (ext.name || "").toLowerCase();
            var desc = (ext.description || "").toLowerCase();
            var author = (ext.author || "").toLowerCase();
            var category = (ext.category || "").toLowerCase();

            if (q.length > 0 && name.indexOf(q) === -1 && desc.indexOf(q) === -1 && author.indexOf(q) === -1) {
                continue;
            }

            if (cat === "installed") {
                if (!ext.enabled) continue;
            } else if (cat === "frameworks") {
                if (category.indexOf("framework") === -1 && category.indexOf("game") === -1 && name.indexOf("framework") === -1 && name.indexOf("unity") === -1 && name.indexOf("godot") === -1 && name.indexOf("react") === -1 && name.indexOf("astro") === -1) {
                    continue;
                }
            } else if (cat === "formatters") {
                if (!ext.formatter && category.indexOf("formatter") === -1 && name.indexOf("formatter") === -1) {
                    continue;
                }
            }

            filtered.push(ext);
        }

        if (cat === "all") {
            var vsxList = root.openVsxExtensions || [];
            for (var j = 0; j < vsxList.length; j++) {
                var vExt = Object.assign({}, vsxList[j]);
                var vKey = (vExt.id || "").toLowerCase();
                var vInst = Boolean(installedMap[vKey]) || ((typeof extensionManager !== "undefined" && extensionManager && extensionManager.is_extension_installed) ? extensionManager.is_extension_installed(vExt.id) : false);
                if (!vInst) {
                    if (q.length > 0) {
                        var vName = (vExt.name || "").toLowerCase();
                        var vDesc = (vExt.description || "").toLowerCase();
                        var vAuth = (vExt.author || "").toLowerCase();
                        if (vName.indexOf(q) === -1 && vDesc.indexOf(q) === -1 && vAuth.indexOf(q) === -1) {
                            continue;
                        }
                    }
                    filtered.push(vExt);
                }
            }
        }

        root.filteredExtensions = filtered;
    }

    Timer {
        id: searchDebounceTimer
        interval: 350
        repeat: false
        onTriggered: {
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.search_open_vsx) {
                root.isSearchingOpenVsx = true;
                extensionManager.search_open_vsx(root.searchQuery);
            }
        }
    }

    onSearchQueryChanged: {
        filterDebounceTimer.restart();
        if (root.selectedCategory === "marketplace" || root.searchQuery.trim().length >= 2) {
            searchDebounceTimer.restart();
        }
    }

    onSelectedCategoryChanged: {
        root._rebuildFilteredExtensions();
        if (root.selectedCategory === "marketplace") {
            searchDebounceTimer.restart();
        }
    }

    function refreshExtensions() {
        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.refresh_installed_extensions_async) {
            extensionManager.refresh_installed_extensions_async();
        } else if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.get_installed_extensions) {
            root.allExtensions = extensionManager.get_installed_extensions();
            root._rebuildFilteredExtensions();
        } else if (typeof backend !== "undefined" && backend && backend.get_installed_extensions) {
            root.allExtensions = backend.get_installed_extensions();
            root._rebuildFilteredExtensions();
        } else {
            root.allExtensions = [];
            root._rebuildFilteredExtensions();
        }
    }

    property bool _vsxLoadedOnce: false

    onVisibleChanged: {
        if (visible && !_vsxLoadedOnce && typeof extensionManager !== "undefined" && extensionManager && extensionManager.search_open_vsx) {
            _vsxLoadedOnce = true;
            extensionManager.search_open_vsx("");
        }
    }

    Component.onCompleted: {
        refreshExtensions();
        if (visible && !_vsxLoadedOnce && typeof extensionManager !== "undefined" && extensionManager && extensionManager.search_open_vsx) {
            _vsxLoadedOnce = true;
            extensionManager.search_open_vsx("");
        }
    }

    Connections {
        target: typeof extensionManager !== "undefined" ? extensionManager : (typeof backend !== "undefined" ? backend : null)
        ignoreUnknownSignals: true
        function onInstalledExtensionsReady(items) {
            root.allExtensions = items || [];
            root._rebuildFilteredExtensions();
        }
        function onExtensionsChanged() {
            root.refreshExtensions();
        }
        function onOpenVsxSearchCompleted(results) {
            root.isSearchingOpenVsx = false;
            root.openVsxExtensions = results || [];
            root._rebuildFilteredExtensions();
        }
        function onOpenVsxInstallProgress(extId, status, message) {
            var newMap = Object.assign({}, root.installingMap);
            if (status === "done" || status === "error") {
                delete newMap[extId];
            } else {
                newMap[extId] = true;
            }
            root.installingMap = newMap;
            if (status === "done") {
                root.refreshExtensions();
                if (typeof theme !== "undefined" && theme && theme.refreshAvailableThemes) {
                    theme.refreshAvailableThemes();
                }
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification(message, "success", "Extensions");
                }
            } else if (status === "error") {
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification(message, "error", "Extensions");
                }
            }
        }
    }

    FileDialog {
        id: vsixFileDialog
        title: "Install Extension from VSIX / Package"
        nameFilters: ["Extension Packages (*.vsix *.dgxext *.zip)", "All Files (*.*)"]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        onAccepted: {
            var rawPath = selectedFile.toString();
            var cleanPath = rawPath.replace(/^(file:\/{3}|file:\/{2}|file:\/)/, "");
            cleanPath = decodeURIComponent(cleanPath);

            var ok = false;
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.install_local_extension) {
                ok = extensionManager.install_local_extension(cleanPath);
            } else if (typeof backend !== "undefined" && backend && backend.install_local_extension) {
                ok = backend.install_local_extension(cleanPath);
            }

            if (ok) {
                root.refreshExtensions();
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification("Extension package installed successfully!", "success", "Extensions");
                }
            } else {
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification("Failed to install package. Please ensure it contains a valid manifest.", "error", "Extensions");
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // 1. Sidebar Header (VS Code style EXTENSIONS title and top actions)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 35
            color: "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 8
                spacing: 6

                Text {
                    text: "EXTENSIONS"
                    font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                    font.pixelSize: 11
                    font.bold: true
                    color: (typeof theme !== "undefined" && theme) ? theme.textSecondary : "#858585"
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }

                // Install from VSIX button
                Rectangle {
                    width: 24
                    height: 24
                    radius: 3
                    color: vsixMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: "install"
                        size: 14
                        color: vsixMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textSecondary : "#858585")
                    }

                    ToolTip.visible: vsixMa.containsMouse
                    ToolTip.text: "Install from VSIX / Package..."
                    ToolTip.delay: 350

                    MouseArea {
                        id: vsixMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: vsixFileDialog.open()
                    }
                }

                // Refresh Button
                Rectangle {
                    width: 24
                    height: 24
                    radius: 3
                    color: refMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: "refresh"
                        size: 13
                        color: refMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textSecondary : "#858585")
                    }

                    ToolTip.visible: refMa.containsMouse
                    ToolTip.text: "Refresh Extensions"
                    ToolTip.delay: 350

                    MouseArea {
                        id: refMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.refreshExtensions()
                    }
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: (typeof theme !== "undefined" && theme) ? theme.borderSubtle : "#252525"
            }
        }

        // 2. Search Box
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            color: "transparent"

            Rectangle {
                anchors.fill: parent
                anchors.margins: 6
                radius: 4
                color: (typeof theme !== "undefined" && theme) ? theme.bgInput : "#222222"
                border.color: searchInput.activeFocus ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#333333")
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 6
                    spacing: 6

                    VectorIcon {
                        name: "search"
                        size: 13
                        color: (typeof theme !== "undefined" && theme) ? theme.textSecondary : "#858585"
                    }

                    TextInput {
                        id: searchInput
                        Layout.fillWidth: true
                        font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                        font.pixelSize: 12
                        color: (typeof theme !== "undefined" && theme) ? theme.textBright : "#ffffff"
                        clip: true
                        selectByMouse: true
                        text: root.searchQuery
                        onTextChanged: root.searchQuery = text

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: "Search Extensions..."
                            font: searchInput.font
                            color: (typeof theme !== "undefined" && theme) ? theme.textDisabled : "#666666"
                            visible: !searchInput.text && !searchInput.activeFocus
                        }
                    }

                    // Clear search button
                    Rectangle {
                        width: 16
                        height: 16
                        radius: 8
                        color: "transparent"
                        visible: searchInput.text.length > 0

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            font.pixelSize: 10
                            color: clrMa.containsMouse ? "#ffffff" : "#888888"
                        }

                        MouseArea {
                            id: clrMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: searchInput.text = ""
                        }
                    }
                }
            }
        }

        // 3. Category Filter Chips (All, Frameworks, Installed, Formatters)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            color: "transparent"

            Row {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 4

                Repeater {
                    model: [
                        { id: "all", label: "All" },
                        { id: "installed", label: "Installed" },
                        { id: "marketplace", label: "Open VSX" },
                        { id: "frameworks", label: "Frameworks" },
                        { id: "formatters", label: "Formatters" }
                    ]

                    Rectangle {
                        height: 22
                        width: chipText.implicitWidth + 14
                        radius: 11
                        color: root.selectedCategory === modelData.id
                               ? ((typeof theme !== "undefined" && theme) ? theme.accent : "#0078d4")
                               : (chipMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2d2d2d") : (theme ? theme.bgPanel : "#202020"))
                        border.color: (typeof theme !== "undefined" && theme) ? theme.borderSubtle : "#333333"
                        border.width: root.selectedCategory === modelData.id ? 0 : 1

                        Text {
                            id: chipText
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                            font.pixelSize: 10
                            font.bold: root.selectedCategory === modelData.id
                            color: root.selectedCategory === modelData.id
                                   ? "#ffffff"
                                   : (theme ? theme.textSecondary : "#999999")
                        }

                        MouseArea {
                            id: chipMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectedCategory = modelData.id
                        }
                    }
                }
            }
        }

        // 4. Extensions List
        ListView {
            id: extListView
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 0
            reuseItems: true
            cacheBuffer: 800
            boundsBehavior: Flickable.StopAtBounds

            model: root.filteredExtensions

            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                width: 6
            }

            delegate: Rectangle {
                id: extCard
                width: extListView.width
                height: 78
                clip: true
                color: cardMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#252525") : "transparent"

                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    height: 1
                    color: (typeof theme !== "undefined" && theme) ? theme.borderSubtle : "#222222"
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 14
                    anchors.topMargin: 8
                    anchors.bottomMargin: 9
                    spacing: 10

                    // Extension Icon Avatar
                    Rectangle {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        Layout.minimumWidth: 34
                        Layout.alignment: Qt.AlignVCenter
                        radius: 6
                        color: {
                            var n = (modelData.name || "").toLowerCase();
                            if (n.indexOf("yt music") !== -1 || n.indexOf("youtube") !== -1) return "#221212";
                            if (n.indexOf("react") !== -1) return "#087ea4";
                            if (n.indexOf("astro") !== -1) return "#bc52ee";
                            if (n.indexOf("unity") !== -1) return "#222c37";
                            if (n.indexOf("godot") !== -1 || n.indexOf("gdscript") !== -1) return "#1e293b";
                            if (n.indexOf("rust") !== -1) return "#b7410e";
                            if (n.indexOf("python") !== -1) return "#1e2633";
                            if (n.indexOf("c++") !== -1 || n.indexOf("c/") !== -1) return "#004482";
                            if (n.indexOf("c#") !== -1 || n.indexOf("csharp") !== -1) return "#241633";
                            if (n.indexOf("javascript") !== -1 || n.indexOf("typescript") !== -1) return "#1f1d14";
                            if (n.indexOf("go ") !== -1 || n === "go") return "#10242c";
                            if (n.indexOf("json") !== -1) return "#e5e7eb";
                            if (n.indexOf("qml") !== -1) return "#132619";
                            if (n.indexOf("volume") !== -1) return "#15232e";
                            return (theme ? theme.bgPanel : "#2a2d2e");
                        }
                        border.color: (theme ? theme.borderSubtle : "#3c3c3c")
                        border.width: 1

                        Image {
                            id: extAvatarImg
                            anchors.centerIn: parent
                            width: 22
                            height: 22
                            sourceSize: Qt.size(44, 44)
                            fillMode: Image.PreserveAspectFit
                            cache: true
                            asynchronous: true
                            source: {
                                var s = (modelData && (modelData.iconUrl || modelData.icon)) ? String(modelData.iconUrl || modelData.icon) : "";
                                return (s.indexOf("/") !== -1 || s.indexOf("\\") !== -1 || s.indexOf(".") !== -1) ? s : "";
                            }
                            visible: status === Image.Ready
                        }

                        VectorIcon {
                            anchors.centerIn: parent
                            name: {
                                var ic = (modelData && modelData.icon) ? String(modelData.icon) : "";
                                return (ic && ic.indexOf("/") === -1 && ic.indexOf(".") === -1) ? ic : "puzzle";
                            }
                            size: 16
                            color: "#ffffff"
                            visible: !extAvatarImg.visible
                        }
                    }

                    // Extension Info
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6

                            Text {
                                text: modelData.name || modelData.id
                                font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                                font.pixelSize: 12
                                font.bold: true
                                color: (typeof theme !== "undefined" && theme) ? theme.textBright : "#ffffff"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }

                            Text {
                                text: "v" + (modelData.version || "1.0.0")
                                font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                                font.pixelSize: 9
                                color: (typeof theme !== "undefined" && theme) ? theme.textDisabled : "#666666"
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: implicitWidth
                                maximumLineCount: 1
                            }
                        }

                        Text {
                            text: {
                                if (modelData.shortDescription) return modelData.shortDescription;
                                var d = String(modelData.description || "Extension package");
                                var nl = d.indexOf("\n");
                                return nl !== -1 ? d.substring(0, nl) : d;
                            }
                            font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                            font.pixelSize: 10
                            color: (typeof theme !== "undefined" && theme) ? theme.textSecondary : "#858585"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 8

                            Text {
                                text: modelData.author || "POD Studio"
                                font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                                font.pixelSize: 9
                                color: (typeof theme !== "undefined" && theme) ? theme.textDisabled : "#666666"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.alignment: Qt.AlignVCenter
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }

                            // Enable / Disable / Install Action
                            Rectangle {
                                id: actionBtn
                                objectName: "extActionBtn"
                                readonly property bool isInstalling: Boolean(root.installingMap[modelData.id])
                                readonly property bool isInstallAction: Boolean(modelData.is_marketplace && !modelData.installed)
                                Layout.preferredWidth: Math.max(isInstallAction ? 66 : 54, actionBtnRow.implicitWidth + 16)
                                Layout.minimumWidth: isInstallAction ? 66 : 54
                                Layout.preferredHeight: 20
                                Layout.alignment: Qt.AlignVCenter
                                radius: 3
                                color: isInstallAction
                                       ? ((typeof theme !== "undefined" && theme) ? theme.accent : "#0078d4")
                                       : (modelData.enabled
                                          ? ((typeof theme !== "undefined" && theme) ? theme.bgSurfaceHover : "#333333")
                                          : ((typeof theme !== "undefined" && theme) ? theme.accent : "#0078d4"))
                                border.color: isInstallAction
                                              ? "transparent"
                                              : ((typeof theme !== "undefined" && theme) ? theme.borderNormal : "#444444")
                                border.width: 1
                                opacity: isInstalling ? 0.6 : 1.0

                                Row {
                                    id: actionBtnRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    VectorIcon {
                                        visible: actionBtn.isInstallAction
                                        name: actionBtn.isInstalling ? "refresh" : "install"
                                        size: 10
                                        color: "#ffffff"
                                        anchors.verticalCenter: parent.verticalCenter
                                    }

                                    Text {
                                        text: {
                                            if (actionBtn.isInstalling) return "Installing…";
                                            if (actionBtn.isInstallAction) return "Install";
                                            return modelData.enabled ? "Disable" : "Enable";
                                        }
                                        font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                                        font.pixelSize: 9
                                        font.bold: true
                                        color: (modelData.enabled && !actionBtn.isInstallAction)
                                               ? ((typeof theme !== "undefined" && theme) ? theme.textPrimary : "#cccccc")
                                               : "#ffffff"
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: actionBtn.isInstalling ? Qt.ArrowCursor : Qt.PointingHandCursor
                                    onClicked: {
                                        if (actionBtn.isInstalling) return;
                                        if (actionBtn.isInstallAction) {
                                            var newMap = Object.assign({}, root.installingMap);
                                            newMap[modelData.id] = true;
                                            root.installingMap = newMap;
                                            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.install_from_open_vsx) {
                                                extensionManager.install_from_open_vsx(modelData.downloadUrl, modelData.id, modelData.name);
                                            }
                                            return;
                                        }
                                        var targetId = modelData.id;
                                        var newSt = !modelData.enabled;
                                        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.toggle_extension) {
                                            extensionManager.toggle_extension(targetId, newSt);
                                            root.refreshExtensions();
                                        } else if (typeof backend !== "undefined" && backend && backend.toggle_extension) {
                                            backend.toggle_extension(targetId, newSt);
                                            root.refreshExtensions();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                MouseArea {
                    id: cardMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    z: -1
                    onClicked: {
                        root.extensionSelected(modelData);
                    }
                }
            }

            // Empty placeholder
            Item {
                anchors.centerIn: parent
                width: parent.width - 40
                height: 120
                visible: extListView.count === 0

                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: 8

                    VectorIcon {
                        name: "puzzle"
                        size: 28
                        color: (typeof theme !== "undefined" && theme) ? theme.textDisabled : "#555555"
                        Layout.alignment: Qt.AlignHCenter
                    }

                    Text {
                        text: root.searchQuery ? "No matching extensions found." : "No extensions available."
                        font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                        font.pixelSize: 11
                        color: (typeof theme !== "undefined" && theme) ? theme.textDisabled : "#666666"
                        Layout.alignment: Qt.AlignHCenter
                    }
                }
            }
        }

        // 5. Bottom "Install from VSIX" Quick Action Bar
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            color: (typeof theme !== "undefined" && theme) ? theme.bgPanel : "#202020"
            border.color: (typeof theme !== "undefined" && theme) ? theme.borderSubtle : "#282828"
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 6

                VectorIcon {
                    name: "puzzle"
                    size: 13
                    color: (typeof theme !== "undefined" && theme) ? theme.accent : "#0078d4"
                }

                Text {
                    text: "Install from VSIX..."
                    font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamily : "Segoe UI"
                    font.pixelSize: 11
                    color: btmVsixMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                    Layout.fillWidth: true
                }
            }

            MouseArea {
                id: btmVsixMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: vsixFileDialog.open()
            }
        }
    }
}

