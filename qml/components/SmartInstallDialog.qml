import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Rectangle {
    id: root

    property bool isOpen: false
    property var installContext: null

    property string toolName: ""
    property string toolType: "tool"
    property string titleText: "Smart Install Developer Tool"
    property string executableName: ""
    property string descriptionText: ""
    property string diagnosisText: ""
    property string explanationText: ""
    property string proposedCommand: ""
    property var proposedSteps: []
    property string verifyCommand: ""
    property string sourceKind: "ai" // "ai", "built_in_recipe", "ai_unavailable"
    property string resolutionType: "single_command" // "single_command", "complex_setup", "cannot_resolve"
    property string actionType: "" // "extension_install", "extension_activate", "command", "runtime_config", "code_diagnosis"
    property string extensionId: ""
    property string retryAction: ""
    property string targetFilePath: ""
    property string targetLanguageId: ""
    property string failureReason: ""
    property string officialUrl: ""
    property string downloadUrl: ""
    property string actionRequired: ""
    property string resumeNote: ""

    // Explicit states: "ready", "analyzing", "single_command", "complex_setup", "cannot_resolve", "ai_unavailable", "installing", "post_install_analyzing", "fix_available", "manual_installation_required", "retrying", "retry_failed", "success", "failed"
    property string dialogState: "ready"
    property bool isInstalling: false
    property bool isBackgrounded: false
    property int downloadPercentage: 0
    property string statusMessage: ""
    property string installLogs: ""

    // Post-install verification & AI fix state properties
    property string suggestedFixCommand: ""
    property string suggestedFixReason: ""
    property int fixAttemptCount: 0
    property bool installationSucceeded: false
    property bool verificationSucceeded: false
    property bool originalRetrySucceeded: false
    property string originalRetryError: ""

    // AI Command Planning & Recovery Session properties
    property var recoveryPlan: []
    property string recoverySessionId: ""
    property int recoveryTotalSteps: 0
    property int recoveryCommandsExecuted: 0
    property int recoveryCommandsRemaining: 10
    property string recoveryTotalStepsDisplay: ""
    property string recoveryStatus: ""
    property string recoveryFinalReport: ""
    property var pendingApprovalCommand: null
    property var userDecisionRequest: null
    property string selectedDecisionChoice: ""
    property string customDecisionText: ""

    signal confirmed(string toolName, string command, string executable, string retryAction, string filePath, string verifyCommand)
    signal cancelled()
    signal retryRequested(string action, string filePath, string langId)

    anchors.fill: parent
    color: "#a0000000"
    visible: isOpen
    z: 9999

    function setDialogState(newState) {
        var oldState = root.dialogState;
        // Guard: Do not allow transitioning from awaiting_user_decision to cannot_resolve while a user decision request is active
        if (oldState === "awaiting_user_decision" && newState === "cannot_resolve") {
            if (root.userDecisionRequest || root.recoveryStatus === "awaiting_user_decision") {
                console.log("[SmartInstall] Preserved awaiting_user_decision state; ignoring premature transition to cannot_resolve");
                return;
            }
        }
        if (oldState !== newState) {
            root.dialogState = newState;
            console.log("[SmartInstall] Dialog state transition: " + oldState + " -> " + newState);
        }
    }

    function reportRetryResult(success, errorMessage) {
        if (root.dialogState !== "retrying" && root.dialogState !== "installing" && root.dialogState !== "success") return;
        if (success) {
            root.originalRetrySucceeded = true;
            root.setDialogState("success");
            root.statusMessage = (root.toolName || "Tool") + " installed, verified, and operation completed successfully.";
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.report_retry_result) {
                extensionManager.report_retry_result(root.toolName, true, "");
            }
        } else {
            root.originalRetrySucceeded = false;
            root.originalRetryError = errorMessage || "Original operation failed.";
            root.statusMessage = "Operation failed: " + root.originalRetryError + "\nDiagnosing runtime compatibility...";
            root.setDialogState("analyzing");
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.diagnose_operation_failure) {
                extensionManager.diagnose_operation_failure(
                    root.toolName,
                    root.originalRetryError,
                    root.retryAction,
                    root.targetFilePath,
                    root.targetLanguageId
                );
            } else if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.report_retry_result) {
                extensionManager.report_retry_result(root.toolName, false, root.originalRetryError, root.retryAction, root.targetFilePath, root.targetLanguageId);
            } else {
                root.setDialogState("retry_failed");
            }
        }
    }

    // Consume all clicks so background isn't clicked through
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onClicked: {}
    }

    Connections {
        target: typeof extensionManager !== "undefined" ? extensionManager : null
        ignoreUnknownSignals: true

        function onSmartInstallAnalysisStarted(name) {
            root.isInstalling = false;
            root.setDialogState("analyzing");
            root.statusMessage = "AI is investigating the failure and available environment...";
        }

        function onSmartInstallResolved(proposal) {
            if (!proposal) return;
            openProposal(proposal);
        }

        function onSmartInstallAnalysisFailed(name, reason) {
            root.sourceKind = "ai_unavailable";
            root.failureReason = reason || "AI provider request failed";
            root.setDialogState("ai_unavailable");
        }

        function onSmartInstallProgress(name, status, msg) {
            if (name === root.toolName || !root.toolName || root.isInstalling) {
                root.isInstalling = (status === "installing" || status === "post_install_analyzing");
                if (status === "installing") {
                    root.setDialogState("installing");
                } else if (status === "post_install_analyzing") {
                    root.setDialogState("post_install_analyzing");
                }
                root.statusMessage = msg;
                root.installLogs += (msg + "\n");

                // Parse download/install percentage progress from CLI outputs (winget, curl, dotnet, etc.)
                if (msg) {
                    var pctMatch = msg.match(/([0-9]{1,3})%/);
                    if (pctMatch) {
                        var parsedPct = parseInt(pctMatch[1]);
                        if (parsedPct >= 0 && parsedPct <= 100) {
                            root.downloadPercentage = parsedPct;
                        }
                    }
                }
            }
        }

        function onSmartInstallPostInstallVerified(name, status, msg, retryAct, fp, lang) {
            root.isInstalling = false;
            root.downloadPercentage = 100;
            root.statusMessage = msg;
            root.installLogs += (msg + "\n");

            if (root.isBackgrounded) {
                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.showNotification) {
                    mainWindow.showNotification(
                        (status === "success" ? "Smart Install verified: '" : "Smart Install notice for '") + (root.toolName || name) + "'.",
                        status === "success" ? "info" : "warning",
                        "Smart Install",
                        9000,
                        "View Details",
                        function() {
                            root.isBackgrounded = false;
                            root.isOpen = true;
                        }
                    );
                }
            }

            if (status === "success") {
                root.installationSucceeded = true;
                root.verificationSucceeded = true;
                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.reloadWindow) {
                    mainWindow.reloadWindow();
                }
                root.setDialogState("retrying");
                var act = root.retryAction || retryAct;
                var targetFp = root.targetFilePath || fp;
                var targetLang = root.targetLanguageId || lang;
                root.retryRequested(act, targetFp, targetLang);
            } else if (status === "fix_available") {
                root.setDialogState("fix_available");
            } else if (status === "manual_installation_required") {
                root.setDialogState("manual_installation_required");
            } else {
                root.setDialogState("failed");
            }
        }

        function onSmartInstallFixProposed(name, fixCmd, fixExp, retryAct, fp, vCmd, attemptCount) {
            root.suggestedFixCommand = fixCmd;
            root.suggestedFixReason = fixExp || "AI identified a corrective action for the reported error.";
            root.fixAttemptCount = attemptCount || 1;
            root.setDialogState("fix_available");
        }

        function onSmartInstallCompleted(name, success, msg, retryAct) {
            root.isInstalling = false;
            if (success) root.downloadPercentage = 100;
            root.statusMessage = msg;
            root.installLogs += (msg + "\n");

            if (root.isBackgrounded) {
                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.showNotification) {
                    mainWindow.showNotification(
                        (success ? "Smart Install completed: '" : "Smart Install error for '") + (root.toolName || name) + "'.",
                        success ? "info" : "warning",
                        "Smart Install",
                        9000,
                        "View Details",
                        function() {
                            root.isBackgrounded = false;
                            root.isOpen = true;
                        }
                    );
                }
            }

            if (success) {
                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.reloadWindow) {
                    mainWindow.reloadWindow();
                }
                if (root.dialogState !== "retrying" && root.dialogState !== "success") {
                    root.setDialogState("retrying");
                    var act = root.retryAction || retryAct;
                    var fp = root.targetFilePath;
                    var lang = root.targetLanguageId;
                    root.retryRequested(act, fp, lang);
                }
            } else {
                if (root.dialogState !== "fix_available" && root.dialogState !== "manual_installation_required") {
                    root.setDialogState("failed");
                }
            }
        }

        function onOriginalOperationRetried(name, success, errorMsg) {
            console.log("[SmartInstall] onOriginalOperationRetried received: tool=" + name + " success=" + success + " error=" + errorMsg);
            if (success) {
                root.statusMessage = name + " installed and operational!";
                root.setDialogState("success");
            } else {
                root.originalRetryError = errorMsg || "Operation failed on retry.";
                root.setDialogState("retry_failed");
            }
        }

        function onRecoveryPlanUpdated(sessionData) {
            if (!sessionData) return;
            root.recoverySessionId = sessionData.sessionId || sessionData.session_id || root.recoverySessionId;
            root.recoveryTotalSteps = sessionData.total_steps || sessionData.totalSteps || root.recoveryTotalSteps;
            root.recoveryCommandsExecuted = (sessionData.actual_commands_executed !== undefined) ? sessionData.actual_commands_executed : ((sessionData.actualCommandsExecuted !== undefined) ? sessionData.actualCommandsExecuted : root.recoveryCommandsExecuted);
            root.recoveryCommandsRemaining = (sessionData.commands_remaining !== undefined) ? sessionData.commands_remaining : ((sessionData.commandsRemaining !== undefined) ? sessionData.commandsRemaining : root.recoveryCommandsRemaining);
            if (sessionData.total_steps_display || sessionData.totalStepsDisplay) {
                root.recoveryTotalStepsDisplay = sessionData.total_steps_display || sessionData.totalStepsDisplay;
            }
            root.recoveryStatus = sessionData.status || root.recoveryStatus;
            root.recoveryPlan = sessionData.active_batch || sessionData.commands || sessionData.command_history || [];
            root.pendingApprovalCommand = sessionData.waiting_for_approval_cmd || sessionData.waitingForApprovalCommand || null;
            var rawDec = sessionData.decision_request || sessionData.decisionRequest || null;
            var hasChoices = rawDec && ((rawDec.choices && rawDec.choices.length > 0) || (rawDec.options && rawDec.options.length > 0));
            var hasQuestion = rawDec && rawDec.question && String(rawDec.question).trim().length > 0 && !String(rawDec.question).startsWith("<question");
            var isExplicitlyNeeded = rawDec && rawDec.needed !== false;
            if (rawDec && isExplicitlyNeeded && (hasChoices || hasQuestion)) {
                root.userDecisionRequest = rawDec;
            } else {
                root.userDecisionRequest = null;
            }

            if (root.userDecisionRequest && (root.userDecisionRequest.default_choice || root.userDecisionRequest.defaultChoice) && !root.selectedDecisionChoice) {
                root.selectedDecisionChoice = root.userDecisionRequest.default_choice || root.userDecisionRequest.defaultChoice;
            }
            if (sessionData.final_report || sessionData.finalReport) {
                root.recoveryFinalReport = sessionData.final_report || sessionData.finalReport;
            }

            // Sync dialog state to the authoritative recovery session status
            if (root.recoveryStatus) {
                if (root.recoveryStatus === "planning") {
                    root.setDialogState("analyzing");
                    root.statusMessage = "AI is formulating recovery plan...";
                } else if (root.recoveryStatus === "executing" || root.recoveryStatus === "verifying") {
                    root.isInstalling = true;
                    root.setDialogState(root.recoveryStatus);
                } else if (root.recoveryStatus === "awaiting_user_decision" && root.userDecisionRequest === null) {
                    root.setDialogState(root.recoveryPlan.length > 0 ? "ready" : "cannot_resolve");
                } else if (root.recoveryStatus === "awaiting_approval" && root.isInstalling) {
                    root.setDialogState("executing");
                } else {
                    root.setDialogState(root.recoveryStatus);
                }
            }
        }

        function onRecoveryCommandStarted(sessionId, cmdId, cmd) {
            root.statusMessage = "Executing: " + cmd;
            root.installLogs += ("$ " + cmd + "\n");
        }

        function onRecoveryCommandCompleted(sessionId, cmdId, exitCode, formattedOutput) {
            root.installLogs += (formattedOutput.trim() + "\n\n");
        }

        function onRecoverySessionEnded(sessionId, success, finalReport) {
            root.isInstalling = false;
            root.recoveryFinalReport = finalReport || "";
            if (success) {
                root.setDialogState("success");
                root.statusMessage = finalReport || "Recovery session succeeded.";
            } else {
                root.setDialogState("failed");
                root.statusMessage = finalReport || "Recovery session completed.";
            }
        }
    }

    Rectangle {
        id: modalCard
        objectName: "modalCard"
        width: Math.min(640, Math.max(480, parent.width - 32))
        height: Math.min(520, Math.max(380, parent.height - 48))
        anchors.centerIn: parent
        radius: (theme && theme.currentTheme === "glass") ? 10 : 8
        color: (theme && theme.currentTheme === "glass") ? theme.bgPopup : (theme ? theme.bgSurface : "#1e1e1e")
        border.color: (theme && theme.currentTheme === "glass") ? "#40ffffff" : (theme ? theme.borderNormal : "#333333")
        border.width: 1
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            // =================================================================
            // 1. Header Row
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    width: 34
                    height: 34
                    radius: 17
                    color: {
                        if (root.dialogState === "success" || root.dialogState === "completed") return "#064e3b35";
                        if (root.dialogState === "failed" || root.dialogState === "ai_unavailable") return "#7f1d1d35";
                        if (root.dialogState === "cannot_resolve" || root.dialogState === "manual_installation_required" || root.dialogState === "retry_failed") return "#78350f35";
                        if (root.dialogState === "fix_available") return "#581c8735";
                        return "#0284c725";
                    }

                    VectorIcon {
                        anchors.centerIn: parent
                        name: {
                            if (root.dialogState === "success" || root.dialogState === "completed") return "check";
                            if (root.dialogState === "failed" || root.dialogState === "ai_unavailable") return "close";
                            if (root.dialogState === "cannot_resolve" || root.dialogState === "manual_installation_required" || root.dialogState === "retry_failed") return "alert";
                            return "download";
                        }
                        size: 16
                        color: {
                            if (root.dialogState === "success" || root.dialogState === "completed") return "#10b981";
                            if (root.dialogState === "failed" || root.dialogState === "ai_unavailable") return "#ef4444";
                            if (root.dialogState === "cannot_resolve" || root.dialogState === "manual_installation_required" || root.dialogState === "retry_failed") return "#f59e0b";
                            if (root.dialogState === "fix_available") return "#a855f7";
                            return "#38bdf8";
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: {
                            if (root.dialogState === "success" || root.dialogState === "completed") return "Recovery Completed Successfully";
                            if (root.dialogState === "retry_failed") return "Tool Verified, Operation Failed";
                            if (root.dialogState === "manual_installation_required") return "Manual Installation Required";
                            if (root.dialogState === "fix_available") return "AI Suggested Fix";
                            if (root.dialogState === "post_install_analyzing") return "Verifying Installation with AI...";
                            if (root.dialogState === "retrying") return "Retrying Original Operation...";
                            if (root.dialogState === "installing") return "Installing Developer Tool...";
                            if (root.dialogState === "failed") return "Installation Failed";
                            if (root.dialogState === "ai_unavailable") return "AI Analysis Unavailable";
                            if (root.dialogState === "cannot_resolve") return "Cannot Automatically Resolve";
                            if (root.dialogState === "analyzing") return "Analyzing Issue with AI...";
                            return "Smart Install Developer Tool";
                        }
                        color: theme ? theme.textBright : "#ffffff"
                        font.pixelSize: 14
                        font.bold: true
                        font.family: theme ? theme.fontFamilyUi : "Segoe UI, sans-serif"
                    }

                    Text {
                        text: {
                            if (root.dialogState === "success" || root.dialogState === "completed") return root.recoveryFinalReport || root.statusMessage || "Tool verified and environment refreshed. Original operation completed.";
                            if (root.dialogState === "retry_failed") return "The tool was installed, but the original operation could not be completed.";
                            if (root.dialogState === "manual_installation_required") return "This installation requires manual setup or administrator privileges.";
                            if (root.dialogState === "fix_available") return "AI identified a safe corrective command for the reported error.";
                            if (root.dialogState === "post_install_analyzing") return "Inspecting execution results and tool availability.";
                            if (root.dialogState === "retrying") return "Executing original operation with refreshed environment.";
                            if (root.dialogState === "installing") return "Executing approved installation command...";
                            if (root.dialogState === "analyzing") return "AI is investigating the failure and available environment.";
                            if (root.dialogState === "ai_unavailable") return "Could not reach AI backend to generate resolution.";
                            if (root.dialogState === "failed") return "Installation or verification could not be completed.";
                            return "Automatic environment setup & dependency resolution";
                        }
                        color: theme ? theme.textMuted : "#888888"
                        font.pixelSize: 11
                        font.family: theme ? theme.fontFamilyUi : "Segoe UI, sans-serif"
                    }
                }

                // Run in Background / Minimize Button
                Rectangle {
                    width: 24
                    height: 24
                    radius: 12
                    color: bgBtnMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                    visible: root.isInstalling || root.dialogState === "installing" || root.dialogState === "executing" || root.dialogState === "analyzing" || root.dialogState === "retrying"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: "minimize"
                        size: 10
                        color: theme ? theme.textMuted : "#888888"
                    }

                    MouseArea {
                        id: bgBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.isBackgrounded = true;
                            root.isOpen = false;
                            if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.showNotification) {
                                mainWindow.showNotification("Smart Install is continuing in the background for '" + (root.toolName || "package") + "'.", "info", "Smart Install", 5000);
                            }
                        }
                    }
                }

                // Close Button
                Rectangle {
                    width: 24
                    height: 24
                    radius: 12
                    color: closeMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                    VectorIcon {
                        anchors.centerIn: parent
                        name: "close"
                        size: 10
                        color: theme ? theme.textMuted : "#888888"
                    }

                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.isInstalling || root.dialogState === "installing" || root.dialogState === "executing" || root.dialogState === "retrying") {
                                root.isBackgrounded = true;
                                root.isOpen = false;
                                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.showNotification) {
                                    mainWindow.showNotification("Smart Install minimized to background.", "info", "Smart Install", 4000);
                                }
                            } else {
                                root.isOpen = false;
                                root.cancelled();
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: theme ? theme.borderSubtle : "#282828"
            }

            // =================================================================
            // 2. STATE 1: READY / STATE 2: ANALYZING
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: (root.dialogState === "analyzing" || (root.dialogState === "ready" && root.recoveryPlan.length === 0 && root.recoverySessionId.length === 0)) && !root.isInstalling && root.dialogState !== "installing" && root.dialogState !== "executing" && root.dialogState !== "verifying" && root.dialogState !== "post_install_analyzing" && root.dialogState !== "success" && root.dialogState !== "completed" && root.dialogState !== "failed"
                spacing: 16

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: readyInfoCol.implicitHeight + 20
                    radius: 6
                    color: theme ? theme.bgPanel : "#141414"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1

                    ColumnLayout {
                        id: readyInfoCol
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        RowLayout {
                            spacing: 8
                            Text {
                                text: "Issue detected in:"
                                color: theme ? theme.textMuted : "#888888"
                                font.pixelSize: 11
                            }
                            Text {
                                text: root.toolName || (root.installContext ? root.installContext.operation : "Operation")
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 12
                                font.bold: true
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.descriptionText || (root.installContext ? (root.installContext.errorMessage || root.installContext.operation) : "Investigation ready.")
                            color: theme ? theme.textSecondary : "#aaaaaa"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                // Analyzing indicator
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.dialogState === "analyzing"

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 12

                        BusyIndicator {
                            Layout.alignment: Qt.AlignHCenter
                            running: root.visible && !root.isBackgrounded && root.dialogState === "analyzing"
                            width: 36
                            height: 36
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "AI is investigating the failure context..."
                            color: theme ? theme.accent : "#38bdf8"
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "Inspecting environment, tools, and error output."
                            color: theme ? theme.textMuted : "#888888"
                            font.pixelSize: 11
                        }
                    }
                }

                Item { Layout.fillHeight: true; visible: root.dialogState === "ready" && root.recoverySessionId.length === 0 }
            }

            // =================================================================
            // 3. STATE 3: SINGLE COMMAND / STATE 4: COMPLEX SETUP / STATE 5 & 6
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !root.isInstalling && (root.dialogState === "single_command" || root.dialogState === "complex_setup" || root.dialogState === "cannot_resolve" || root.dialogState === "ai_unavailable" || ((root.dialogState === "ready" || root.dialogState === "awaiting_approval") && root.recoverySessionId.length > 0))
                spacing: 10

                // Diagnosis Card
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: diagCol.implicitHeight + 16
                    radius: 6
                    color: theme ? theme.bgPanel : "#141414"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1

                    ColumnLayout {
                        id: diagCol
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                text: "Diagnosis:"
                                color: theme ? theme.textMuted : "#888888"
                                font.pixelSize: 11
                                font.bold: true
                            }

                            Text {
                                Layout.fillWidth: true
                                text: root.diagnosisText || root.titleText || "Identified dependency issue"
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 11
                                font.bold: true
                                wrapMode: Text.WordWrap
                            }

                            // Source Badge (AI Generated or Built-in Recipe)
                            Rectangle {
                                height: 18
                                width: badgeText.implicitWidth + 12
                                radius: 9
                                color: (root.sourceKind === "ai") ? "#a855f725" : ((root.sourceKind === "built_in_recipe") ? "#0078d425" : "transparent")
                                border.color: (root.sourceKind === "ai") ? "#a855f7" : ((root.sourceKind === "built_in_recipe") ? "#0078d4" : "transparent")
                                border.width: 1
                                visible: root.sourceKind === "ai" || root.sourceKind === "built_in_recipe"

                                Text {
                                    id: badgeText
                                    anchors.centerIn: parent
                                    text: (root.sourceKind === "ai") ? "AI Generated" : "Built-in Recipe"
                                    color: (root.sourceKind === "ai") ? "#c084fc" : "#60a5fa"
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.explanationText || root.descriptionText || "Automated analysis completed."
                            color: theme ? theme.textSecondary : "#aaaaaa"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                // Proposed Command Box (Single Command)
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: root.dialogState === "single_command" && root.proposedCommand.length > 0
                    spacing: 4

                    Text {
                        text: "Proposed installation command:"
                        color: theme ? theme.textSecondary : "#cccccc"
                        font.pixelSize: 11
                        font.bold: true
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 52
                        radius: 4
                        color: theme ? theme.bgInput : "#0d0d0d"
                        border.color: theme ? theme.borderNormal : "#333333"
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: root.proposedCommand
                                color: theme ? theme.success : "#4ade80"
                                font.pixelSize: 11
                                font.family: theme ? theme.fontFamilyMono : "Consolas, monospace"
                                wrapMode: Text.WrapAnywhere
                                elide: Text.ElideMiddle
                            }

                            Rectangle {
                                width: 26
                                height: 26
                                radius: 3
                                color: copyCmdMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                                VectorIcon {
                                    anchors.centerIn: parent
                                    name: "copy"
                                    size: 12
                                    color: theme ? theme.textSecondary : "#aaaaaa"
                                }

                                MouseArea {
                                    id: copyCmdMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (typeof extensionManager !== "undefined" && extensionManager) {
                                            extensionManager.copy_to_clipboard(root.proposedCommand);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        visible: root.verifyCommand.length > 0
                        text: "Verification: " + root.verifyCommand
                        color: theme ? theme.textMuted : "#777777"
                        font.pixelSize: 10
                        font.family: theme ? theme.fontFamilyMono : "monospace"
                    }
                }

                // Clean Automated Recovery Plan Card (Steps and budget hidden at backend)
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.dialogState === "complex_setup" || ((root.dialogState === "ready" || root.dialogState === "awaiting_approval") && root.recoverySessionId.length > 0)
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 6
                        color: theme ? theme.bgInput : "#0d0d0d"
                        border.color: theme ? theme.borderNormal : "#333333"
                        border.width: 1

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 12

                            RowLayout {
                                spacing: 8
                                Rectangle {
                                    width: 24
                                    height: 24
                                    radius: 12
                                    color: "#38bdf820"
                                    border.color: "#38bdf8"
                                    border.width: 1
                                    VectorIcon {
                                        anchors.centerIn: parent
                                        name: "check"
                                        size: 12
                                        color: "#38bdf8"
                                    }
                                }
                                Text {
                                    text: "Automated Recovery Solution Ready"
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 12
                                    font.bold: true
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                text: root.explanationText || root.descriptionText || "Smart AI has diagnosed the issue and generated a recovery solution. Click Execute Recovery to apply it automatically."
                                color: theme ? theme.textSecondary : "#94a3b8"
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 34
                                radius: 4
                                color: theme ? theme.bgSurface : "#18181b"
                                border.color: theme ? theme.borderSubtle : "#27272a"
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 8
                                    VectorIcon {
                                        name: "settings"
                                        size: 13
                                        color: theme ? theme.accent : "#38bdf8"
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: "Actions execute automatically in sequence. Any errors are diagnosed directly by AI."
                                        color: theme ? theme.textMuted : "#71717a"
                                        font.pixelSize: 10
                                    }
                                }
                            }
                        }
                    }

                                // Final Report Box
                                Rectangle {
                                    Layout.fillWidth: true
                                    visible: (root.dialogState === "completed" || root.dialogState === "success") && root.recoveryFinalReport.length > 0
                                    color: "#10b98115"
                                    radius: 4
                                    border.color: "#10b98160"
                                    border.width: 1
                                    Layout.topMargin: 8

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        spacing: 4

                                        Text {
                                            text: "FINAL RECOVERY REPORT"
                                            color: "#10b981"
                                            font.bold: true
                                            font.pixelSize: 11
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: root.recoveryFinalReport
                                            color: theme ? theme.textPrimary : "#e2e8f0"
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }
                }

                // Cannot Resolve / AI Unavailable Message Box
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: theme ? theme.bgInput : "#0d0d0d"
                    border.color: theme ? theme.borderNormal : "#333333"
                    border.width: 1
                    visible: root.dialogState === "cannot_resolve" || root.dialogState === "ai_unavailable"

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: (root.dialogState === "ai_unavailable") ? "AI could not analyze this issue." : "This issue cannot be automatically resolved safely."
                            color: theme ? theme.warning : "#f59e0b"
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Text {
                            Layout.fillWidth: true
                            text: (root.dialogState === "ai_unavailable") ? (root.failureReason || "The configured AI service is currently unavailable or returned an unresolvable response.") : "Manual environment configuration or dependency installation is required."
                            color: theme ? theme.textSecondary : "#888888"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: root.officialUrl.length > 0 || root.downloadUrl.length > 0
                            text: "Official download / documentation: " + (root.officialUrl || root.downloadUrl)
                            color: "#38bdf8"
                            font.pixelSize: 11
                            font.underline: cannotResolveLinkMa.containsMouse
                            wrapMode: Text.WrapAnywhere

                            MouseArea {
                                id: cannotResolveLinkMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Qt.openUrlExternally(root.officialUrl || root.downloadUrl)
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }
                }

                Item { Layout.fillHeight: true; visible: root.dialogState === "single_command" }
            }

            // =================================================================
            // 3b. STATE: AWAITING USER DECISION (Generic Interactive Clarification)
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !root.isInstalling && root.dialogState === "awaiting_user_decision" && root.userDecisionRequest !== null
                spacing: 10

                // Header / Question Card
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: userDecCol.implicitHeight + 20
                    radius: 6
                    color: theme ? theme.bgPanel : "#141414"
                    border.color: theme ? theme.accent : "#0284c7"
                    border.width: 1

                    ColumnLayout {
                        id: userDecCol
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            VectorIcon {
                                name: "question"
                                size: 16
                                color: theme ? theme.accent : "#38bdf8"
                            }

                            Text {
                                Layout.fillWidth: true
                                text: (root.userDecisionRequest && root.userDecisionRequest.question) ? root.userDecisionRequest.question : (root.titleText || "Clarification Required")
                                color: theme ? theme.textBright : "#ffffff"
                                font.pixelSize: 12
                                font.bold: true
                                wrapMode: Text.WordWrap
                            }

                            Rectangle {
                                height: 18
                                width: decisionBadgeText.implicitWidth + 12
                                radius: 9
                                color: "#0284c725"
                                border.color: "#0284c7"
                                border.width: 1

                                Text {
                                    id: decisionBadgeText
                                    anchors.centerIn: parent
                                    text: "User Decision"
                                    color: "#38bdf8"
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: (root.userDecisionRequest && (root.userDecisionRequest.why_necessary || root.userDecisionRequest.whyNecessary)) ? (root.userDecisionRequest.why_necessary || root.userDecisionRequest.whyNecessary) : (root.explanationText || root.diagnosisText || "Please choose one of the available options to resume automated recovery.")
                            color: theme ? theme.textSecondary : "#94a3b8"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                // Choices Selection Area
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: theme ? theme.bgInput : "#0d0d0d"
                    border.color: theme ? theme.borderNormal : "#333333"
                    border.width: 1

                    ScrollView {
                        anchors.fill: parent
                        anchors.margins: 10
                        clip: true

                        ColumnLayout {
                            width: parent.width
                            spacing: 8

                            Text {
                                text: "Select an option:"
                                color: theme ? theme.textSecondary : "#94a3b8"
                                font.pixelSize: 11
                                font.bold: true
                            }

                            Repeater {
                                model: (root.userDecisionRequest && (root.userDecisionRequest.choices || root.userDecisionRequest.options)) ? (root.userDecisionRequest.choices || root.userDecisionRequest.options) : []
                                delegate: Rectangle {
                                    Layout.fillWidth: true
                                    height: 36
                                    radius: 4
                                    color: {
                                        var optVal = (typeof modelData === "object" && modelData !== null) ? (modelData.value || modelData.label || "") : String(modelData);
                                        if (root.selectedDecisionChoice === optVal) {
                                            return theme ? theme.bgSurfaceActive : "#1e3a5f";
                                        }
                                        return choiceMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#18181b") : (theme ? theme.bgPanel : "#141414");
                                    }
                                    border.color: {
                                        var optVal = (typeof modelData === "object" && modelData !== null) ? (modelData.value || modelData.label || "") : String(modelData);
                                        return (root.selectedDecisionChoice === optVal) ? (theme ? theme.accent : "#38bdf8") : (theme ? theme.borderSubtle : "#27272a");
                                    }
                                    border.width: 1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 10

                                        Rectangle {
                                            width: 14
                                            height: 14
                                            radius: 7
                                            border.color: {
                                                var optVal = (typeof modelData === "object" && modelData !== null) ? (modelData.value || modelData.label || "") : String(modelData);
                                                return (root.selectedDecisionChoice === optVal) ? (theme ? theme.accent : "#38bdf8") : "#71717a";
                                            }
                                            border.width: 2
                                            color: "transparent"

                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 6
                                                height: 6
                                                radius: 3
                                                color: theme ? theme.accent : "#38bdf8"
                                                visible: {
                                                    var optVal = (typeof modelData === "object" && modelData !== null) ? (modelData.value || modelData.label || "") : String(modelData);
                                                    return root.selectedDecisionChoice === optVal;
                                                }
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: (typeof modelData === "object" && modelData !== null) ? (modelData.label || modelData.value || "") : String(modelData)
                                            color: theme ? theme.textBright : "#ffffff"
                                            font.pixelSize: 11
                                            font.bold: {
                                                var optVal = (typeof modelData === "object" && modelData !== null) ? (modelData.value || modelData.label || "") : String(modelData);
                                                return root.selectedDecisionChoice === optVal;
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: choiceMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            var optVal = (typeof modelData === "object" && modelData !== null) ? (modelData.value || modelData.label || "") : String(modelData);
                                            root.selectedDecisionChoice = optVal;
                                            root.customDecisionText = "";
                                        }
                                    }
                                }
                            }

                            // Optional Custom Answer Input
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                visible: (root.userDecisionRequest && (root.userDecisionRequest.allow_custom_answer || root.userDecisionRequest.allowCustomAnswer)) !== false

                                Text {
                                    text: "Or enter custom answer / configuration:"
                                    color: theme ? theme.textMuted : "#71717a"
                                    font.pixelSize: 10
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 32
                                    radius: 4
                                    color: theme ? theme.bgSurface : "#18181b"
                                    border.color: customInput.activeFocus ? (theme ? theme.accent : "#38bdf8") : (theme ? theme.borderSubtle : "#3f3f46")
                                    border.width: 1

                                    TextInput {
                                        id: customInput
                                        anchors.fill: parent
                                        anchors.margins: 6
                                        color: theme ? theme.textBright : "#ffffff"
                                        font.pixelSize: 11
                                        text: root.customDecisionText
                                        onTextChanged: {
                                            root.customDecisionText = text;
                                            if (text.length > 0) {
                                                root.selectedDecisionChoice = "";
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // =================================================================
            // 3c. STATE: LIMIT REACHED / CANCELLED
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: root.dialogState === "limit_reached" || root.dialogState === "cancelled"
                spacing: 12

                Rectangle {
                    Layout.fillWidth: true
                    height: 40
                    radius: 4
                    color: (root.dialogState === "limit_reached") ? "#ef444420" : "#6b728020"
                    border.color: (root.dialogState === "limit_reached") ? "#ef4444" : "#6b7280"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8

                        VectorIcon {
                            name: (root.dialogState === "limit_reached") ? "error" : "close"
                            size: 16
                            color: (root.dialogState === "limit_reached") ? "#ef4444" : "#9ca3af"
                        }

                        Text {
                            Layout.fillWidth: true
                            text: (root.dialogState === "limit_reached") ? "Command Budget Exhausted" : "Recovery Session Cancelled"
                            color: (root.dialogState === "limit_reached") ? "#ef4444" : "#e5e7eb"
                            font.pixelSize: 12
                            font.bold: true
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: theme ? theme.bgInput : "#0d0d0d"
                    border.color: theme ? theme.borderNormal : "#333333"
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: root.recoveryFinalReport || ((root.dialogState === "limit_reached") ? "Execution halted because the maximum command budget was reached. This prevents infinite recovery loops." : "The recovery session was stopped by user request.")
                            color: theme ? theme.textSecondary : "#94a3b8"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            visible: root.recoverySessionId.length > 0
                            text: "Commands executed: " + root.recoveryCommandsExecuted + " / " + (root.recoveryCommandsExecuted + root.recoveryCommandsRemaining)
                            color: theme ? theme.textMuted : "#71717a"
                            font.pixelSize: 10
                        }

                        Item { Layout.fillHeight: true }
                    }
                }
            }

            // =================================================================
            // 4. STATE: FIX AVAILABLE ([FIX] <command>)
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: root.dialogState === "fix_available"
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    height: 34
                    radius: 4
                    color: "#a855f720"
                    border.color: "#a855f7"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        VectorIcon {
                            name: "download"
                            size: 14
                            color: "#c084fc"
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "AI Diagnosed a Fixable Issue"
                            color: "#c084fc"
                            font.pixelSize: 11
                            font.bold: true
                        }

                        Text {
                            text: "Fix attempt " + root.fixAttemptCount + " of 2"
                            color: theme ? theme.textMuted : "#888888"
                            font.pixelSize: 10
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        text: "AI Suggested Fix Command:"
                        color: theme ? theme.textSecondary : "#cccccc"
                        font.pixelSize: 11
                        font.bold: true
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 48
                        radius: 4
                        color: theme ? theme.bgInput : "#0d0d0d"
                        border.color: theme ? theme.borderNormal : "#333333"
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: root.suggestedFixCommand
                                color: "#38bdf8"
                                font.pixelSize: 11
                                font.family: theme ? theme.fontFamilyMono : "Consolas, monospace"
                                wrapMode: Text.WrapAnywhere
                                elide: Text.ElideMiddle
                            }

                            Rectangle {
                                width: 26
                                height: 26
                                radius: 3
                                color: copyFixMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                                VectorIcon {
                                    anchors.centerIn: parent
                                    name: "copy"
                                    size: 12
                                    color: theme ? theme.textSecondary : "#aaaaaa"
                                }

                                MouseArea {
                                    id: copyFixMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (typeof extensionManager !== "undefined" && extensionManager) {
                                            extensionManager.copy_to_clipboard(root.suggestedFixCommand);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Fix Reason Explanation
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: theme ? theme.bgPanel : "#141414"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 6

                        Text {
                            text: "Reason for Fix:"
                            color: theme ? theme.textMuted : "#888888"
                            font.pixelSize: 11
                            font.bold: true
                        }

                        ScrollView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true

                            Text {
                                width: parent.width
                                text: root.suggestedFixReason || "AI analyzed the real installation output and identified a safe corrective command."
                                color: theme ? theme.textSecondary : "#aaaaaa"
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }
                        }

                        Text {
                            text: "Explicit approval is required. Pod Studio will not execute fixes automatically."
                            color: theme ? theme.textMuted : "#666666"
                            font.pixelSize: 10
                            font.italic: true
                        }
                    }
                }
            }

            // =================================================================
            // 5. STATE: MANUAL INSTALLATION REQUIRED
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: root.dialogState === "manual_installation_required"
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    height: 38
                    radius: 4
                    color: "#f59e0b20"
                    border.color: "#f59e0b"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        VectorIcon {
                            name: "alert"
                            size: 14
                            color: "#f59e0b"
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "Manual Installation Required"
                            color: "#f59e0b"
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: theme ? theme.bgPanel : "#141414"
                    border.color: theme ? theme.borderSubtle : "#282828"
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        Text {
                            text: "Why manual installation is required:"
                            color: theme ? theme.textPrimary : "#e2e8f0"
                            font.pixelSize: 11
                            font.bold: true
                        }

                        ScrollView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true

                            ColumnLayout {
                                width: parent.width
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    text: root.statusMessage || root.explanationText || "This tool requires administrator privileges, interactive installer setup, or custom system configuration that cannot be safely automated by Pod Studio."
                                    color: theme ? theme.textSecondary : "#aaaaaa"
                                    font.pixelSize: 11
                                    wrapMode: Text.WordWrap
                                }

                                // Official Vendor Link
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    visible: root.officialUrl.length > 0 || root.downloadUrl.length > 0
                                    spacing: 2

                                    Text {
                                        text: "Official download / vendor documentation:"
                                        color: theme ? theme.textPrimary : "#e2e8f0"
                                        font.pixelSize: 10
                                        font.bold: true
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.officialUrl || root.downloadUrl
                                        color: "#38bdf8"
                                        font.pixelSize: 11
                                        font.underline: officialLinkMa.containsMouse
                                        wrapMode: Text.WrapAnywhere

                                        MouseArea {
                                            id: officialLinkMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                Qt.openUrlExternally(root.officialUrl || root.downloadUrl);
                                            }
                                        }
                                    }
                                }

                                // Exact action required
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    visible: root.actionRequired.length > 0
                                    spacing: 2

                                    Text {
                                        text: "Action required:"
                                        color: theme ? theme.textPrimary : "#e2e8f0"
                                        font.pixelSize: 10
                                        font.bold: true
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.actionRequired
                                        color: theme ? theme.textSecondary : "#cccccc"
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // Verification Command
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    visible: root.verifyCommand.length > 0
                                    spacing: 2

                                    Text {
                                        text: "Verification command (run after installing):"
                                        color: theme ? theme.textPrimary : "#e2e8f0"
                                        font.pixelSize: 10
                                        font.bold: true
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        height: 28
                                        radius: 3
                                        color: theme ? theme.bgInput : "#0d0d0d"
                                        border.color: theme ? theme.borderNormal : "#333333"
                                        border.width: 1

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.margins: 6
                                            spacing: 6

                                            Text {
                                                Layout.fillWidth: true
                                                text: root.verifyCommand
                                                color: theme ? theme.success : "#4ade80"
                                                font.pixelSize: 11
                                                font.family: theme ? theme.fontFamilyMono : "monospace"
                                                elide: Text.ElideMiddle
                                            }
                                        }
                                    }
                                }

                                // How Smart Install will resume
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Text {
                                        text: "How Smart Install will resume:"
                                        color: theme ? theme.textPrimary : "#e2e8f0"
                                        font.pixelSize: 10
                                        font.bold: true
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.resumeNote ? root.resumeNote : "Once installed, re-run the format or build command in Pod Studio. Smart Install will detect the installed runtime automatically."
                                        color: theme ? theme.textMuted : "#888888"
                                        font.pixelSize: 10
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // =================================================================
            // 6. STATE: RETRYING ORIGINAL OPERATION
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: root.dialogState === "retrying"
                spacing: 16

                Rectangle {
                    Layout.fillWidth: true
                    height: 38
                    radius: 4
                    color: "#10b98120"
                    border.color: "#10b981"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        VectorIcon {
                            name: "check"
                            size: 14
                            color: "#10b981"
                        }

                        Text {
                            Layout.fillWidth: true
                            text: (root.toolName || "Tool") + " installed and verified successfully!"
                            color: "#10b981"
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 12

                        BusyIndicator {
                            Layout.alignment: Qt.AlignHCenter
                            running: root.visible && !root.isBackgrounded && root.dialogState === "retrying"
                            width: 36
                            height: 36
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "Retrying original operation with refreshed environment..."
                            color: theme ? theme.accent : "#38bdf8"
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "Waiting for real execution result to verify full success."
                            color: theme ? theme.textMuted : "#888888"
                            font.pixelSize: 11
                        }
                    }
                }
            }

            // =================================================================
            // 7. STATE: RETRY FAILED (Tool installed, original op failed)
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: root.dialogState === "retry_failed"
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    height: 38
                    radius: 4
                    color: "#10b98120"
                    border.color: "#10b981"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        VectorIcon {
                            name: "check"
                            size: 14
                            color: "#10b981"
                        }

                        Text {
                            Layout.fillWidth: true
                            text: (root.toolName || "Tool") + " was installed and verified successfully."
                            color: "#10b981"
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: theme ? theme.bgPanel : "#141414"
                    border.color: "#f59e0b50"
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        Text {
                            text: "However, the original operation failed:"
                            color: "#f59e0b"
                            font.pixelSize: 11
                            font.bold: true
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 4
                            color: theme ? theme.bgInput : "#0d0d0d"
                            border.color: theme ? theme.borderNormal : "#333333"
                            border.width: 1

                            ScrollView {
                                anchors.fill: parent
                                anchors.margins: 8
                                clip: true

                                Text {
                                    width: parent.width
                                    text: root.originalRetryError || "Operation could not be completed."
                                    color: theme ? theme.textSecondary : "#cccccc"
                                    font.pixelSize: 11
                                    font.family: theme ? theme.fontFamilyMono : "monospace"
                                    wrapMode: Text.WrapAnywhere
                                }
                            }
                        }

                        Text {
                            text: "This is NOT an installation failure. The tool is installed and usable."
                            color: theme ? theme.textMuted : "#777777"
                            font.pixelSize: 10
                            font.italic: true
                        }
                    }
                }
            }

            // =================================================================
            // 8. STATE: INSTALLING / POST-INSTALL ANALYZING / SUCCESS / FAILED
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: root.dialogState !== "analyzing" && root.dialogState !== "ready" && (root.dialogState === "installing" || root.dialogState === "executing" || root.dialogState === "verifying" || root.dialogState === "post_install_analyzing" || root.dialogState === "success" || root.dialogState === "completed" || root.dialogState === "failed" || root.isInstalling)
                spacing: 8

                // Status banner
                Rectangle {
                    Layout.fillWidth: true
                    height: 38
                    radius: 4
                    color: {
                        if (root.dialogState === "success" || root.dialogState === "completed") return "#064e3b35";
                        if (root.dialogState === "failed") return "#7f1d1d35";
                        return "#0284c718";
                    }
                    border.color: {
                        if (root.dialogState === "success" || root.dialogState === "completed") return "#10b98180";
                        if (root.dialogState === "failed") return "#ef444480";
                        return "#0284c760";
                    }
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        VectorIcon {
                            name: (root.dialogState === "success" || root.dialogState === "completed") ? "check" : ((root.dialogState === "failed") ? "close" : "download")
                            size: 14
                            color: (root.dialogState === "success" || root.dialogState === "completed") ? "#10b981" : ((root.dialogState === "failed") ? "#ef4444" : "#38bdf8")
                        }

                        Text {
                            Layout.fillWidth: true
                            text: {
                                if (root.dialogState === "success" || root.dialogState === "completed") return root.recoveryFinalReport || root.statusMessage || "Installation, verification & operation completed successfully!";
                                if (root.dialogState === "post_install_analyzing") return "AI is inspecting real execution results...";
                                if (root.dialogState === "failed") return "Installation or Verification Failed.";
                                if (root.dialogState === "verifying") return "Verifying execution...";
                                if (root.dialogState === "executing") return "Executing command...";
                                return "Executing automated recovery...";
                            }
                            color: (root.dialogState === "success" || root.dialogState === "completed") ? "#34d399" : ((root.dialogState === "failed") ? "#f87171" : (theme ? theme.textBright : "#ffffff"))
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }
                }

                // Active Download Progress Indicator (ONLY visible when actually downloading packages)
                Rectangle {
                    Layout.fillWidth: true
                    property bool isDownloading: (root.downloadPercentage > 0 && root.downloadPercentage < 100) ||
                                                 (root.statusMessage && /downloading|fetching|bytes/i.test(root.statusMessage)) ||
                                                 (root.installLogs && /downloading\s+https?:\/\/|\bdownloading\b|\bfetching\b/i.test(root.installLogs.slice(-300)))
                    height: (isDownloading && (root.isInstalling || root.dialogState === "installing" || root.dialogState === "executing")) ? 22 : 0
                    visible: height > 0
                    color: "transparent"
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: root.downloadPercentage > 0 ? ("Downloading: " + root.downloadPercentage + "%") : "Downloading package in progress..."
                                color: "#38bdf8"
                                font.pixelSize: 10
                                font.bold: true
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                visible: root.downloadPercentage > 0
                                text: root.downloadPercentage + "%"
                                color: "#38bdf8"
                                font.pixelSize: 10
                                font.bold: true
                            }
                        }

                        // Progress Track
                        Rectangle {
                            Layout.fillWidth: true
                            height: 4
                            radius: 2
                            color: theme ? theme.bgPanel : "#1a1a1a"
                            clip: true

                            // Determinate or Indeterminate Fill
                            Rectangle {
                                id: progressBarFill
                                height: parent.height
                                radius: 2
                                width: root.downloadPercentage > 0 ? (parent.width * (root.downloadPercentage / 100.0)) : (parent.width * 0.35)
                                color: "#38bdf8"

                                // Indeterminate animation when no exact % is reported
                                NumberAnimation on x {
                                    running: root.visible && !root.isBackgrounded && (root.isInstalling || root.dialogState === "installing" || root.dialogState === "executing") && root.downloadPercentage === 0
                                    from: -progressBarFill.width
                                    to: progressBarFill.parent ? progressBarFill.parent.width : 300
                                    duration: 1200
                                    loops: Animation.Infinite
                                }
                            }
                        }
                    }
                }

                // Live output logs with robust scrolling and auto-scroll control
                Rectangle {
                    id: logOutputContainer
                    objectName: "logOutputContainer"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 120
                    radius: 4
                    color: theme ? theme.bgPanel : "#121212"
                    border.color: theme ? theme.borderSubtle : "#252525"
                    border.width: 1
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 4

                        // Log header with Copy Log action
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                text: "Process Output & Diagnostics:"
                                color: theme ? theme.textMuted : "#888888"
                                font.pixelSize: 10
                                font.bold: true
                            }

                            Item { Layout.fillWidth: true }

                            // Scroll to Bottom button (appears if user scrolled up)
                            Rectangle {
                                width: toBottomText.implicitWidth + 12
                                height: 20
                                radius: 3
                                color: toBottomMa.containsMouse ? (theme ? theme.accent : "#0078d4") : (theme ? theme.bgSurfaceHover : "#242424")
                                visible: logFlickable.userScrolledUp
                                border.color: theme ? theme.borderSubtle : "#333333"
                                border.width: 1

                                Text {
                                    id: toBottomText
                                    anchors.centerIn: parent
                                    text: "↓ Jump to Latest"
                                    color: "#ffffff"
                                    font.pixelSize: 9
                                    font.bold: true
                                }

                                MouseArea {
                                    id: toBottomMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        logFlickable.userScrolledUp = false;
                                        logFlickable.scrollToBottom();
                                    }
                                }
                            }

                            // Copy Log Button
                            Rectangle {
                                width: copyLogText.implicitWidth + 12
                                height: 20
                                radius: 3
                                color: copyLogMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#282828") : "transparent"
                                border.color: theme ? theme.borderSubtle : "#333333"
                                border.width: 1

                                Text {
                                    id: copyLogText
                                    anchors.centerIn: parent
                                    text: "Copy Output"
                                    color: theme ? theme.textSecondary : "#aaaaaa"
                                    font.pixelSize: 9
                                }

                                MouseArea {
                                    id: copyLogMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.copy_to_clipboard) {
                                            extensionManager.copy_to_clipboard(root.installLogs || root.statusMessage);
                                        }
                                    }
                                }
                            }
                        }

                        // Scrollable content area
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 3
                            color: theme ? theme.bgInput : "#0d0d0d"
                            clip: true

                            Flickable {
                                id: logFlickable
                                objectName: "logFlickable"
                                anchors.fill: parent
                                anchors.margins: 4
                                contentWidth: width
                                contentHeight: logTextArea.implicitHeight
                                boundsBehavior: Flickable.StopAtBounds
                                clip: true

                                property bool userScrolledUp: false

                                function isAtBottom() {
                                    if (contentHeight <= height) return true;
                                    return (contentY + height) >= (contentHeight - 16);
                                }

                                function scrollToBottom() {
                                    if (contentHeight > height) {
                                        contentY = contentHeight - height;
                                    }
                                }

                                onMovementStarted: {
                                    userScrolledUp = !isAtBottom();
                                }

                                onMovementEnded: {
                                    userScrolledUp = !isAtBottom();
                                }

                                ScrollBar.vertical: ScrollBar {
                                    id: logVBar
                                    policy: logFlickable.contentHeight > logFlickable.height ? ScrollBar.AlwaysOn : ScrollBar.AsNeeded
                                    width: 8
                                    anchors.right: parent.right
                                }

                                TextEdit {
                                    id: logTextArea
                                    width: logFlickable.width - (logVBar.visible ? logVBar.width + 4 : 4)
                                    text: root.installLogs || root.statusMessage || "Starting installation process..."
                                    color: theme ? theme.textSecondary : "#aaaaaa"
                                    font.pixelSize: 10
                                    font.family: theme ? theme.fontFamilyMono : "Consolas, monospace"
                                    wrapMode: TextEdit.WrapAnywhere
                                    readOnly: true
                                    selectByMouse: true
                                    selectionColor: theme ? theme.accent : "#0078d4"

                                    onTextChanged: {
                                        if (!logFlickable.userScrolledUp) {
                                            Qt.callLater(function() {
                                                if (!logFlickable.userScrolledUp) {
                                                    logFlickable.scrollToBottom();
                                                }
                                            });
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // =================================================================
            // 9. Actions Footer
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                // Secondary Button (Cancel / Close)
                Rectangle {
                    width: 80
                    height: 28
                    radius: 3
                    color: cancelMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                    border.color: theme ? theme.borderNormal : "#333333"
                    border.width: 1
                    enabled: !root.isInstalling && root.dialogState !== "retrying" && root.dialogState !== "post_install_analyzing"
                    visible: root.dialogState !== "success" && root.dialogState !== "retry_failed"

                    Text {
                        anchors.centerIn: parent
                        text: (root.dialogState === "cannot_resolve" || root.dialogState === "ai_unavailable" || root.dialogState === "manual_installation_required") ? "Close" : "Cancel"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: cancelMa
                        objectName: "cancelMa"
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.recoverySessionId.length > 0 && typeof extensionManager !== "undefined" && extensionManager) {
                                extensionManager.cancel_recovery_session(root.recoverySessionId);
                            }
                            root.isOpen = false;
                            root.cancelled();
                        }
                    }
                }

                // Open Official Site Button (shown when manual installation is required or cannot resolve and URL exists)
                Rectangle {
                    width: 140
                    height: 28
                    radius: 3
                    color: openVendorSiteMa.containsMouse ? (theme ? theme.accentHover : "#006cbd") : (theme ? theme.accent : "#0078d4")
                    visible: (root.dialogState === "manual_installation_required" || root.dialogState === "cannot_resolve") && (root.officialUrl.length > 0 || root.downloadUrl.length > 0)

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        VectorIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "link"
                            size: 11
                            color: "#ffffff"
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Open Vendor Site"
                            color: "#ffffff"
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }

                    MouseArea {
                        id: openVendorSiteMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Qt.openUrlExternally(root.officialUrl || root.downloadUrl);
                        }
                    }
                }

                // Analyze with AI Button (hidden - single unified Proceed button used)
                Rectangle {
                    width: 120
                    height: 28
                    radius: 3
                    color: analyzeMa.containsMouse ? (theme ? theme.accentHover : "#006cbd") : (theme ? theme.accent : "#0078d4")
                    visible: false

                    Text {
                        anchors.centerIn: parent
                        text: "Analyze with AI"
                        color: "#ffffff"
                        font.pixelSize: 11
                        font.bold: true
                    }

                    MouseArea {
                        id: analyzeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.setDialogState("analyzing");
                            if (typeof extensionManager !== "undefined" && extensionManager && root.installContext) {
                                extensionManager.start_smart_install_analysis(root.installContext);
                            }
                        }
                    }
                }

                // Run AI Suggested Fix Button (shown in 'fix_available' state)
                Rectangle {
                    width: 100
                    height: 28
                    radius: 3
                    color: runFixMa.containsMouse ? "#9333ea" : "#a855f7"
                    visible: root.dialogState === "fix_available" && root.suggestedFixCommand.length > 0

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        VectorIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "download"
                            size: 11
                            color: "#ffffff"
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Run Fix"
                            color: "#ffffff"
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }

                    MouseArea {
                        id: runFixMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            console.log("[SmartInstall] User approved AI fix");
                            root.isInstalling = true;
                            root.setDialogState("installing");
                            root.installLogs += ("Executing AI suggested fix: " + root.suggestedFixCommand + "\n");
                            if (typeof extensionManager !== "undefined" && extensionManager) {
                                extensionManager.execute_smart_install_fix(
                                    root.toolName,
                                    root.suggestedFixCommand,
                                    root.executableName,
                                    root.retryAction,
                                    root.targetFilePath,
                                    root.verifyCommand,
                                    root.fixAttemptCount
                                );
                            }
                        }
                    }
                }

                // Retry Operation Button (shown in 'retry_failed' state)
                Rectangle {
                    width: 120
                    height: 28
                    radius: 3
                    color: retryOpMa.containsMouse ? (theme ? theme.accentHover : "#006cbd") : (theme ? theme.accent : "#0078d4")
                    visible: root.dialogState === "retry_failed"

                    Text {
                        anchors.centerIn: parent
                        text: "Retry Operation"
                        color: "#ffffff"
                        font.pixelSize: 11
                        font.bold: true
                    }

                    MouseArea {
                        id: retryOpMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.setDialogState("retrying");
                            root.retryRequested(root.retryAction, root.targetFilePath, root.targetLanguageId);
                        }
                    }
                }

                // Finish / Close Button (shown in 'retry_failed' or 'success' state)
                Rectangle {
                    width: 80
                    height: 28
                    radius: 3
                    color: finishMa.containsMouse ? "#16a34a" : (theme ? theme.success : "#10b981")
                    visible: root.dialogState === "success" || root.dialogState === "completed" || root.dialogState === "retry_failed" || root.dialogState === "limit_reached" || root.dialogState === "cancelled"

                    Text {
                        anchors.centerIn: parent
                        text: (root.dialogState === "limit_reached" || root.dialogState === "cancelled") ? "Close" : "Finish"
                        color: "#ffffff"
                        font.pixelSize: 11
                        font.bold: true
                    }

                    MouseArea {
                        id: finishMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.isOpen = false;
                        }
                    }
                }

                // Optional Reload Window Button (on successful installation)
                Rectangle {
                    width: 110
                    height: 28
                    radius: 3
                    color: reloadMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#333333") : (theme ? theme.bgSurface : "#252526")
                    border.color: theme ? theme.borderSubtle : "#444444"
                    border.width: 1
                    visible: root.dialogState === "success" || root.dialogState === "completed"

                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        VectorIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "refresh"
                            size: 11
                            color: theme ? theme.textPrimary : "#cccccc"
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Reload Window"
                            color: theme ? theme.textPrimary : "#cccccc"
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: reloadMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.isOpen = false;
                            if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.reloadWindow) {
                                mainWindow.reloadWindow();
                            }
                        }
                    }
                }

                // Unified Primary Action Button ("Proceed")
                Rectangle {
                    width: 110
                    height: 28
                    radius: 3
                    color: {
                        if (root.isInstalling || root.dialogState === "retrying" || root.dialogState === "post_install_analyzing") {
                            return theme ? theme.bgSurfaceActive : "#444444";
                        }
                        return confirmMa.containsMouse ? (theme ? theme.accentHover : "#006cbd") : (theme ? theme.accent : "#0078d4");
                    }
                    enabled: {
                        if (root.isInstalling || root.dialogState === "retrying" || root.dialogState === "post_install_analyzing") return false;
                        if (root.dialogState === "awaiting_user_decision") {
                            return (root.selectedDecisionChoice.length > 0) || (root.customDecisionText.trim().length > 0);
                        }
                        if (root.dialogState === "failed") return true;
                        return (root.proposedCommand.length > 0 || (root.proposedSteps && root.proposedSteps.length > 0) || root.recoverySessionId.length > 0);
                    }
                    visible: {
                        if (root.dialogState === "analyzing") return false;
                        if (root.dialogState === "awaiting_user_decision") return true;
                        return (root.dialogState === "single_command" && root.proposedCommand.length > 0) ||
                               (root.dialogState === "complex_setup") ||
                               (root.dialogState === "failed") ||
                               ((root.dialogState === "ready" || root.dialogState === "awaiting_approval") && root.recoveryPlan.length > 0) ||
                               (root.recoverySessionId.length > 0 && root.recoveryPlan.length > 0);
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        VectorIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: root.isInstalling ? "refresh" : "arrow-right"
                            size: 11
                            color: "#ffffff"
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: {
                                if (root.dialogState === "post_install_analyzing") return "Verifying...";
                                if (root.dialogState === "retrying") return "Retrying...";
                                if (root.isInstalling) return "Executing...";
                                return "Proceed";
                            }
                            color: "#ffffff"
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }

                    MouseArea {
                        id: confirmMa
                        objectName: "confirmMa"
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.isInstalling) return;

                            if (root.dialogState === "awaiting_user_decision") {
                                var answer = root.customDecisionText.trim() ? root.customDecisionText.trim() : root.selectedDecisionChoice;
                                if (!answer) return;
                                var rKey = "user_choice";
                                if (root.userDecisionRequest && (root.userDecisionRequest.resume_key || root.userDecisionRequest.resumeKey)) {
                                    rKey = root.userDecisionRequest.resume_key || root.userDecisionRequest.resumeKey;
                                }
                                root.isInstalling = true;
                                root.setDialogState("installing");
                                root.statusMessage = "Executing option: " + answer;
                                root.installLogs = "$ Selected: " + answer + "\n";
                                if (typeof extensionManager !== "undefined" && extensionManager && root.recoverySessionId) {
                                    if (extensionManager.start_user_decision_and_execute) {
                                        extensionManager.start_user_decision_and_execute(root.recoverySessionId, answer, rKey);
                                    } else {
                                        extensionManager.submit_user_decision(root.recoverySessionId, answer, rKey);
                                        extensionManager.execute_recovery_plan(root.recoverySessionId);
                                    }
                                }
                                return;
                            }

                            if (root.recoverySessionId.length > 0 && typeof extensionManager !== "undefined" && extensionManager) {
                                root.isInstalling = true;
                                root.setDialogState("installing");
                                root.installLogs = "Starting execution...\n";
                                if (extensionManager.start_recovery_plan_execution) {
                                    extensionManager.start_recovery_plan_execution(root.recoverySessionId);
                                } else {
                                    extensionManager.execute_recovery_plan(root.recoverySessionId);
                                }
                                return;
                            }

                            var execCmd = root.proposedCommand;
                            if (!execCmd && (root.resolutionType === "extension_install" || root.actionType === "extension_install")) {
                                execCmd = "dgx:extension install " + (root.extensionId || root.toolName);
                            } else if (!execCmd && (root.resolutionType === "extension_activate" || root.actionType === "extension_activate")) {
                                execCmd = "dgx:extension enable " + (root.extensionId || root.toolName);
                            } else if (!execCmd && root.proposedSteps && root.proposedSteps.length > 0) {
                                execCmd = root.proposedSteps.join(" && ");
                            }
                            if (!execCmd) return;

                            console.log("[SmartInstall] User approved install");
                            root.isInstalling = true;
                            root.setDialogState("installing");
                            root.installLogs = "$ " + execCmd + "\n";
                            if (typeof extensionManager !== "undefined" && extensionManager) {
                                extensionManager.execute_smart_install_command(
                                    root.toolName,
                                    execCmd,
                                    root.executableName,
                                    root.retryAction,
                                    root.targetFilePath,
                                    root.verifyCommand
                                );
                            }
                            root.confirmed(root.toolName, execCmd, root.executableName, root.retryAction, root.targetFilePath, root.verifyCommand);
                        }
                    }
                }
            }
        }
    }

    function openContext(context) {
        if (!context) return;
        root.installContext = context;
        root.toolName = context.toolName || context.executable || context.detectedMissingDependency || context.operation || "Developer Tool";
        root.toolType = context.operationType || context.toolType || "tool";
        root.executableName = context.executable || "";
        root.descriptionText = context.errorMessage || context.detectedProblem || context.operation || "";
        root.diagnosisText = "";
        root.explanationText = "";
        root.proposedCommand = "";
        root.proposedSteps = [];
        root.verifyCommand = "";
        root.sourceKind = "";
        root.resolutionType = "";
        root.retryAction = context.retryAction || "run";
        root.targetFilePath = context.filePath || "";
        root.targetLanguageId = context.language || context.languageId || "";
        root.isInstalling = false;
        root.statusMessage = "";
        root.recoveryFinalReport = "";
        root.installLogs = "";
        root.isOpen = true;

        console.log("[SmartInstall] Entry point opened");
        root.setDialogState("analyzing");

        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.start_smart_install_analysis) {
            extensionManager.start_smart_install_analysis(context);
        }
    }

    function openProposal(proposal) {
        if (!proposal) return;
        if (!proposal.resolutionType && !proposal.source && !proposal.sessionId && !proposal.session_id && !proposal.status) {
            openContext(proposal);
            return;
        }
        root.toolName = proposal.toolName || "";
        root.toolType = proposal.toolType || "tool";
        root.executableName = proposal.executable || "";
        root.titleText = proposal.title || ("Install " + root.toolName);
        root.descriptionText = proposal.description || "";
        root.diagnosisText = proposal.diagnosis || "";
        root.explanationText = proposal.explanation || proposal.description || "";
        root.proposedCommand = proposal.command || "";
        root.proposedSteps = proposal.steps || [];
        root.verifyCommand = proposal.verifyCommand || "";
        root.sourceKind = proposal.source || "recipe";
        root.resolutionType = proposal.resolutionType || "single_command";
        root.actionType = proposal.actionType || "";
        root.extensionId = proposal.extensionId || "";
        root.retryAction = proposal.retryAction || "";
        root.targetFilePath = proposal.filePath || "";
        root.targetLanguageId = proposal.languageId || "";
        root.officialUrl = proposal.officialUrl || proposal.downloadUrl || "";
        root.downloadUrl = proposal.downloadUrl || proposal.officialUrl || "";
        root.actionRequired = proposal.actionRequired || "";
        root.resumeNote = proposal.resumeNote || "";
        root.isInstalling = false;
        root.statusMessage = "";
        root.recoveryFinalReport = "";
        root.installLogs = "";

        if (proposal.sessionId || proposal.session_id) {
            root.recoverySessionId = proposal.sessionId || proposal.session_id;
            root.recoveryPlan = proposal.commands || [];
            root.recoveryTotalSteps = proposal.total_steps || proposal.totalSteps || 0;
            root.recoveryTotalStepsDisplay = proposal.total_steps_display || proposal.totalStepsDisplay || "";
            root.recoveryCommandsRemaining = proposal.commands_remaining || proposal.commandsRemaining || 10;
        } else {
            root.recoverySessionId = "";
            root.recoveryPlan = [];
            root.recoveryTotalSteps = 0;
            root.recoveryTotalStepsDisplay = "";
            root.recoveryCommandsRemaining = 10;
        }

        var rawDec = proposal.decision_request || proposal.decisionRequest || null;
        var hasChoices = rawDec && ((rawDec.choices && rawDec.choices.length > 0) || (rawDec.options && rawDec.options.length > 0));
        var hasQuestion = rawDec && rawDec.question && String(rawDec.question).trim().length > 0 && !String(rawDec.question).startsWith("<question");
        var isExplicitlyNeeded = rawDec && rawDec.needed !== false;

        if (rawDec && isExplicitlyNeeded && (hasChoices || hasQuestion)) {
            root.userDecisionRequest = rawDec;
        } else if ((proposal.status === "awaiting_user_decision" || proposal.needs_user_decision || proposal.needsUserDecision) && ((proposal.choices && proposal.choices.length > 0) || (proposal.options && proposal.options.length > 0))) {
            root.userDecisionRequest = {
                question: proposal.title || "Clarification Required",
                why_necessary: proposal.explanation || proposal.diagnosis || "",
                choices: proposal.choices || proposal.options || [],
                allow_custom_answer: true,
                resume_key: proposal.resume_key || proposal.resumeKey || "user_choice"
            };
        } else {
            root.userDecisionRequest = null;
        }

        if (root.userDecisionRequest && (root.userDecisionRequest.default_choice || root.userDecisionRequest.defaultChoice)) {
            root.selectedDecisionChoice = root.userDecisionRequest.default_choice || root.userDecisionRequest.defaultChoice;
        } else {
            root.selectedDecisionChoice = "";
        }

        root.isOpen = true;

        console.log("[SmartInstall] Entry point opened");
        console.log("[SmartInstall] Source:", root.sourceKind);
        console.log("[SmartInstall] Resolution type:", root.resolutionType);
        console.log("[SmartInstall] Command availability:", (root.proposedCommand && root.proposedCommand.length > 0));

        if ((proposal.status === "awaiting_user_decision" || proposal.needs_user_decision || proposal.needsUserDecision) && root.userDecisionRequest !== null) {
            root.setDialogState("awaiting_user_decision");
        } else if (proposal.status === "awaiting_approval") {
            root.setDialogState("awaiting_approval");
        } else if (proposal.status === "ready") {
            root.setDialogState("ready");
        } else if (proposal.status === "executing") {
            root.setDialogState("executing");
        } else if (proposal.status === "verifying") {
            root.setDialogState("verifying");
        } else if (proposal.status === "completed") {
            root.setDialogState("completed");
        } else if (proposal.status === "cannot_resolve") {
            root.setDialogState("cannot_resolve");
        } else if (proposal.status === "failed") {
            root.setDialogState("failed");
        } else if (proposal.status === "limit_reached") {
            root.setDialogState("limit_reached");
        } else if (proposal.status === "cancelled") {
            root.setDialogState("cancelled");
        } else if (proposal.status === "success") {
            root.setDialogState("success");
        } else if (root.sourceKind === "ai_unavailable") {
            root.failureReason = root.explanationText || "AI provider unavailable";
            root.setDialogState("ai_unavailable");
        } else if (root.resolutionType === "cannot_resolve") {
            root.setDialogState("cannot_resolve");
        } else if (root.resolutionType === "complex_setup") {
            root.setDialogState("complex_setup");
        } else if (root.resolutionType === "single_command" || root.resolutionType === "extension_install" || root.resolutionType === "extension_activate" || root.actionType === "extension_install" || root.actionType === "extension_activate") {
            root.setDialogState("single_command");
        } else {
            if (root.dialogState === "awaiting_user_decision" && (root.userDecisionRequest || root.recoveryStatus === "awaiting_user_decision")) {
                // Keep awaiting_user_decision
            } else {
                root.setDialogState(root.proposedCommand ? "single_command" : "cannot_resolve");
            }
        }
    }
}
