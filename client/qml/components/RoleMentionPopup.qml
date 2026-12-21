import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

// 输入 @ 呼出的本地 AI 角色选择弹层 —— 支持实时过滤与 ↑/↓/Enter/Esc 键盘操作
Popup {
    id: root
    width: 284
    padding: 5
    modal: false
    focus: false
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

    property var roles: []
    property string filterKeyword: ""
    property int highlightedIndex: 0

    signal roleChosen(var roleObj)
    signal manageRolesRequested()

    readonly property var filteredRoles: {
        var list = root.roles ? root.roles : [];
        var kw = root.filterKeyword.trim().toLowerCase();
        if (kw.length === 0)
            return list;
        var out = [];
        for (var i = 0; i < list.length; ++i) {
            var r = list[i];
            if (String(r.name).toLowerCase().indexOf(kw) >= 0
                || String(r.avatar).toLowerCase().indexOf(kw) >= 0) {
                out.push(r);
            }
        }
        return out;
    }

    onFilteredRolesChanged: {
        if (highlightedIndex >= filteredRoles.length)
            highlightedIndex = Math.max(0, filteredRoles.length - 1);
    }

    function moveHighlight(delta) {
        var n = filteredRoles.length;
        if (n <= 0)
            return;
        highlightedIndex = (highlightedIndex + delta + n) % n;
    }

    function confirmHighlighted() {
        if (highlightedIndex >= 0 && highlightedIndex < filteredRoles.length) {
            roleChosen(filteredRoles[highlightedIndex]);
            close();
            return true;
        }
        return false;
    }

    background: Rectangle {
        radius: Theme.radiusMd
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline
    }

    contentItem: ColumnLayout {
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 3
            Layout.bottomMargin: 3
            Text {
                Layout.fillWidth: true
                text: "选择要 @提问 的本地 AI 角色"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
            }
            Text {
                text: "↑↓ 选择 · Enter"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
        }

        // Empty filter match fallback
        Text {
            visible: root.filteredRoles.length === 0
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.topMargin: 6
            Layout.bottomMargin: 6
            text: "无匹配角色，可点击下方新建"
            color: Theme.textSecondary
            font.family: Theme.fontUI
            font.pixelSize: 12
        }

        Repeater {
            model: root.filteredRoles
            delegate: Rectangle {
                readonly property bool isCur: index === root.highlightedIndex
                Layout.fillWidth: true
                Layout.preferredHeight: 44
                radius: Theme.radiusSm
                color: isCur ? Theme.accentSoftBg : (rowHover.hovered ? Theme.hoverSurface : "transparent")
                border.width: isCur ? 1 : 0
                border.color: Theme.accentSoftBdr

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26
                        radius: Theme.radiusSm
                        color: modelData.color ? modelData.color : "#2B5F82"
                        Text {
                            anchors.centerIn: parent
                            text: modelData.avatar ? modelData.avatar : "AI"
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
                            text: "@" + modelData.name
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                        Text {
                            Layout.fillWidth: true
                            text: modelData.prompt
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                    }
                }

                MouseArea {
                    id: rowHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.highlightedIndex = index
                    onClicked: {
                        root.roleChosen(modelData);
                        root.close();
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            Layout.topMargin: 2
            Layout.bottomMargin: 2
            color: Theme.borderSubtle
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            radius: Theme.radiusSm
            color: mgrHover.hovered ? Theme.hoverSurface : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 6
                LucideIcon { width: 13; height: 13; name: "sliders"; iconColor: Theme.textSecondary }
                Text {
                    Layout.fillWidth: true
                    text: "管理本地 AI 角色…"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            MouseArea {
                id: mgrHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.close();
                    root.manageRolesRequested();
                }
            }
        }
    }
}
