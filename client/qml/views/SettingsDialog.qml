import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

Popup {
    id: root
    required property var store
    required property var backend
    signal configureAI()
    property int section: 0
    modal: true
    focus: true
    anchors.centerIn: parent
    width: Math.min(600,parent.width-24)
    height: 338
    padding: 0
    Overlay.modal: Rectangle { color:"#550D233A" }
    background: Rectangle { radius:16;color:Theme.cardSurface;border.color:Theme.borderHairline }

    component Caption: Text {
        font.family:Theme.fontUI
        font.pixelSize:14
        color:Theme.textPrimary
        verticalAlignment:Text.AlignVCenter
    }
    component Option: RowLayout {
        id:opt
        required property string title
        required property var choices
        required property bool second
        signal choose(bool value)
        Layout.fillWidth:true
        Layout.preferredHeight:52
        Caption {text:opt.title;Layout.fillWidth:true}
        Rectangle {
            implicitWidth:182;implicitHeight:35;radius:10;color:Theme.subtleSurface
            RowLayout {
                anchors.fill:parent;anchors.margins:3;spacing:2
                Repeater {
                    model:opt.choices
                    Button {
                        Layout.fillWidth:true;Layout.fillHeight:true;Layout.preferredWidth:1
                        readonly property bool selected:index===Number(opt.second)
                        background:Rectangle {radius:8;color:parent.selected?Theme.cardSurface:parent.hovered?Theme.hoverSurface:"transparent"}
                        contentItem:Caption {text:modelData;font.pixelSize:13;color:parent.selected?Theme.accent:Theme.textSecondary;horizontalAlignment:Text.AlignHCenter}
                        onClicked:opt.choose(index===1)
                    }
                }
            }
        }
    }
    contentItem:RowLayout {
        spacing:0
        ColumnLayout {
            Layout.preferredWidth:146;Layout.fillHeight:true;Layout.margins:14;spacing:6
            Caption {text:"设置";font.pixelSize:19;font.bold:true;Layout.leftMargin:12;Layout.preferredHeight:48}
            Repeater {
                model:["页面设置","AI 设置","快捷键设置"]
                Button {
                    Layout.fillWidth:true;implicitHeight:43
                    background:Rectangle {radius:10;color:root.section===index?Theme.activeSurface:parent.hovered?Theme.hoverSurface:"transparent"}
                    contentItem:RowLayout {
                        spacing:10
                        LucideIcon {Layout.leftMargin:6;name:["panelLeft","at","sliders"][index];iconColor:root.section===index?Theme.accent:Theme.textSecondary}
                        Caption {text:modelData;color:root.section===index?Theme.accent:Theme.textPrimary;Layout.fillWidth:true}
                    }
                    onClicked:root.section=index
                }
            }
            Item {Layout.fillHeight:true}
        }
        Rectangle {Layout.fillHeight:true;implicitWidth:1;color:Theme.borderHairline}
        ColumnLayout {
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:24;spacing:8
            RowLayout {
                Caption {text:["页面设置","AI 设置","快捷键设置"][root.section];font.bold:true;font.pixelSize:17;Layout.fillWidth:true}
                ToolButton {
                    implicitWidth:30;implicitHeight:30
                    background:Rectangle {radius:8;color:parent.hovered?Theme.hoverSurface:"transparent"}
                    contentItem:LucideIcon {name:"close";iconColor:Theme.textSecondary}
                    onClicked:root.close()
                }
            }
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Theme.borderHairline}
            Option {visible:root.section===0;title:"外观主题";choices:["浅色","深色"];second:Theme.darkMode;onChoose:v=>Theme.darkMode=v}
            Option {visible:root.section===0;title:"消息间距";choices:["标准","紧凑"];second:Theme.compactDensity;onChoose:v=>Theme.compactDensity=v}
            Button {
                visible:root.section===1;enabled:!demoMode&&root.store.authenticated
                Layout.fillWidth:true;implicitHeight:50
                background:Rectangle {radius:10;color:parent.hovered?Theme.hoverSurface:Theme.subtleSurface}
                contentItem:RowLayout {
                    Caption {text:"AI 调用接口设置";color:Theme.accent;Layout.leftMargin:8;Layout.fillWidth:true}
                    LucideIcon {name:"chevronRight";iconColor:Theme.accent}
                }
                onClicked:{root.close();root.configureAI()}
            }
            Option {visible:root.section===1;title:"群聊提问后";choices:["保持 @","取消 @"];second:Theme.autoResetAiTarget;onChoose:v=>Theme.autoResetAiTarget=v}
            Option {visible:root.section===2;title:"发送消息";choices:["Enter","Ctrl+Enter"];second:Theme.ctrlEnterToSend;onChoose:v=>Theme.ctrlEnterToSend=v}
            RowLayout {
                visible:root.section===2;Layout.preferredHeight:44
                Caption {text:"换行";Layout.fillWidth:true}
                Caption {text:Theme.ctrlEnterToSend?"Enter":"Shift+Enter";color:Theme.textSecondary;Layout.rightMargin:12}
            }
            Item {Layout.fillHeight:true}
        }
    }
}
