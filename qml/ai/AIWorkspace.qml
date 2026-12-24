import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "../components"
import "CodeExtractor.js" as CodeExtractor

Rectangle {
    id: root

    property string aiStatus: "idle" // "idle", "thinking", "streaming", "error"
    property var pendingSelectionContext: null
    property var activeSelectionContext: null
    property var attachedImages: []

    function _toFileUrl(localPath) {
        if (!localPath) return "";
        if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.path_to_file_url) {
            return aiBackend.path_to_file_url(localPath);
        }
        var p = String(localPath).replace(/\\/g, "/");
        if (p.indexOf("file://") === 0) return p;
        return (p.length > 1 && p[1] === ":") ? ("file:///" + p) : ("file://" + p);
    }

    function addImagePath(rawPath) {
        var norm = String(rawPath || "").trim();
        if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.normalize_image_url) {
            norm = aiBackend.normalize_image_url(norm);
        }
        if (!norm) return;
        for (var i = 0; i < root.attachedImages.length; i++) {
            if (root.attachedImages[i].path === norm) return;
        }
        var parts = norm.replace(/\\/g, "/").split("/");
        var fname = parts[parts.length - 1] || "image.png";
        var next = root.attachedImages.slice();
        next.push({ path: norm, url: root._toFileUrl(norm), name: fname });
        root.attachedImages = next;
    }

    function addImageUrls(urlList) {
        if (!urlList) return;
        for (var i = 0; i < urlList.length; i++) {
            root.addImagePath(String(urlList[i]));
        }
    }

    function removeAttachedImage(idx) {
        if (idx < 0 || idx >= root.attachedImages.length) return;
        var next = root.attachedImages.slice();
        next.splice(idx, 1);
        root.attachedImages = next;
    }

    function clearAttachedImages() {
        root.attachedImages = [];
    }

    signal insertCodeRequested(string code)
    signal replaceSelectionRequested(int startPos, int endPos, string newCode, string originalText)
    signal aiReplacementStarted(int startPos, int endPos, string originalText)
    signal aiReplacementReady(int startPos, int endPos, string newCode, string originalText)
    signal aiReplacementFailed()
    signal closeRequested()

    color: theme ? theme.bgSidebar : "#181818"

    Component.onCompleted: {
        CodeExtractor.setDebugLogging(typeof aiBackend !== "undefined" && aiBackend && aiBackend.aiDebugEnabled === true);
    }

    // Disabled Overlay when AI Assistant is turned off in Settings
    Rectangle {
        anchors.fill: parent
        color: theme ? theme.bgSidebar : "#181818"
        visible: theme ? !theme.enableAI : false
        z: 20

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width - 32
            spacing: 12

            VectorIcon {
                Layout.alignment: Qt.AlignHCenter
                name: "sparkles"
                size: 24
                color: theme ? theme.textMuted : "#656565"
            }

            Text {
                text: "AI Assistant (Beta) Disabled"
                color: theme ? theme.textBright : "#ffffff"
                font.pixelSize: 13
                font.bold: true
                horizontalAlignment: Text.AlignHCenter
                Layout.fillWidth: true
            }

            Text {
                text: "AI features are currently turned off in Settings. You can enable them anytime in Preferences."
                color: theme ? theme.textSecondary : "#858585"
                font.pixelSize: 11
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                Layout.fillWidth: true
            }

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                width: 110
                height: 28
                radius: 4
                color: enableAiMa.containsMouse ? (theme ? theme.accentHover : "#1084d8") : (theme ? theme.accent : "#0078d4")

                Text {
                    anchors.centerIn: parent
                    text: "Turn On AI"
                    color: "#ffffff"
                    font.pixelSize: 11
                    font.bold: true
                }

                MouseArea {
                    id: enableAiMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (theme) {
                            theme.enableAI = true;
                            theme.saveSettings();
                        }
                    }
                }
            }
        }
    }

    ListModel {
        id: chatHistoryModel

        Component.onCompleted: {
            append({
                msgId: "welcome_1",
                role: "assistant",
                content: "Pod AI Assistant ready. Ask questions, generate functions, or debug code.",
                isStreaming: false,
                isSelectionRequest: false,
                selectionStart: -1,
                selectionEnd: -1,
                originalSelectedText: "",
                languageId: "",
                imageUrlsJson: ""
            });
        }
    }

    property string _pendingStreamMsgId: ""
    property string _pendingStreamChunks: ""

    function _scrollIfNearBottom() {
        if (chatListView.atYEnd || chatListView.contentHeight <= chatListView.height + 120) {
            chatListView.positionViewAtEnd();
        }
    }

    function _appendChatMessage(obj) {
        if (chatHistoryModel.count >= 200) {
            chatHistoryModel.remove(0, chatHistoryModel.count - 199);
        }
        chatHistoryModel.append(obj);
    }

    function _flushPendingStreamChunks() {
        var msgId = root._pendingStreamMsgId;
        var chunk = root._pendingStreamChunks;
        if (!msgId || !chunk) return;
        root._pendingStreamChunks = "";
        var ctx = root.activeSelectionContext;
        for (var i = chatHistoryModel.count - 1; i >= 0; i--) {
            if (chatHistoryModel.get(i).msgId === msgId) {
                var current = chatHistoryModel.get(i).content;
                chatHistoryModel.setProperty(i, "content", current + chunk);
                chatHistoryModel.setProperty(i, "isStreaming", true);
                root._scrollIfNearBottom();
                return;
            }
        }
        root._appendChatMessage({
            msgId: msgId,
            role: "assistant",
            content: chunk,
            isStreaming: true,
            isSelectionRequest: ctx ? (ctx.isSelectionRequest || false) : false,
            selectionStart: ctx ? (ctx.selectionStart !== undefined ? ctx.selectionStart : -1) : -1,
            selectionEnd: ctx ? (ctx.selectionEnd !== undefined ? ctx.selectionEnd : -1) : -1,
            originalSelectedText: ctx ? (ctx.originalSelectedText || "") : "",
            languageId: ctx ? (ctx.languageId || "") : ""
        });
        root._scrollIfNearBottom();
    }

    Timer {
        id: streamFlushTimer
        interval: 60
        repeat: false
        onTriggered: root._flushPendingStreamChunks()
    }

    Connections {
        target: typeof aiBackend !== "undefined" ? aiBackend : null
        ignoreUnknownSignals: true

        function onMessageReceived(msgId, role, content) {
            if (root._pendingStreamMsgId === msgId) {
                streamFlushTimer.stop();
                root._pendingStreamChunks = "";
                root._pendingStreamMsgId = "";
            } else if (root._pendingStreamChunks.length > 0) {
                streamFlushTimer.stop();
                root._flushPendingStreamChunks();
            }
            var ctx = root.activeSelectionContext;
            for (var i = 0; i < chatHistoryModel.count; i++) {
                if (chatHistoryModel.get(i).msgId === msgId) {
                    chatHistoryModel.setProperty(i, "content", content);
                    chatHistoryModel.setProperty(i, "isStreaming", false);
                    if (role === "assistant" && ctx) {
                        chatHistoryModel.setProperty(i, "isSelectionRequest", ctx.isSelectionRequest || false);
                        chatHistoryModel.setProperty(i, "selectionStart", ctx.selectionStart !== undefined ? ctx.selectionStart : -1);
                        chatHistoryModel.setProperty(i, "selectionEnd", ctx.selectionEnd !== undefined ? ctx.selectionEnd : -1);
                        chatHistoryModel.setProperty(i, "originalSelectedText", ctx.originalSelectedText || "");
                        chatHistoryModel.setProperty(i, "languageId", ctx.languageId || "");
                        if (ctx.isSelectionRequest) {
                            var parseRes = CodeExtractor.parseReplacementResponse(content, ctx.languageId, ctx.originalSelectedText, ctx);
                            if (parseRes.status === "replacement" && parseRes.code && parseRes.code.trim().length > 0) {
                                if (ctx.originalSelectedText && parseRes.code.trim() === ctx.originalSelectedText.trim()) {
                                    root.aiReplacementFailed();
                                } else {
                                    root.aiReplacementReady(ctx.selectionStart, ctx.selectionEnd, parseRes.code, ctx.originalSelectedText);
                                }
                            } else {
                                root.aiReplacementFailed();
                            }
                        }
                    }
                    root._scrollIfNearBottom();
                    return;
                }
            }
            root._appendChatMessage({
                msgId: msgId,
                role: role,
                content: content,
                isStreaming: false,
                isSelectionRequest: (role === "assistant" && ctx) ? (ctx.isSelectionRequest || false) : false,
                selectionStart: (role === "assistant" && ctx) ? (ctx.selectionStart !== undefined ? ctx.selectionStart : -1) : -1,
                selectionEnd: (role === "assistant" && ctx) ? (ctx.selectionEnd !== undefined ? ctx.selectionEnd : -1) : -1,
                originalSelectedText: (role === "assistant" && ctx) ? (ctx.originalSelectedText || "") : "",
                languageId: (role === "assistant" && ctx) ? (ctx.languageId || "") : "",
                imageUrlsJson: ""
            });
            if (role === "assistant" && ctx && ctx.isSelectionRequest) {
                var parseRes2 = CodeExtractor.parseReplacementResponse(content, ctx.languageId, ctx.originalSelectedText, ctx);
                if (parseRes2.status === "replacement" && parseRes2.code && parseRes2.code.trim().length > 0) {
                    if (ctx.originalSelectedText && parseRes2.code.trim() === ctx.originalSelectedText.trim()) {
                        root.aiReplacementFailed();
                    } else {
                        root.aiReplacementReady(ctx.selectionStart, ctx.selectionEnd, parseRes2.code, ctx.originalSelectedText);
                    }
                } else {
                    root.aiReplacementFailed();
                }
            }
            root._scrollIfNearBottom();
        }

        function onChunkReceived(msgId, chunk) {
            if (!chunk) return;
            if (root._pendingStreamMsgId !== "" && root._pendingStreamMsgId !== msgId) {
                streamFlushTimer.stop();
                root._flushPendingStreamChunks();
            }
            root._pendingStreamMsgId = msgId;
            root._pendingStreamChunks += chunk;
            if (!streamFlushTimer.running) {
                streamFlushTimer.start();
            }
        }

        function onUserImagesAttached(msgId, urlList) {
            if (!msgId || !urlList) return;
            var jsonStr = JSON.stringify(urlList);
            for (var i = chatHistoryModel.count - 1; i >= 0; i--) {
                if (chatHistoryModel.get(i).msgId === msgId) {
                    chatHistoryModel.setProperty(i, "imageUrlsJson", jsonStr);
                    root._scrollIfNearBottom();
                    return;
                }
            }
        }

        function onStatusChanged(status) {
            root.aiStatus = status;
        }

        function onErrorOccurred(err) {
            streamFlushTimer.stop();
            root._flushPendingStreamChunks();
            for (var i = 0; i < chatHistoryModel.count; i++) {
                if (chatHistoryModel.get(i).msgId === root._pendingStreamMsgId) {
                    chatHistoryModel.setProperty(i, "isStreaming", false);
                }
            }
            root._pendingStreamMsgId = "";
            root._pendingStreamChunks = "";
            root._appendChatMessage({
                msgId: "err_" + Date.now(),
                role: "assistant",
                content: "Error: " + err,
                isStreaming: false,
                isSelectionRequest: false,
                selectionStart: -1,
                selectionEnd: -1,
                originalSelectedText: "",
                languageId: "",
                imageUrlsJson: ""
            });
            root.aiStatus = "idle";
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // 1. Header with Clear and Close Buttons
        Rectangle {
            Layout.fillWidth: true
            height: 28
            color: theme ? theme.bgHeader : "#181818"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 6
                spacing: 4

                Text {
                    text: "AI ASSISTANT"
                    color: theme ? theme.textSecondary : "#858585"
                    font.pixelSize: 11
                    font.bold: true
                    font.letterSpacing: 0.5
                    Layout.fillWidth: true
                }

                // Clear Chat
                Rectangle {
                    width: 20
                    height: 20
                    radius: 2
                    color: clearMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: "refresh"
                        size: 10
                        color: theme ? theme.textSecondary : "#858585"
                    }

                    ToolTip.visible: clearMa.containsMouse
                    ToolTip.text: "Clear Chat"

                    MouseArea {
                        id: clearMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            chatHistoryModel.clear();
                            chatHistoryModel.append({
                                msgId: "welcome_" + Date.now(),
                                role: "assistant",
                                content: "Pod AI Assistant ready. Ask questions, generate functions, or debug code.",
                                isSelectionRequest: false,
                                selectionStart: -1,
                                selectionEnd: -1,
                                originalSelectedText: "",
                                languageId: "",
                                imageUrlsJson: ""
                            });
                            root.pendingSelectionContext = null;
                            root.activeSelectionContext = null;
                            root.clearAttachedImages();
                            root.aiStatus = "idle";
                            if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.clear_chat) {
                                aiBackend.clear_chat();
                            }
                        }
                    }
                }

                // Close Button (x)
                Rectangle {
                    width: 20
                    height: 20
                    radius: 2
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

        // 2. Chat Conversation
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: chatListView
                anchors.fill: parent
                anchors.margins: 6
                model: chatHistoryModel
                spacing: 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                    width: 8
                    active: true
                }

                delegate: ChatMessageItem {
                    role: model.role
                    contentText: model.content
                    isStreaming: model.isStreaming === true
                    isSelectionRequest: model.isSelectionRequest || false
                    selectionStart: model.selectionStart !== undefined ? model.selectionStart : -1
                    selectionEnd: model.selectionEnd !== undefined ? model.selectionEnd : -1
                    originalSelectedText: model.originalSelectedText || ""
                    languageId: model.languageId || ""
                    imageUrlsJson: model.imageUrlsJson || ""
                    width: chatListView.width

                    onInsertCodeRequested: function(code) {
                        root.insertCodeRequested(code);
                    }

                    onReplaceSelectionRequested: function(startPos, endPos, code, originalText) {
                        root.replaceSelectionRequested(startPos, endPos, code, originalText);
                    }
                }
            }
        }

        // 3. Attached Image Previews (drag-and-drop or Ctrl+V paste)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: root.attachedImages.length > 0 ? 58 : 0
            visible: root.attachedImages.length > 0
            color: theme ? theme.bgPanel : "#181818"
            border.color: theme ? theme.borderSubtle : "#282828"
            border.width: 1

            Row {
                anchors.fill: parent
                anchors.margins: 6
                spacing: 6

                Repeater {
                    model: root.attachedImages

                    delegate: Rectangle {
                        width: 46
                        height: 46
                        radius: 4
                        color: theme ? theme.bgSurface : "#252526"
                        border.color: theme ? theme.borderNormal : "#3a3a3a"
                        border.width: 1
                        clip: true

                        Image {
                            anchors.fill: parent
                            source: modelData.url
                            sourceSize: Qt.size(92, 92)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                        }

                        ToolTip.visible: previewHover.containsMouse
                        ToolTip.text: modelData.name || "Image"

                        MouseArea {
                            id: previewHover
                            anchors.fill: parent
                            hoverEnabled: true
                        }

                        Rectangle {
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.margins: 2
                            width: 14
                            height: 14
                            radius: 7
                            color: removeImgMa.containsMouse ? "#ef4444" : "#cc000000"

                            VectorIcon {
                                anchors.centerIn: parent
                                name: "close"
                                size: 7
                                color: "#ffffff"
                            }

                            MouseArea {
                                id: removeImgMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.removeAttachedImage(index)
                            }
                        }
                    }
                }
            }
        }

        // 4. Input Area
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(38, Math.min(110, inputTextArea.contentHeight + 16))
            color: theme ? theme.bgPanel : "#181818"
            clip: true

            RowLayout {
                anchors.fill: parent
                anchors.margins: 4
                spacing: 4

                Flickable {
                    id: inputFlickable
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: width
                    contentHeight: inputTextArea.implicitHeight
                    flickableDirection: Flickable.VerticalFlick
                    boundsBehavior: Flickable.StopAtBounds

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        width: 4
                    }

                    TextArea {
                        id: inputTextArea
                        width: inputFlickable.width
                        placeholderText: "Ask AI..."
                        placeholderTextColor: theme ? theme.textMuted : "#656565"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        font.family: theme ? theme.fontFamilyUi : "sans-serif"
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        background: null

                        onCursorRectangleChanged: {
                            var r = cursorRectangle;
                            if (r.y < inputFlickable.contentY) {
                                inputFlickable.contentY = r.y;
                            } else if (r.y + r.height > inputFlickable.contentY + inputFlickable.height) {
                                inputFlickable.contentY = r.y + r.height - inputFlickable.height;
                            }
                        }

                        Keys.onPressed: function(event) {
                            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_V) {
                                if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.clipboard_has_image && aiBackend.clipboard_has_image()) {
                                    var pasted = aiBackend.paste_clipboard_images();
                                    if (pasted && pasted.length > 0) {
                                        root.addImageUrls(pasted);
                                        event.accepted = true;
                                        return;
                                    }
                                }
                            }
                            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) {
                                root.submitPrompt();
                                event.accepted = true;
                            }
                        }
                    }
                }

                // Send Button
                Rectangle {
                    width: 24
                    height: 24
                    radius: 2
                    color: sendMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: root.aiStatus === "thinking" || root.aiStatus === "streaming" ? "stop" : "next"
                        size: 11
                        color: theme ? theme.accent : "#0078d4"
                    }

                    MouseArea {
                        id: sendMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.aiStatus === "thinking" || root.aiStatus === "streaming") {
                                if (typeof aiBackend !== "undefined" && aiBackend) {
                                    aiBackend.cancel();
                                }
                                root.aiStatus = "idle";
                            } else {
                                root.submitPrompt();
                            }
                        }
                    }
                }
            }
        }
    }

    function askAboutSelection(code, startPos, endPos, langId, customPrompt, surroundingContext, totalDocLength) {
        var langTag = (langId || "").toLowerCase().trim();
        var docLen = (totalDocLength !== undefined && totalDocLength > 0) ? totalDocLength : (code ? code.length : -1);
        var isFullFile = (startPos === 0 && docLen > 0 && endPos >= docLen) || (code && docLen > 0 && code.length >= docLen);

        var isCustom = (customPrompt && customPrompt.trim().length > 0);
        var exactTestedPrompt = (
            "Fix the bug in the following code. Make only the changes necessary to fix the actual problem.\n\n" +
            "Rules:\n\n" +
            "1. Return the complete corrected version of the provided code, preserving its original structure.\n" +
            "2. Do not add new features, autocomplete incomplete code, or write code that was not present in the original.\n" +
            "3. Do not add imports, functions, classes, comments, examples, or extra lines unless they are strictly necessary to fix the bug.\n" +
            "4. If the code is already correct, return it unchanged.\n" +
            "5. If the intended behavior is ambiguous, explain what is unclear instead of guessing.\n" +
            "6. Preserve existing variable names, formatting, and logic wherever possible.\n" +
            "7. Do not refactor or optimize unrelated code.\n" +
            "8. Return the corrected code in a single code block. Briefly explain the exact change outside the code block.\n\n" +
            "Here is the code to fix:"
        );

        var codeBlock = "```" + (langTag || "") + "\n" + code + "\n```";
        var fullPrompt = isCustom ? (customPrompt.trim() + "\n\n" + codeBlock) : (exactTestedPrompt + "\n\n" + codeBlock);

        root.pendingSelectionContext = {
            isSelectionRequest: true,
            selectionStart: (startPos !== undefined ? startPos : -1),
            selectionEnd: (endPos !== undefined ? endPos : -1),
            originalSelectedText: code,
            languageId: langTag,
            surroundingContext: "",
            totalDocLength: docLen,
            isFullFile: isFullFile,
            internalInstruction: ""
        };

        if (startPos !== undefined && startPos >= 0) {
            root.aiReplacementStarted(startPos, endPos, code);
        }

        if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.aiDebugEnabled === true) {
            var pFirst20 = (fullPrompt || "").substring(0, 20);
            var pLast20 = (fullPrompt || "").length > 20 ? (fullPrompt || "").substring((fullPrompt || "").length - 20) : (fullPrompt || "");
            console.log("[AI_DIAGNOSTIC_STAGE_2] === EXACT FINAL PROMPT SENT TO AI ===");
            console.log("[AI_DIAGNOSTIC_STAGE_2] Length: " + (fullPrompt ? fullPrompt.length : 0));
            console.log("[AI_DIAGNOSTIC_STAGE_2] First 20 chars: " + JSON.stringify(pFirst20));
            console.log("[AI_DIAGNOSTIC_STAGE_2] Last 20 chars: " + JSON.stringify(pLast20));
            console.log("[AI_DIAGNOSTIC_STAGE_2] Full prompt (with whitespace visible): " + JSON.stringify(fullPrompt || ""));
        }

        submitPrompt(fullPrompt);
    }

    function askAboutCode(code) {
        askAboutSelection(code, -1, -1, "", "", "", -1);
    }

    function sendDirectPrompt(promptText) {
        if (!promptText || promptText.trim().length === 0) return;
        submitPrompt(promptText.trim());
    }

    function submitPrompt(directQuery) {
        var query = (directQuery !== undefined && typeof directQuery === "string") ? directQuery.trim() : inputTextArea.text.trim();
        var imgs = (directQuery === undefined) ? root.attachedImages.slice() : [];
        if (!query && imgs.length === 0) return;

        var imgPaths = [];
        var imgUrls = [];
        for (var i = 0; i < imgs.length; i++) {
            imgPaths.push(imgs[i].path);
            imgUrls.push(imgs[i].url);
        }

        if (directQuery === undefined) {
            inputTextArea.text = "";
            root.clearAttachedImages();
        }

        var context = root.pendingSelectionContext;
        root.pendingSelectionContext = null;
        root.activeSelectionContext = context;

        var internalInstr = context && context.internalInstruction ? context.internalInstruction : "";

        if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.send_message) {
            if (imgPaths.length > 0) {
                aiBackend.send_message(query, internalInstr, imgPaths);
            } else {
                aiBackend.send_message(query, internalInstr);
            }
        } else {
            root._appendChatMessage({
                msgId: "usr_" + Date.now(),
                role: "user",
                content: query,
                isStreaming: false,
                isSelectionRequest: context ? context.isSelectionRequest : false,
                selectionStart: context ? context.selectionStart : -1,
                selectionEnd: context ? context.selectionEnd : -1,
                originalSelectedText: context ? context.originalSelectedText : "",
                languageId: context ? context.languageId : "",
                imageUrlsJson: imgUrls.length > 0 ? JSON.stringify(imgUrls) : ""
            });

            root.aiStatus = "thinking";
            simTimer.targetContext = context;
            simTimer.targetQuery = query;
            simTimer.restart();
        }
    }

    Timer {
        id: simTimer
        interval: 400
        repeat: false
        property var targetContext: null
        property string targetQuery: ""
        onTriggered: {
            root.aiStatus = "idle";
            var ctx = simTimer.targetContext;
            var responseContent = "The issue was corrected in the selection.\n\n[Fixed Code]\n```" + (ctx ? ctx.languageId : "") + "\n" + (ctx ? ctx.originalSelectedText : "// corrected code") + "\n```";
            root._appendChatMessage({
                msgId: "ai_" + Date.now(),
                role: "assistant",
                content: responseContent,
                isStreaming: false,
                isSelectionRequest: ctx ? (ctx.isSelectionRequest || false) : false,
                selectionStart: ctx ? (ctx.selectionStart !== undefined ? ctx.selectionStart : -1) : -1,
                selectionEnd: ctx ? (ctx.selectionEnd !== undefined ? ctx.selectionEnd : -1) : -1,
                originalSelectedText: ctx ? (ctx.originalSelectedText || "") : "",
                languageId: ctx ? (ctx.languageId || "") : "",
                imageUrlsJson: ""
            });
            if (ctx && ctx.isSelectionRequest) {
                var parseResSim = CodeExtractor.parseReplacementResponse(responseContent, ctx.languageId, ctx.originalSelectedText, ctx);
                if (parseResSim.status === "replacement" && parseResSim.code && parseResSim.code.trim().length > 0) {
                    root.aiReplacementReady(ctx.selectionStart, ctx.selectionEnd, parseResSim.code, ctx.originalSelectedText);
                } else {
                    root.aiReplacementFailed();
                }
            }
            root._scrollIfNearBottom();
        }
    }

    // Drag-and-drop overlay for images
    DropArea {
        id: imageDropArea
        anchors.fill: parent
        z: 30
        onEntered: function(drag) {
            if (drag.hasUrls) {
                var ok = false;
                for (var i = 0; i < drag.urls.length; i++) {
                    var s = String(drag.urls[i]).toLowerCase();
                    if (s.endsWith(".png") || s.endsWith(".jpg") || s.endsWith(".jpeg") || s.endsWith(".webp") || s.endsWith(".gif") || s.endsWith(".bmp")) {
                        ok = true;
                        break;
                    }
                }
                if (ok) {
                    drag.acceptProposedAction();
                }
            }
        }
        onDropped: function(drop) {
            if (drop.hasUrls) {
                root.addImageUrls(drop.urls);
                drop.acceptProposedAction();
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 4
        radius: 6
        z: 31
        visible: imageDropArea.containsDrag
        color: "#220078d4"
        border.color: theme ? (theme.accent || "#38bdf8") : "#38bdf8"
        border.width: 2

        Text {
            anchors.centerIn: parent
            text: "Drop image to attach"
            color: "#ffffff"
            font.pixelSize: 13
            font.bold: true
        }
    }
}
