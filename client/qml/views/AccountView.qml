import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

Rectangle {
    id:page
    required property var store
    property bool signup:false
    color:Theme.contentSurface
    function submit(){
        if(!wire.connected){wire.open();return}
        if(!identity.text.trim()||!pwd.text){store.notice="请填写完整";return}
        if(signup && pwd.length<8){store.notice="密码至少 8 位";return}
        if(signup && pwd.text!==confirm.text){store.notice="两次输入的密码不一致";return}
        store.auth(signup?"register":"login",signup?{name:identity.text.trim(),password:pwd.text,avatar:"default"}:{uid:identity.text.trim(),password:pwd.text})
    }
    onVisibleChanged:{pwd.clear();confirm.clear();signup=false;identity.text=store.currentUserId}
    ColumnLayout {
        anchors.centerIn:parent;width:308;spacing:16
        AvatarItem {Layout.alignment:Qt.AlignHCenter;implicitHeight:72;implicitWidth:72;source:Theme.defaultPhoto;circle:true;maskColor:page.color}
        Label {Layout.alignment:Qt.AlignHCenter;text:signup?"注册 Panpan":"Panpan";font.pixelSize:23;font.bold:true;color:Theme.textPrimary}
        TextField {
            id:identity;Layout.fillWidth:true;implicitHeight:44;leftPadding:14;maximumLength:24
            placeholderText:signup?"昵称":"个人号码";color:Theme.textPrimary;placeholderTextColor:Theme.textMuted
            background:Rectangle {radius:11;color:Theme.cardSurface;border.color:identity.activeFocus?Theme.accent:Theme.borderControl}
            onAccepted:pwd.forceActiveFocus()
        }
        TextField {
            id:pwd;Layout.fillWidth:true;implicitHeight:44;leftPadding:14
            placeholderText:signup?"设置密码，至少 8 位":"密码";echoMode:TextInput.Password;color:Theme.textPrimary;placeholderTextColor:Theme.textMuted
            background:Rectangle {radius:11;color:Theme.cardSurface;border.color:pwd.activeFocus?Theme.accent:Theme.borderControl}
            onAccepted:signup?confirm.forceActiveFocus():page.submit()
        }
        TextField {
            id:confirm;visible:signup;Layout.fillWidth:true;implicitHeight:44;leftPadding:14
            placeholderText:"再次输入密码";echoMode:TextInput.Password;color:Theme.textPrimary;placeholderTextColor:Theme.textMuted
            background:Rectangle {radius:11;color:Theme.cardSurface;border.color:confirm.activeFocus?Theme.accent:Theme.borderControl}
            onAccepted:page.submit()
        }
        Label {visible:!!text;text:store.notice||(!wire.connected?"未连接到本机服务":"");color:Theme.statusDanger;wrapMode:Text.Wrap;Layout.fillWidth:true;textFormat:Text.PlainText}
        Button {
            id:go;Layout.fillWidth:true;implicitHeight:43;onClicked:page.submit()
            background:Rectangle {radius:11;color:go.hovered?Theme.accentHover:Theme.accent}
            contentItem:Label {text:!wire.connected?"重新连接":signup?"注册并获取个人号码":"登录";color:"white";horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
        }
        Button {
            id: switchMode
            Layout.fillWidth:true
            Layout.topMargin:-6
            implicitHeight:43
            text:page.signup?"返回登录":"注册新账号"
            hoverEnabled:true
            background:Rectangle {
                radius:11
                color:switchMode.down?Theme.activeSurface:switchMode.hovered?Theme.hoverSurface:Theme.cardSurface
                border.color:switchMode.hovered||switchMode.visualFocus?Theme.accent:Theme.borderControl
            }
            contentItem:Label {
                text:switchMode.text
                font.family:Theme.fontUI
                font.pixelSize:14
                color:Theme.accent
                horizontalAlignment:Text.AlignHCenter
                verticalAlignment:Text.AlignVCenter
            }
            onClicked:{
                page.signup=!page.signup
                identity.clear();pwd.clear();confirm.clear();store.notice=""
                identity.forceActiveFocus()
            }
        }
    }
}
