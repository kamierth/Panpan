import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

// 本地 AI 角色管理主从面板（查看 / 新增 / 编辑名称与提示词 / 6色头像选择 / 二次确认删除 / 直接选为 @提问 对象）
Popup {
    id: root
    modal: true
    focus: true
    padding: 0
    closePolicy: Popup.CloseOnEscape
    width: Math.min(690, (parent ? parent.width : 1020) - 64)
    height: Math.min(486, (parent ? parent.height : 680) - 56)
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: parent ? Math.round((parent.height - height) / 2) : 0

    required property var backend
    signal selectRoleAndClose(var roleObj)

    property string currentRoleId: ""
    property string selectedColor: "#2B5F82"
    property string formError: ""
    property bool confirmDeletePending: false
    property bool savedFlash: false

    Timer {
        id: savedFlashTimer
        interval: 1500
        repeat: false
        onTriggered: root.savedFlash = false
    }

    function openForRole(roleId) {
        root.formError = "";
        root.confirmDeletePending = false;
        root.savedFlash = false;
        var list = root.backend.roles ? root.backend.roles : [];

        if (roleId && roleId.length > 0) {
            for (var i = 0; i < list.length; ++i) {
                if (list[i].id === roleId) {
                    loadRoleObject(list[i]);
                    open();
                    return;
                }
            }
        }
        if (list.length > 0)
            loadRoleObject(list[0]);
        else
            startCreateNew();
        open();
    }

    function startCreateNew() {
        root.currentRoleId = "";
        nameInput.text = "";
        avatarInput.text = "";
        promptInput.text = "";
        root.selectedColor = Theme.rolePalette[0];
        root.formError = "";
        root.confirmDeletePending = false;
        root.savedFlash = false;
        Qt.callLater(function() { nameInput.forceActiveFocus(); });
    }

    function loadRoleObject(r) {
        if (!r)
            return;
        root.currentRoleId = r.id;
        nameInput.text = r.name;
        avatarInput.text = r.avatar;
        promptInput.text = r.prompt;
        root.selectedColor = r.color ? r.color : Theme.rolePalette[0];
        root.formError = "";
        root.confirmDeletePending = false;
        root.savedFlash = false;
    }

    function performSave(alsoSelectForAsk) {
        root.formError = "";
        var n = nameInput.text.trim();
        var p = promptInput.text.trim();
        var av = avatarInput.text.trim();
        if (n.length === 0 || n.length > 24) {
            root.formError = "角色名称需为 1–24 个字符";
            nameInput.forceActiveFocus();
            return;
        }
        if (p.length === 0 || p.length > 1500) {
            root.formError = "角色提示词需为 1–1500 个字符";
            promptInput.forceActiveFocus();
            return;
        }
        if (av.length === 0)
            av = n.slice(0, 1).toUpperCase();

        var savedId = root.backend.saveRole(root.currentRoleId, n, av, root.selectedColor, p);
        if (savedId.length === 0) {
            root.formError = "保存失败，请检查输入长度";
            return;
        }
        root.currentRoleId = savedId;
        avatarInput.text = av;
        root.savedFlash = true;
        savedFlashTimer.restart();

        if (alsoSelectForAsk) {
            var list = root.backend.roles;
            for (var i = 0; i < list.length; ++i) {
                if (list[i].id === savedId) {
                    root.selectRoleAndClose(list[i]);
                    root.close();
                    return;
                }
            }
        }
    }

    Overlay.modal: Rectangle {
        color: Theme.darkMode ? "#88090B0E" : "#55181C24"
    }

    background: Rectangle {
        radius: 7
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline
        clip: true
    }

    contentItem: RowLayout {
        spacing: 0

        // 1. 左侧角色列表栏 (220px)
        Rectangle {
            Layout.preferredWidth: 220
            Layout.fillHeight: true
            color: Theme.subtleSurface
            topLeftRadius: 7
            bottomLeftRadius: 7

            Rectangle {
                anchors.right: parent.right
                width: 1; height: parent.height
                color: Theme.borderHairline
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "本地 AI 角色"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        height: 25
                        width: newBtnRow.implicitWidth + 14
                        radius: Theme.radiusSm
                        color: newHover.hovered ? Theme.hoverSurface : Theme.cardSurface
                        border.width: 1
                        border.color: Theme.borderHairline

                        RowLayout {
                            id: newBtnRow
                            anchors.centerIn: parent
                            spacing: 4
                            LucideIcon { width: 11; height: 11; name: "plus"; iconColor: Theme.textPrimary }
                            Text {
                                text: "新建"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }
                        }

                        MouseArea {
                            id: newHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.startCreateNew()
                        }
                    }
                }

                ListView {
                    id: masterList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 4
                    model: root.backend.roles
                    boundsBehavior: Flickable.StopAtBounds

                    delegate: Rectangle {
                        readonly property bool isSel: root.currentRoleId === modelData.id
                        width: masterList.width
                        height: 48
                        radius: 5
                        color: isSel ? Theme.cardSurface : (rItemHover.hovered ? Theme.hoverSurface : "transparent")
                        border.width: isSel ? 1 : 0
                        border.color: Theme.borderHairline

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 8

                            Rectangle {
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                radius: 5
                                color: modelData.color ? modelData.color : "#2B5F82"
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.avatar
                                    color: "#FFFFFF"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: isSel ? Font.DemiBold : Font.Medium
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.prompt
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }
                            }
                        }

                        MouseArea {
                            id: rItemHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.loadRoleObject(modelData)
                        }
                    }
                }
            }
        }

        // 2. 右侧详情编辑表单
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: 18
            spacing: 12

            // 头部与关闭按钮
            RowLayout {
                Layout.fillWidth: true
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: root.currentRoleId.length > 0 ? "编辑角色与系统提示词" : "新建本地 AI 角色"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: "角色仅保存在本机；@提问时房间成员共享问题与回答，看不到角色提示词。"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    radius: Theme.radiusSm
                    color: dlgCloseHover.hovered ? Theme.hoverSurface : "transparent"
                    LucideIcon {
                        anchors.centerIn: parent
                        width: 13; height: 13
                        name: "close"
                        iconColor: Theme.textSecondary
                    }
                    MouseArea {
                        id: dlgCloseHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

            // 头像简称 + 配色选择 + 角色名称
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                // 实时头像预览
                Rectangle {
                    Layout.preferredWidth: 38
                    Layout.preferredHeight: 38
                    Layout.alignment: Qt.AlignBottom
                    radius: 6
                    color: root.selectedColor
                    Text {
                        anchors.centerIn: parent
                        text: avatarInput.text.trim().length > 0
                              ? avatarInput.text.trim().toUpperCase()
                              : (nameInput.text.trim().length > 0 ? nameInput.text.trim().slice(0, 1).toUpperCase() : "AI")
                        color: "#FFFFFF"
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                }

                // 头像文字 (1-2 字符)
                ColumnLayout {
                    Layout.preferredWidth: 74
                    spacing: 4
                    Text {
                        text: "头像简称"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 5
                        color: Theme.subtleSurface
                        border.width: 1
                        border.color: avatarInput.activeFocus ? Theme.accent : Theme.borderHairline
                        TextField {
                            id: avatarInput
                            anchors.fill: parent
                            maximumLength: 2
                            placeholderText: "CR"
                            placeholderTextColor: Theme.textMuted
                            selectByMouse: true
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            horizontalAlignment: TextInput.AlignHCenter
                            verticalAlignment: TextInput.AlignVCenter
                            background: Item {}
                        }
                    }
                }

                // 角色名称 (1-24 字符)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "角色名称"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: nameInput.length + " / 24"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 5
                        color: Theme.subtleSurface
                        border.width: 1
                        border.color: nameInput.activeFocus ? Theme.accent : Theme.borderHairline
                        TextField {
                            id: nameInput
                            anchors.fill: parent
                            maximumLength: 24
                            placeholderText: "例如：答辩考官"
                            placeholderTextColor: Theme.textMuted
                            selectByMouse: true
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            leftPadding: 10
                            rightPadding: 10
                            verticalAlignment: TextInput.AlignVCenter
                            background: Item {}
                            onTextEdited: root.formError = ""
                        }
                    }
                }
            }

            // 6 色低饱和头像色板
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: "标识配色："
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
                Repeater {
                    model: Theme.rolePalette
                    delegate: Rectangle {
                        width: 20
                        height: 20
                        radius: 4
                        color: modelData
                        border.width: root.selectedColor === modelData ? 2 : 0
                        border.color: Theme.textPrimary

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectedColor = modelData
                        }
                    }
                }
                Item { Layout.fillWidth: true }
            }

            // 系统提示词多行编辑框
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "角色系统提示词 (System Prompt)"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: promptInput.length + " / 1500"
                        color: promptInput.length > 1500 ? Theme.statusDanger : Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 5
                    color: Theme.subtleSurface
                    border.width: 1
                    border.color: promptInput.activeFocus ? Theme.accent : Theme.borderHairline
                    clip: true

                    Flickable {
                        id: promptScroll
                        anchors.fill: parent
                        anchors.margins: 2
                        contentWidth: width
                        contentHeight: promptInput.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true

                        TextArea.flickable: TextArea {
                            id: promptInput
                            placeholderText: "描述该角色的身份、回答语气与输出格式约束（请勿填写密钥等敏感信息）…"
                            placeholderTextColor: Theme.textMuted
                            color: Theme.textPrimary
                            selectionColor: Theme.textSelection
                            selectedTextColor: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            wrapMode: TextEdit.Wrap
                            textFormat: TextEdit.PlainText
                            selectByMouse: true
                            leftPadding: 9
                            rightPadding: 9
                            topPadding: 7
                            bottomPadding: 7
                            background: Item {}
                            onTextChanged: root.formError = ""
                        }
                    }
                }
            }

            // 底部操作按钮行
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // 删除按钮（带二次确认保护）
                Rectangle {
                    visible: root.currentRoleId.length > 0
                    Layout.preferredHeight: 30
                    Layout.preferredWidth: delRow.implicitWidth + 16
                    radius: Theme.radiusSm
                    color: root.confirmDeletePending
                           ? Theme.statusDangerBg
                           : (delArea.hovered ? Theme.hoverSurface : "transparent")
                    border.width: 1
                    border.color: root.confirmDeletePending ? Theme.statusDangerBdr : Theme.borderHairline

                    RowLayout {
                        id: delRow
                        anchors.centerIn: parent
                        spacing: 5
                        LucideIcon { width: 12; height: 12; name: "trash"; iconColor: Theme.statusDanger }
                        Text {
                            text: root.confirmDeletePending ? "再次点击确认删除" : "删除"
                            color: Theme.statusDanger
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                        }
                    }

                    MouseArea {
                        id: delArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!root.confirmDeletePending) {
                                root.confirmDeletePending = true;
                            } else {
                                var idToRemove = root.currentRoleId;
                                root.backend.deleteRole(idToRemove);
                                var list = root.backend.roles;
                                if (list && list.length > 0)
                                    root.loadRoleObject(list[0]);
                                else
                                    root.startCreateNew();
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: root.formError.length > 0
                          ? root.formError
                          : (root.savedFlash ? "已保存更改" : "")
                    color: root.formError.length > 0 ? Theme.statusDanger : Theme.statusOnline
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }

                // 保存并直接设为 @提问角色
                Rectangle {
                    visible: root.backend.inRoom
                    Layout.preferredHeight: 30
                    Layout.preferredWidth: saveAskLbl.implicitWidth + 20
                    radius: Theme.radiusSm
                    color: saveAskHover.hovered ? Theme.hoverSurface : Theme.subtleSurface
                    border.width: 1
                    border.color: Theme.borderHairline

                    Text {
                        id: saveAskLbl
                        anchors.centerIn: parent
                        text: "保存并 @提问"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: saveAskHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.performSave(true)
                    }
                }

                // 保存按钮
                Rectangle {
                    Layout.preferredHeight: 30
                    Layout.preferredWidth: 74
                    radius: Theme.radiusSm
                    color: saveHover.pressed ? Theme.accentPressed : (saveHover.hovered ? Theme.accentHover : Theme.accent)

                    Text {
                        anchors.centerIn: parent
                        text: "保存"
                        color: Theme.accentText
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: saveHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.performSave(false)
                    }
                }
            }
        }
    }
}
