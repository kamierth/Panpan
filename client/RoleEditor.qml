import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: root

    readonly property string uiFont: "Microsoft YaHei UI"
    property int editingIndex: -1
    property string localError: ""
    property bool savedFlash: false

    modal: true
    focus: true
    padding: 0
    closePolicy: Popup.CloseOnEscape
    width: Math.min(720, Math.max(560, (parent ? parent.width : 1080) - 96))
    height: Math.min(580, Math.max(440, (parent ? parent.height : 720) - 80))
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: parent ? Math.round((parent.height - height) / 2) : 0

    Overlay.modal: Rectangle {
        color: "#99071210"
    }

    background: Rectangle {
        radius: 22
        color: "#FFFDF9"
        border.width: 1
        border.color: "#E4DED3"
    }

    function promptPreview(value) {
        var s = value !== undefined && value !== null ? String(value) : "";
        s = s.replace(/\s+/g, " ");
        return s.length > 0 ? s : "未填写提示词";
    }

    function onDraftEdited() {
        if (root.localError.length > 0)
            root.localError = "";
        if (root.savedFlash) {
            root.savedFlash = false;
            savedTimer.stop();
        }
    }

    function startCreate() {
        root.editingIndex = -1;
        nameField.text = "";
        promptField.text = "";
        root.localError = "";
        root.savedFlash = false;
        savedTimer.stop();
        promptScroll.contentY = 0;
    }

    function loadRole(index) {
        if (!chat.roles || index < 0 || index >= chat.roles.length) return;
        var role = chat.roles[index] || {};
        root.editingIndex = index;
        nameField.text = role.name !== undefined && role.name !== null ? String(role.name) : "";
        promptField.text = role.prompt !== undefined && role.prompt !== null ? String(role.prompt) : "";
        root.localError = "";
        root.savedFlash = false;
        savedTimer.stop();
        promptScroll.contentY = 0;
    }

    function openManager(preferredIndex) {
        root.localError = "";
        root.savedFlash = false;
        savedTimer.stop();
        if (chat.roles && chat.roles.length > 0) {
            var idx = preferredIndex >= 0 && preferredIndex < chat.roles.length ? preferredIndex : 0;
            root.loadRole(idx);
        } else {
            root.startCreate();
        }
        root.open();
        Qt.callLater(function() {
            nameField.forceActiveFocus();
            if (root.editingIndex >= 0)
                roleList.positionViewAtIndex(root.editingIndex, ListView.Contain);
        });
    }

    function openCreate() {
        root.startCreate();
        root.open();
        Qt.callLater(function() { nameField.forceActiveFocus(); });
    }

    function saveCurrent() {
        root.localError = "";
        root.savedFlash = false;
        savedTimer.stop();
        var name = nameField.text.trim();
        var prompt = promptField.text.trim();
        if (name.length === 0) {
            root.localError = "请输入角色名称";
            nameField.forceActiveFocus();
            return;
        }
        if (name.length > 24) {
            root.localError = "角色名称需为 1-24 个字符";
            nameField.forceActiveFocus();
            return;
        }
        if (prompt.length === 0) {
            root.localError = "请输入角色提示词";
            promptField.forceActiveFocus();
            return;
        }
        if (prompt.length > 1500) {
            root.localError = "角色提示词不能超过 1500 个字符";
            promptField.forceActiveFocus();
            return;
        }
        var idx = root.editingIndex;
        var roleCount = chat.roles ? chat.roles.length : 0;
        if (idx >= roleCount) idx = -1;
        var ok = chat.saveRole(idx, name, prompt);
        if (!ok) {
            var message = chat.error ? String(chat.error) : "";
            root.localError = message.length > 0 ? message : "保存失败，请检查输入后重试";
            if (chat.error && chat.error.length > 0) chat.clearError();
            return;
        }
        nameField.text = name;
        promptField.text = prompt;
        if (idx < 0) {
            var newCount = chat.roles ? chat.roles.length : 0;
            root.editingIndex = newCount > 0 ? newCount - 1 : -1;
        } else {
            root.editingIndex = idx;
        }
        root.localError = "";
        root.savedFlash = true;
        savedTimer.restart();
        if (root.editingIndex >= 0)
            roleList.positionViewAtIndex(root.editingIndex, ListView.Contain);
    }

    function requestDelete() {
        if (root.editingIndex < 0) return;
        var oldIndex = root.editingIndex;
        root.savedFlash = false;
        savedTimer.stop();
        chat.removeRole(oldIndex);
        var count = chat.roles ? chat.roles.length : 0;
        if (count <= 0)
            root.startCreate();
        else
            root.loadRole(Math.min(oldIndex, count - 1));
        root.localError = "";
    }

    onClosed: {
        savedTimer.stop();
        root.savedFlash = false;
    }

    Timer {
        id: savedTimer
        interval: 1800
        repeat: false
        onTriggered: root.savedFlash = false
    }

    Connections {
        target: chat
        function onRolesChanged() {
            if (!root.opened) return;
            var count = chat.roles ? chat.roles.length : 0;
            if (root.editingIndex >= count) {
                if (count > 0)
                    root.loadRole(count - 1);
                else
                    root.startCreate();
            }
        }
    }

    contentItem: Item {
        id: contentRoot

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 14

            // 头部
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 40
                    Layout.preferredHeight: 40
                    radius: 12
                    color: "#E3F2EC"
                    border.width: 1
                    border.color: "#C7E5D9"
                    Text {
                        anchors.centerIn: parent
                        text: "AI"
                        color: "#0F4E46"
                        font.family: root.uiFont
                        font.pixelSize: 13
                        font.weight: Font.Bold
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Text {
                        text: "AI 角色"
                        color: "#14332E"
                        font.family: root.uiFont
                        font.pixelSize: 19
                        font.weight: Font.DemiBold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "自定义角色名称与提示词，仅在提问时发送给 AI"
                        color: "#7D8983"
                        font.family: root.uiFont
                        font.pixelSize: 12
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                }

                Button {
                    id: closeButton
                    objectName: "roleEditorCloseButton"
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    hoverEnabled: true
                    onClicked: root.close()
                    contentItem: Text {
                        text: "×"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: closeButton.hovered ? "#2C433D" : "#6C7973"
                        font.family: root.uiFont
                        font.pixelSize: 22
                    }
                    background: Rectangle {
                        radius: 16
                        color: closeButton.hovered ? "#F1ECE3" : "transparent"
                    }
                }
            }

            // 主体：角色列表 + 编辑表单
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 18

                // 左侧角色列表
                Rectangle {
                    id: rolesPanel
                    Layout.preferredWidth: 216
                    Layout.fillHeight: true
                    radius: 16
                    color: "#F8F5EE"
                    border.width: 1
                    border.color: "#ECE5D9"

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            Layout.rightMargin: 4
                            Layout.topMargin: 2
                            spacing: 6
                            Text {
                                text: "角色列表"
                                color: "#6D7A74"
                                font.family: root.uiFont
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.5
                            }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                Layout.preferredHeight: 20
                                Layout.preferredWidth: countText.implicitWidth + 14
                                radius: 10
                                color: "#E9F2ED"
                                Text {
                                    id: countText
                                    anchors.centerIn: parent
                                    text: String(chat.roles ? chat.roles.length : 0)
                                    color: "#2C6B5E"
                                    font.family: root.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: roleList
                                objectName: "roleList"
                                anchors.fill: parent
                                clip: true
                                spacing: 4
                                model: chat.roles
                                boundsBehavior: Flickable.StopAtBounds
                                ScrollBar.vertical: ScrollBar {
                                    policy: ScrollBar.AsNeeded
                                    contentItem: Rectangle {
                                        implicitWidth: 5
                                        radius: 3
                                        color: "#C6D2CC"
                                        opacity: parent.active ? 1 : 0.4
                                    }
                                    background: Item {}
                                }
                                delegate: Item {
                                    id: roleRow
                                    width: roleList.width
                                    height: 56
                                    readonly property bool selected: root.editingIndex === index
                                    readonly property string roleName: modelData && modelData.name !== undefined && modelData.name !== null
                                                                            ? String(modelData.name) : "未命名角色"
                                    readonly property string rolePrompt: modelData && modelData.prompt !== undefined && modelData.prompt !== null
                                                                              ? String(modelData.prompt) : ""

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.rightMargin: 2
                                        radius: 11
                                        color: roleRow.selected ? "#DFF1EA" : (roleHover.hovered ? "#F0EBE1" : "transparent")
                                        border.width: roleRow.selected ? 1 : 0
                                        border.color: "#A9DAC9"
                                        Behavior on color { ColorAnimation { duration: 90 } }

                                        Column {
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.leftMargin: 11
                                            anchors.rightMargin: 9
                                            spacing: 2
                                            Text {
                                                width: parent.width
                                                text: roleRow.roleName
                                                color: roleRow.selected ? "#13463E" : "#2C423D"
                                                font.family: root.uiFont
                                                font.pixelSize: 13
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                            }
                                            Text {
                                                width: parent.width
                                                text: root.promptPreview(roleRow.rolePrompt)
                                                color: "#89948E"
                                                font.family: root.uiFont
                                                font.pixelSize: 11
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: roleHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (root.editingIndex !== index)
                                                root.loadRole(index);
                                        }
                                    }
                                }
                            }

                            Column {
                                anchors.centerIn: parent
                                spacing: 4
                                visible: !chat.roles || chat.roles.length === 0
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "还没有角色"
                                    color: "#7C8882"
                                    font.family: root.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "点击下方按钮新建"
                                    color: "#A0AAA4"
                                    font.family: root.uiFont
                                    font.pixelSize: 11
                                }
                            }
                        }

                        Button {
                            id: addRoleButton
                            objectName: "roleAddButton"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            hoverEnabled: true
                            onClicked: {
                                root.startCreate();
                                Qt.callLater(function() { nameField.forceActiveFocus(); });
                            }
                            contentItem: Text {
                                text: "+  新增角色"
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                color: "#FFFFFF"
                                font.family: root.uiFont
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            background: Rectangle {
                                radius: 11
                                color: addRoleButton.down ? "#0A3833" : (addRoleButton.hovered ? "#15675C" : "#0F4E46")
                                Behavior on color { ColorAnimation { duration: 110 } }
                            }
                        }
                    }
                }

                // 右侧编辑表单
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: root.editingIndex >= 0 ? "编辑角色" : "新建角色"
                            color: "#173A34"
                            font.family: root.uiFont
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }
                        Rectangle {
                            visible: root.editingIndex < 0
                            Layout.preferredHeight: 20
                            Layout.preferredWidth: newBadgeText.implicitWidth + 14
                            radius: 10
                            color: "#E4F3ED"
                            Text {
                                id: newBadgeText
                                anchors.centerIn: parent
                                text: "未保存"
                                color: "#256C5F"
                                font.family: root.uiFont
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            visible: root.savedFlash
                            text: "✓ 已保存"
                            color: "#1F7A68"
                            font.family: root.uiFont
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    Item { Layout.preferredHeight: 12 }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: "角色名称"
                            color: "#314B45"
                            font.family: root.uiFont
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: nameField.text.length + " / 24"
                            color: "#99A39D"
                            font.family: root.uiFont
                            font.pixelSize: 11
                        }
                    }

                    Item { Layout.preferredHeight: 6 }

                    TextField {
                        id: nameField
                        objectName: "roleNameInput"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        placeholderText: "例如：产品经理、英语老师"
                        placeholderTextColor: "#9BA59F"
                        maximumLength: 24
                        selectByMouse: true
                        font.family: root.uiFont
                        font.pixelSize: 14
                        color: "#19342F"
                        selectionColor: "#A6DFCD"
                        selectedTextColor: "#0B2F2A"
                        leftPadding: 13
                        rightPadding: 13
                        verticalAlignment: TextInput.AlignVCenter
                        onTextChanged: root.onDraftEdited()
                        onAccepted: promptField.forceActiveFocus()
                        background: Rectangle {
                            radius: 11
                            color: nameField.activeFocus ? "#FFFFFF" : "#FAF8F3"
                            border.width: nameField.activeFocus ? 1.5 : 1
                            border.color: nameField.activeFocus ? "#2B8A79" : "#E2DCD1"
                            Behavior on border.color { ColorAnimation { duration: 120 } }
                        }
                    }

                    Item { Layout.preferredHeight: 12 }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: "角色提示词"
                            color: "#314B45"
                            font.family: root.uiFont
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: promptField.text.length + " / 1500"
                            color: promptField.text.length > 1500 ? "#C05043" : "#99A39D"
                            font.family: root.uiFont
                            font.pixelSize: 11
                            font.weight: promptField.text.length > 1500 ? Font.DemiBold : Font.Normal
                        }
                    }

                    Item { Layout.preferredHeight: 4 }

                    Text {
                        Layout.fillWidth: true
                        text: "提示词不会展示给其他成员，仅在你选择该角色提问时发送给 AI。"
                        color: "#8E9993"
                        font.family: root.uiFont
                        font.pixelSize: 11
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }

                    Item { Layout.preferredHeight: 6 }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 96
                        radius: 12
                        color: "#FAF8F3"
                        border.width: promptField.activeFocus ? 1.5 : 1
                        border.color: promptField.activeFocus ? "#2B8A79" : "#E2DCD1"
                        Behavior on border.color { ColorAnimation { duration: 120 } }

                        ScrollView {
                            id: promptScroll
                            contentWidth: availableWidth
                            anchors.fill: parent
                            anchors.margins: 2
                            clip: true
                            background: Rectangle { color: "transparent" }
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                contentItem: Rectangle {
                                    implicitWidth: 5
                                    radius: 3
                                    color: "#C5D2CC"
                                    opacity: parent.active ? 1 : 0.4
                                }
                                background: Item {}
                            }

                            TextArea {
                                id: promptField
                                implicitWidth: 120
                                implicitHeight: Math.max(60, contentHeight + topPadding + bottomPadding)
                                objectName: "rolePromptInput"
                                width: Math.max(80, promptScroll.width - 12)
                                placeholderText: "描述角色的身份、语气与回答方式…"
                                placeholderTextColor: "#9BA59F"
                                wrapMode: TextEdit.Wrap
                                textFormat: TextEdit.PlainText
                                font.family: root.uiFont
                                font.pixelSize: 14
                                color: "#1D322D"
                                selectionColor: "#A6DFCD"
                                selectedTextColor: "#0B2F2A"
                                selectByMouse: true
                                activeFocusOnPress: true
                                leftPadding: 11
                                rightPadding: 11
                                topPadding: 10
                                bottomPadding: 10
                                background: Rectangle { color: "transparent" }
                                onTextChanged: root.onDraftEdited()
                                Keys.onPressed: function(event) {
                                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                            && (event.modifiers & Qt.ControlModifier)) {
                                        if (promptField.inputMethodComposing) {
                                            event.accepted = false;
                                            return;
                                        }
                                        event.accepted = true;
                                        root.saveCurrent();
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: errorBox
                        visible: root.localError.length > 0
                        Layout.fillWidth: true
                        Layout.topMargin: visible ? 10 : 0
                        Layout.preferredHeight: visible ? Math.max(36, errorLabel.implicitHeight + 16) : 0
                        radius: 10
                        color: "#FCEDEA"
                        border.width: 1
                        border.color: "#F1C9C2"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 7
                            Rectangle {
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                radius: 8
                                color: "#D25D4C"
                                Text {
                                    anchors.centerIn: parent
                                    text: "!"
                                    color: "#FFFFFF"
                                    font.family: root.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }
                            }
                            Text {
                                id: errorLabel
                                Layout.fillWidth: true
                                text: root.localError
                                color: "#8C3B31"
                                font.family: root.uiFont
                                font.pixelSize: 12
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 12 }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Button {
                            id: deleteButton
                            objectName: "roleDeleteButton"
                            visible: root.editingIndex >= 0
                            Layout.preferredHeight: 40
                            Layout.preferredWidth: 108
                            hoverEnabled: true
                            onClicked: root.requestDelete()
                            contentItem: Text {
                                text: "删除角色"
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                color: deleteButton.hovered ? "#9E3B2E" : "#B24A3C"
                                font.family: root.uiFont
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                            background: Rectangle {
                                radius: 11
                                color: deleteButton.hovered ? "#FBEFEC" : "transparent"
                                border.width: 1
                                border.color: deleteButton.hovered ? "#E2B6AE" : "#E9C6BF"
                                Behavior on color { ColorAnimation { duration: 110 } }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Button {
                            id: cancelButton
                            objectName: "roleCancelButton"
                            Layout.preferredHeight: 40
                            Layout.preferredWidth: 84
                            hoverEnabled: true
                            onClicked: root.close()
                            contentItem: Text {
                                text: "关闭"
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                color: cancelButton.hovered ? "#2C433D" : "#5D6C66"
                                font.family: root.uiFont
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }
                            background: Rectangle {
                                radius: 11
                                color: cancelButton.hovered ? "#F1ECE3" : "transparent"
                                border.width: 1
                                border.color: "#DFD9CE"
                            }
                        }

                        Button {
                            id: saveButton
                            objectName: "roleSaveButton"
                            Layout.preferredHeight: 40
                            Layout.preferredWidth: 108
                            hoverEnabled: true
                            onClicked: root.saveCurrent()
                            contentItem: Text {
                                text: root.editingIndex >= 0 ? "保存修改" : "保存角色"
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                color: "#FFFFFF"
                                font.family: root.uiFont
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            background: Rectangle {
                                radius: 11
                                color: saveButton.down ? "#0A3833" : (saveButton.hovered ? "#15675C" : "#0F4E46")
                                Behavior on color { ColorAnimation { duration: 110 } }
                            }
                        }
                    }
                }
            }
        }
    }
}
