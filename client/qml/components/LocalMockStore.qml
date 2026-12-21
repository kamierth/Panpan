import QtQuick
import "../theme"

// 本地多会话与账号演示状态存储 —— 复用 mockBackend 的剪贴板、AI角色管理与异常状态模拟，承载纯数字账号/群号、私聊与群聊交互
Item {
    id: root
    visible: false

    required property var backend

    // 账号鉴权与“我的”资料状态（个人号码纯数字字符串，从 100001 起）
    property bool authenticated: true
    property string currentUserId: "100001"
    property string currentUserName: "周浩东"
    property string currentUserAvatar: Theme.defaultUserAvatars[0]
    property string currentUserBio: "爱拍照，也爱逛吃"

    // 自增分配游标（用户从 100001 起，群从 200001 起）
    property int nextUserSeq: 100007
    property int nextGroupSeq: 200005
    property int nextMsgSeq: 500
    property int revision: 0

    // 当前选中的会话与会话过滤
    property string activeSessionId: "group_200001"
    property var sessions: []
    property var activeSession: null
    property var activeMessages: []
    property var activeGroupMembers: []

    // 本地 AI 异步生成模拟状态（非阻塞）
    property bool aiThinking: Boolean(backend && backend.aiThinking) || localAiBusy
    property string aiThinkingRole: localAiBusy ? pendingAiRoleName : (backend ? backend.aiThinkingRole : "")
    property bool localAiBusy: false
    property string pendingAiRoleName: ""
    property string pendingAiRoleId: ""
    property string pendingAiRoleAvatar: ""
    property string pendingAiRoleColor: "#2F8CEB"
    property string pendingAiSessionId: ""
    property string pendingAiPromptText: ""

    // 内部字典表
    property var usersMap: ({})
    property var groupsMap: ({})
    property var messagesMap: ({})

    Component.onCompleted: {
        initMockData();
    }

    function pad2(n) {
        return n < 10 ? ("0" + n) : String(n);
    }

    function nowTimeText() {
        var d = new Date();
        return pad2(d.getHours()) + ":" + pad2(d.getMinutes());
    }

    function nowEpochMinutes() {
        var d = new Date();
        return d.getHours() * 60 + d.getMinutes();
    }

    function peekNextUserId() {
        return String(root.nextUserSeq);
    }

    function peekNextGroupId() {
        return String(root.nextGroupSeq);
    }

    function parseSegments(rawText) {
        var text = String(rawText || "");
        var segs = [];
        var cursor = 0;

        while (cursor < text.length) {
            var start = text.indexOf("```", cursor);
            if (start < 0) {
                var rest = text.slice(cursor);
                if (rest.length > 0 || segs.length === 0)
                    segs.push({ type: "text", content: rest, lang: "" });
                break;
            }
            if (start > cursor) {
                var before = text.slice(cursor, start);
                if (before.trim().length > 0)
                    segs.push({ type: "text", content: before.replace(/\n+$/, ""), lang: "" });
            }
            var langEnd = text.indexOf("\n", start + 3);
            var endFence = -1;
            var lang = "Code";
            var codeBody = "";

            if (langEnd < 0) {
                codeBody = text.slice(start + 3);
                cursor = text.length;
            } else {
                var header = text.slice(start + 3, langEnd).trim();
                if (header.length > 0)
                    lang = header;
                endFence = text.indexOf("```", langEnd + 1);
                if (endFence < 0) {
                    codeBody = text.slice(langEnd + 1);
                    cursor = text.length;
                } else {
                    codeBody = text.slice(langEnd + 1, endFence).replace(/\n$/, "");
                    cursor = endFence + 3;
                    if (cursor < text.length && text.charAt(cursor) === "\n")
                        cursor += 1;
                }
            }
            segs.push({ type: "code", content: codeBody, lang: lang });
        }

        if (segs.length === 0)
            segs.push({ type: "text", content: text, lang: "" });
        return segs;
    }

    function getUserById(uid) {
        var u = root.usersMap[String(uid || "")];
        return u ? u : null;
    }

    function getGroupById(gid) {
        var g = root.groupsMap[String(gid || "")];
        return g ? g : null;
    }

    function allContactsExceptSelf() {
        var out = [];
        var keys = Object.keys(root.usersMap).sort();
        for (var i = 0; i < keys.length; ++i) {
            var u = root.usersMap[keys[i]];
            if (u && u.userId !== root.currentUserId)
                out.push(u);
        }
        return out;
    }

    function demoLoginAccounts() {
        var ids = ["100001", "100002", "100006"];
        var out = [];
        for (var i = 0; i < ids.length; ++i) {
            if (root.usersMap[ids[i]])
                out.push(root.usersMap[ids[i]]);
        }
        return out;
    }

    function makeMsg(senderId, senderName, senderAvatarUrl, senderFallback, senderColor,
                     kind, targetRole, timeStr, mins, rawText, senderRoleTag) {
        root.nextMsgSeq += 1;
        var isDivider = (kind === "time" || kind === "system");
        return {
            msgId: "msg_" + root.nextMsgSeq,
            senderId: String(senderId || ""),
            senderName: String(senderName || ""),
            senderAvatarUrl: String(senderAvatarUrl || ""),
            senderAvatar: String(senderFallback || ""),
            senderColor: String(senderColor || "#2F8CEB"),
            senderBadge: String(senderRoleTag || ""),
            msgKind: kind,
            targetRole: String(targetRole || ""),
            msgTime: String(timeStr || ""),
            epochMinutes: mins,
            rawText: (targetRole ? "@"+targetRole+" " : "") + String(rawText || ""),
            segments: isDivider ? [] : parseSegments((targetRole ? "@"+targetRole+" " : "") + rawText),
            isOwn: false,
            groupedWithPrev: false,
            groupedWithNext: false
        };
    }

    function canGroupEntries(a, b) {
        if (!a || !b)
            return false;
        if (a.msgKind === "time" || a.msgKind === "system" || a.msgKind === "ai")
            return false;
        if (b.msgKind === "time" || b.msgKind === "system" || b.msgKind === "ai")
            return false;
        if (a.senderId !== b.senderId || a.senderId.length === 0)
            return false;
        if (a.targetRole.length > 0 || b.targetRole.length > 0)
            return false;
        return Math.abs(b.epochMinutes - a.epochMinutes) <= 2;
    }

    function decorateMessagesForSession(sessionId) {
        var rawList = root.messagesMap[sessionId] ? root.messagesMap[sessionId] : [];
        var sessionObj = findSessionById(sessionId);
        var groupOwnerId = "";
        if (sessionObj && sessionObj.chatType === "group") {
            var grp = getGroupById(sessionObj.targetId);
            if (grp)
                groupOwnerId = grp.ownerId;
        }

        var hydrated = [];
        for (var i = 0; i < rawList.length; ++i) {
            var item = Object.assign({}, rawList[i]);
            if (item.msgKind !== "time" && item.msgKind !== "system" && item.msgKind !== "ai") {
                var u = getUserById(item.senderId);
                if (u) {
                    item.senderName = u.name;
                    item.senderAvatarUrl = u.avatarUrl;
                    item.senderAvatar = u.name.slice(0, 1);
                    item.senderColor = u.color;
                }
                item.isOwn = (item.senderId === root.currentUserId);
                item.senderBadge = (groupOwnerId.length > 0 && item.senderId === groupOwnerId) ? "群主" : "";
            } else if (item.msgKind === "ai") {
                item.isOwn = false;
                item.senderBadge = "AI 角色";
            } else {
                item.isOwn = false;
            }
            hydrated.push(item);
        }

        for (var j = 0; j < hydrated.length; ++j) {
            hydrated[j].groupedWithPrev = (j > 0) ? canGroupEntries(hydrated[j - 1], hydrated[j]) : false;
            hydrated[j].groupedWithNext = (j + 1 < hydrated.length) ? canGroupEntries(hydrated[j], hydrated[j + 1]) : false;
        }
        return hydrated;
    }

    function computeSessionPreview(sessionObj) {
        var list = root.messagesMap[sessionObj.sessionId] || [];
        var lastText = sessionObj.chatType === "group" ? "暂无群消息" : "暂无私聊消息";
        var lastTime = "";
        for (var i = list.length - 1; i >= 0; --i) {
            var m = list[i];
            if (m.msgKind === "time")
                continue;
            lastTime = m.msgTime || lastTime;
            var clean = String(m.rawText || "").replace(/```[\s\S]*?```/g, "[代码片段]").replace(/\s+/g, " ").trim();
            if (m.msgKind === "system") {
                lastText = clean;
            } else if (sessionObj.chatType === "group") {
                var sName = m.senderName;
                if (m.msgKind !== "ai" && m.senderId === root.currentUserId)
                    sName = "我";
                else if (m.msgKind !== "ai" && root.usersMap[m.senderId])
                    sName = root.usersMap[m.senderId].name;
                lastText = sName + ": " + clean;
            } else {
                lastText = (m.msgKind === "ai" ? ("@" + m.senderName + ": ") : "") + clean;
            }
            break;
        }
        return { preview: lastText, time: lastTime };
    }

    function findSessionById(sid) {
        for (var i = 0; i < root.sessions.length; ++i) {
            if (root.sessions[i].sessionId === sid)
                return root.sessions[i];
        }
        return null;
    }

    function syncActiveState() {
        var nextSessions = [];
        var foundActive = null;

        for (var i = 0; i < root.sessions.length; ++i) {
            var s = Object.assign({}, root.sessions[i]);
            if (s.chatType === "private") {
                var u = getUserById(s.targetId);
                if (u) {
                    s.title = u.name;
                    s.avatarUrl = u.avatarUrl;
                    s.avatarFallback = u.name.slice(0, 1);
                    s.avatarColor = u.color;
                    s.subtitle = "个人号码 " + u.userId + " · " + (u.bio || "桌面端演示用户");
                    s.online = u.online;
                }
            } else {
                var g = getGroupById(s.targetId);
                if (g) {
                    s.title = g.name;
                    s.avatarUrl = "";
                    s.avatarFallback = g.name.slice(0, 1);
                    s.avatarColor = g.avatarColor;
                    s.memberCount = g.memberIds.length;
                    s.notice = g.notice;
                    s.ownerId = g.ownerId;
                    s.subtitle = "群号 " + g.groupId + " · " + g.memberIds.length + " 名成员";
                }
            }
            var meta = computeSessionPreview(s);
            s.lastPreview = meta.preview;
            if (meta.time.length > 0)
                s.lastTime = meta.time;

            if (s.sessionId === root.activeSessionId)
                foundActive = s;
            nextSessions.push(s);
        }

        if (!foundActive && nextSessions.length > 0) {
            foundActive = nextSessions[0];
            root.activeSessionId = foundActive.sessionId;
        }

        root.sessions = nextSessions;
        root.activeSession = foundActive;
        root.activeMessages = foundActive ? decorateMessagesForSession(foundActive.sessionId) : [];

        if (foundActive && foundActive.chatType === "group") {
            var grpObj = getGroupById(foundActive.targetId);
            var members = [];
            if (grpObj) {
                for (var k = 0; k < grpObj.memberIds.length; ++k) {
                    var mu = getUserById(grpObj.memberIds[k]);
                    if (mu) {
                        members.push({
                            userId: mu.userId,
                            name: mu.name,
                            avatarUrl: mu.avatarUrl,
                            color: mu.color,
                            bio: mu.bio,
                            online: mu.online,
                            isOwner: mu.userId === grpObj.ownerId,
                            isSelf: mu.userId === root.currentUserId
                        });
                    }
                }
            }
            root.activeGroupMembers = members;
        } else {
            root.activeGroupMembers = [];
        }

        root.revision += 1;
    }

    function initMockData() {
        var avs = Theme.defaultUserAvatars;
        var uMap = {};
        function seedUser(id, name, avIdx, col, bio, online) {
            uMap[id] = {
                userId: id,
                name: name,
                avatarUrl: avs[avIdx % avs.length],
                color: col,
                bio: bio,
                password: "123456",
                online: online
            };
        }

        seedUser("100001", "周浩东", 0, "#2F8CEB", "爱拍照，也爱逛吃", true);
        seedUser("100002", "林知夏", 1, "#38A3A5", "收集沿途的日落", true);
        seedUser("100003", "陈默",   2, "#5C7CFA", "今天也在骑车", true);
        seedUser("100004", "苏航",   3, "#4D9078", "喜欢老电影", true);
        seedUser("100005", "许嘉言", 4, "#7965C1", "周末去看海", false);
        seedUser("100006", "陆星河", 5, "#D97959", "晚安，明天见", true);
        root.usersMap = uMap;

        var gMap = {};
        gMap["200001"] = {
            groupId: "200001",
            name: "周末露营",
            notice: "周末一起去露营",
            ownerId: "100001",
            avatarColor: "#2F8CEB",
            memberIds: ["100001", "100002", "100003", "100004", "100005"],
            joined: true
        };
        gMap["200002"] = {
            groupId: "200002",
            name: "电影放映室",
            notice: "每月一起看两部电影",
            ownerId: "100002",
            avatarColor: "#38A3A5",
            memberIds: ["100001", "100002", "100003"],
            joined: true
        };
        gMap["200003"] = {
            groupId: "200003",
            name: "街头摄影",
            notice: "分享路上的风景",
            ownerId: "100005",
            avatarColor: "#5C7CFA",
            memberIds: ["100002", "100004", "100005", "100006"],
            joined: false
        };
        gMap["200004"] = {
            groupId: "200004",
            name: "羽毛球搭子",
            notice: "不定期约球",
            ownerId: "100006",
            avatarColor: "#4D9078",
            memberIds: ["100003", "100005", "100006"],
            joined: false
        };
        root.groupsMap = gMap;

        var mMap = {};

        // 1. 群聊 200001
        mMap["group_200001"] = [
            makeMsg("", "", "", "", "", "time", "", "今天 15:18", 918, "今天 15:18", ""),
            makeMsg("100003","陈默",uMap["100003"].avatarUrl,"陈","#5C7CFA","human","","15:19",919,"周六去湖边露营吧，有人一起吗？",""),
            makeMsg("100002","林知夏",uMap["100002"].avatarUrl,"林","#38A3A5","human","","15:19",919,"我去！帐篷和折叠椅我来带。",""),
            makeMsg("100001","周浩东",uMap["100001"].avatarUrl,"周","#2F8CEB","human","","15:20",920,"那我准备吃的。",""),
            makeMsg("100001","周浩东",uMap["100001"].avatarUrl,"周","#2F8CEB","question","#1 小满","15:20",920,"五个人野餐带点什么好？",""),
            makeMsg("role_cr","#1 小满",Theme.aiAvatarForRole("role_cr"),"AI","#2F8CEB","ai","","15:20",920,"带十个小饭团、一盒切好的水果和一壶柠檬茶吧。记得带冰袋和垃圾袋。","AI"),
            makeMsg("100002","林知夏",uMap["100002"].avatarUrl,"林","#38A3A5","human","","15:22",922,"好，我再带张野餐垫！","")        ];

        // 2. 私聊 100002（林知夏）
        mMap["dm_100002"] = [
            makeMsg("", "", "", "", "", "time", "", "今天 14:35", 875, "今天 14:35", ""),
            makeMsg("100002", "林知夏", uMap["100002"].avatarUrl, "林", "#38A3A5",
                    "human", "", "14:35", 875,
                    "浩东，周六还是在老地方集合吗？", ""),
            makeMsg("100001", "周浩东", uMap["100001"].avatarUrl, "周", "#2F8CEB",
                    "human", "", "14:36", 876,
                    "对，九点在地铁站南口见。", ""),
            makeMsg("100002", "林知夏", uMap["100002"].avatarUrl, "林", "#38A3A5",
                    "human", "", "14:38", 878,
                    "好，到时候见！", "")
        ];

        // 3. 群聊 200002
        mMap["group_200002"] = [
            makeMsg("", "", "", "", "", "time", "", "今天 14:10", 850, "今天 14:10", ""),
            makeMsg("100002", "林知夏", uMap["100002"].avatarUrl, "林", "#38A3A5",
                    "human", "", "14:10", 850,
                    "今晚想看一部轻松点的电影。", ""),
            makeMsg("100001", "周浩东", uMap["100001"].avatarUrl, "周", "#2F8CEB",
                    "question", "#2 阿影", "14:11", 851,
                    "想看有夏天气息的，有推荐吗？", ""),
            makeMsg("role_examiner", "#2 阿影", Theme.aiAvatarForRole("role_examiner"), "考", "#38A3A5",
                    "ai", "", "14:11", 851,
                    "试试《小森林》吧，夏天的田野和冰镇番茄都很治愈。", "AI 角色")
        ];

        // 4. 私聊 100003（陈默）
        mMap["dm_100003"] = [
            makeMsg("", "", "", "", "", "time", "", "昨天 20:15", 415, "昨天 20:15", ""),
            makeMsg("100003", "陈默", uMap["100003"].avatarUrl, "陈", "#5C7CFA",
                    "human", "", "20:15", 415,
                    "上次骑车拍的照片还有吗？", ""),
            makeMsg("100001", "周浩东", uMap["100001"].avatarUrl, "周", "#2F8CEB",
                    "human", "", "20:16", 416,
                    "有呀，晚上整理好发你。", "")
        ];

        // 未加入群的初始历史（加入后可见）
        mMap["group_200003"] = [
            makeMsg("", "", "", "", "", "time", "", "今天 13:50", 830, "今天 13:50", ""),
            makeMsg("100005", "许嘉言", uMap["100005"].avatarUrl, "许", "#7965C1",
                    "欢迎分享照片！", "", "13:50", 830,
                    "欢迎加入 街头摄影（200003），浅蓝白主题和左右气泡间距已更新。", "")
        ];
        mMap["group_200004"] = [
            makeMsg("", "", "", "", "", "time", "", "今天 11:20", 680, "今天 11:20", ""),
            makeMsg("100006", "陆星河", uMap["100006"].avatarUrl, "陆", "#D97959",
                    "human", "", "11:20", 680,
                    "明天晚上七点，球场见！", "")
        ];

        root.messagesMap = mMap;

        root.sessions = [
            { sessionId: "group_200001", chatType: "group",   targetId: "200001", lastTime: "15:22", unread: 0 },
            { sessionId: "dm_100002",    chatType: "private", targetId: "100002", lastTime: "14:38", unread: 1 },
            { sessionId: "group_200002", chatType: "group",   targetId: "200002", lastTime: "14:11", unread: 0 },
            { sessionId: "dm_100003",    chatType: "private", targetId: "100003", lastTime: "昨天",  unread: 0 }
        ];

        root.activeSessionId = "group_200001";
        syncActiveState();
    }

    function selectSession(sessionId) {
        var next = [];
        for (var i = 0; i < root.sessions.length; ++i) {
            var s = Object.assign({}, root.sessions[i]);
            if (s.sessionId === sessionId)
                s.unread = 0;
            next.push(s);
        }
        root.sessions = next;
        root.activeSessionId = sessionId;
        syncActiveState();
    }

    // 登录模拟验证（个人号码纯数字字符串）
    function loginWithAccount(userIdStr, passwordStr) {
        var uid = String(userIdStr || "").trim();
        var pwd = String(passwordStr || "");
        if (!/^\d+$/.test(uid)) {
            return { ok: false, error: "请输入纯数字个人号码（从 100001 起）" };
        }
        var u = getUserById(uid);
        if (!u) {
            return { ok: false, error: "未找到个人号码 " + uid + "，可点击注册新账号" };
        }
        if (pwd.length < 4 || (u.password && pwd !== u.password)) {
            return { ok: false, error: "密码不正确（演示账号默认密码为 123456）" };
        }

        applyLoggedInUser(u);
        return { ok: true, userId: u.userId };
    }

    // 注册新账号并自动分配 100001 起递增的纯数字个人号码
    function registerAccount(nameStr, passwordStr, avatarUrlStr, bioStr) {
        var n = String(nameStr || "").trim();
        var pwd = String(passwordStr || "");
        if (n.length === 0 || n.length > 24) {
            return { ok: false, error: "昵称长度需为 1–24 个字符" };
        }
        if (pwd.length < 6) {
            return { ok: false, error: "请设置至少 6 位登录密码" };
        }

        var newId = String(root.nextUserSeq);
        root.nextUserSeq += 1;

        var chosenAvatar = String(avatarUrlStr || "").length > 0
                           ? String(avatarUrlStr)
                           : Theme.defaultUserAvatars[0];
        var palette = Theme.rolePalette;
        var col = palette[root.nextUserSeq % palette.length];

        var newUser = {
            userId: newId,
            name: n,
            avatarUrl: chosenAvatar,
            color: col,
            bio: String(bioStr || "").trim().length > 0 ? String(bioStr).trim() : "RelayChat 桌面端用户",
            password: pwd,
            online: true
        };

        var nextUsers = Object.assign({}, root.usersMap);
        nextUsers[newId] = newUser;
        root.usersMap = nextUsers;

        // 默认将新注册用户加入 200001 演示群，方便立即体验群聊与私聊
        var nextGroups = Object.assign({}, root.groupsMap);
        var g1 = Object.assign({}, nextGroups["200001"]);
        if (g1.memberIds.indexOf(newId) < 0) {
            var mList = g1.memberIds.slice();
            mList.push(newId);
            g1.memberIds = mList;
        }
        g1.joined = true;
        nextGroups["200001"] = g1;
        root.groupsMap = nextGroups;

        var mMap = Object.assign({}, root.messagesMap);
        var gMsgs = (mMap["group_200001"] || []).slice();
        gMsgs.push(makeMsg("", "", "", "", "", "system", "", nowTimeText(), nowEpochMinutes(),
                           n + "（" + newId + "）已注册并进入群聊", ""));
        mMap["group_200001"] = gMsgs;
        root.messagesMap = mMap;

        applyLoggedInUser(newUser);
        return { ok: true, userId: newId };
    }

    function applyLoggedInUser(u) {
        root.currentUserId = u.userId;
        root.currentUserName = u.name;
        root.currentUserAvatar = u.avatarUrl;
        root.currentUserBio = u.bio;

        // 重建当前账号所属的会话列表（避免将自己与自己的私聊放进列表）
        var rebuilt = [];
        var gKeys = Object.keys(root.groupsMap).sort();
        for (var i = 0; i < gKeys.length; ++i) {
            var g = root.groupsMap[gKeys[i]];
            if (g.joined || g.memberIds.indexOf(u.userId) >= 0) {
                rebuilt.push({
                    sessionId: "group_" + g.groupId,
                    chatType: "group",
                    targetId: g.groupId,
                    lastTime: nowTimeText(),
                    unread: 0
                });
            }
        }

        // 附带 1–2 个示例私聊会话，便于对比私聊和群聊
        var sampleTargets = ["100002", "100001", "100003"];
        var addedDm = 0;
        for (var j = 0; j < sampleTargets.length && addedDm < 2; ++j) {
            var tid = sampleTargets[j];
            if (tid !== u.userId && root.usersMap[tid]) {
                var dmId = "dm_" + tid;
                if (!root.messagesMap[dmId]) {
                    var targetU = root.usersMap[tid];
                    var nextM = Object.assign({}, root.messagesMap);
                    nextM[dmId] = [
                        makeMsg("", "", "", "", "", "time", "", "今天 " + nowTimeText(), nowEpochMinutes(), "今天 " + nowTimeText(), ""),
                        makeMsg(tid, targetU.name, targetU.avatarUrl, targetU.name.slice(0, 1), targetU.color,
                                "human", "", nowTimeText(), nowEpochMinutes(),
                                "你好，我是 " + targetU.name + "（个人号码 " + tid + "），可直接发私聊消息或键入 @ 调用本地 AI 角色。", "")
                    ];
                    root.messagesMap = nextM;
                }
                rebuilt.push({
                    sessionId: dmId,
                    chatType: "private",
                    targetId: tid,
                    lastTime: nowTimeText(),
                    unread: 0
                });
                addedDm += 1;
            }
        }

        root.sessions = rebuilt;
        root.activeSessionId = rebuilt.length > 0 ? rebuilt[0].sessionId : "";
        root.authenticated = true;
        if (root.backend)
            root.backend.clearError();
        syncActiveState();
    }

    function logout() {
        aiReplyTimer.stop();
        root.localAiBusy = false;
        root.authenticated = false;
    }

    function updateMyProfile(newName, newAvatarUrl, newBio) {
        var n = String(newName || "").trim();
        if (n.length === 0 || n.length > 24)
            return { ok: false, error: "昵称长度需为 1–24 个字符" };

        var av = String(newAvatarUrl || root.currentUserAvatar);
        var bio = String(newBio || "").trim();

        root.currentUserName = n;
        root.currentUserAvatar = av;
        root.currentUserBio = bio;

        var nextUsers = Object.assign({}, root.usersMap);
        var me = Object.assign({}, nextUsers[root.currentUserId]);
        me.name = n;
        me.avatarUrl = av;
        me.bio = bio;
        nextUsers[root.currentUserId] = me;
        root.usersMap = nextUsers;

        syncActiveState();
        return { ok: true };
    }

    // 分类查找 1：按纯数字个人号码查人（100001 起）
    function searchUsersByNumber(queryStr) {
        var q = String(queryStr || "").trim();
        if (q.length === 0)
            return { ok: true, hint: "", items: [] };
        if (!/^\d+$/.test(q))
            return { ok: false, hint: "个人号码为纯数字字符串（例如 100002、100006）", items: [] };
        if (q.indexOf("2") === 0 && q.length >= 6)
            return { ok: false, hint: "200001 起为群号段，请切换至「找群」分类查找", items: [] };

        var items = [];
        var keys = Object.keys(root.usersMap).sort();
        for (var i = 0; i < keys.length; ++i) {
            var u = root.usersMap[keys[i]];
            if (u.userId === q || (q.length >= 3 && u.userId.indexOf(q) === 0))
                items.push(u);
        }
        var hint = items.length === 0 ? ("未找到个人号码为 " + q + " 的用户（可试 100002 ~ 100006）") : "";
        return { ok: true, hint: hint, items: items };
    }

    // 分类查找 2：按纯数字群号查群（200001 起）
    function searchGroupsByNumber(queryStr) {
        var q = String(queryStr || "").trim();
        if (q.length === 0)
            return { ok: true, hint: "", items: [] };
        if (!/^\d+$/.test(q))
            return { ok: false, hint: "群号为纯数字字符串（例如 200001、200003）", items: [] };
        if (q.indexOf("1") === 0 && q.length >= 6)
            return { ok: false, hint: "100001 起为个人号码段，请切换至「找人」分类查找", items: [] };

        var items = [];
        var keys = Object.keys(root.groupsMap).sort();
        for (var i = 0; i < keys.length; ++i) {
            var g = root.groupsMap[keys[i]];
            if (g.groupId === q || (q.length >= 3 && g.groupId.indexOf(q) === 0)) {
                var isJoined = findSessionById("group_" + g.groupId) !== null;
                var copyG = Object.assign({}, g);
                copyG.joined = isJoined;
                copyG.memberCount = g.memberIds.length;
                items.push(copyG);
            }
        }
        var hint = items.length === 0 ? ("未找到群号为 " + q + " 的群聊（可试 200001 ~ 200004）") : "";
        return { ok: true, hint: hint, items: items };
    }

    // 打开或新建 1 对 1 私聊
    function openPrivateChat(targetUserId) {
        var tid = String(targetUserId || "").trim();
        if (tid.length === 0 || tid === root.currentUserId)
            return false;
        var targetUser = getUserById(tid);
        if (!targetUser)
            return false;

        var sid = "dm_" + tid;
        var existing = findSessionById(sid);
        if (existing) {
            selectSession(sid);
            return true;
        }

        if (!root.messagesMap[sid]) {
            var nextM = Object.assign({}, root.messagesMap);
            nextM[sid] = [
                makeMsg("", "", "", "", "", "time", "", "今天 " + nowTimeText(), nowEpochMinutes(),
                        "今天 " + nowTimeText(), ""),
                makeMsg("", "", "", "", "", "system", "", nowTimeText(), nowEpochMinutes(),
                        "已通过个人号码 " + tid + " 开启与 " + targetUser.name + " 的私聊会话", "")
            ];
            root.messagesMap = nextM;
        }

        var nextS = root.sessions.slice();
        nextS.unshift({
            sessionId: sid,
            chatType: "private",
            targetId: tid,
            lastTime: nowTimeText(),
            unread: 0
        });
        root.sessions = nextS;
        root.activeSessionId = sid;
        syncActiveState();
        return true;
    }

    // 按群号加入群聊
    function joinGroupByNumber(groupIdStr) {
        var gid = String(groupIdStr || "").trim();
        var g = getGroupById(gid);
        if (!g)
            return { ok: false, error: "群号不存在" };

        var sid = "group_" + gid;
        var existing = findSessionById(sid);
        if (existing) {
            selectSession(sid);
            return { ok: true, groupId: gid, alreadyJoined: true };
        }

        var nextGroups = Object.assign({}, root.groupsMap);
        var updatedG = Object.assign({}, g);
        var mIds = updatedG.memberIds.slice();
        if (mIds.indexOf(root.currentUserId) < 0)
            mIds.push(root.currentUserId);
        updatedG.memberIds = mIds;
        updatedG.joined = true;
        nextGroups[gid] = updatedG;
        root.groupsMap = nextGroups;

        var nextM = Object.assign({}, root.messagesMap);
        var msgArr = (nextM[sid] || []).slice();
        msgArr.push(makeMsg("", "", "", "", "", "system", "", nowTimeText(), nowEpochMinutes(),
                            "你通过群号 " + gid + " 加入了群聊", ""));
        nextM[sid] = msgArr;
        root.messagesMap = nextM;

        var nextS = root.sessions.slice();
        nextS.unshift({
            sessionId: sid,
            chatType: "group",
            targetId: gid,
            lastTime: nowTimeText(),
            unread: 0
        });
        root.sessions = nextS;
        root.activeSessionId = sid;
        syncActiveState();
        return { ok: true, groupId: gid, alreadyJoined: false };
    }

    // 创建新群聊（自动分配 200001 起递增的纯数字群号）
    function createGroup(groupNameStr, noticeStr, invitedMemberIds) {
        var gName = String(groupNameStr || "").trim();
        if (gName.length === 0 || gName.length > 24)
            return { ok: false, error: "请输入 1–24 个字符的群名称" };

        var gid = String(root.nextGroupSeq);
        root.nextGroupSeq += 1;

        var members = [root.currentUserId];
        var extras = invitedMemberIds || [];
        for (var i = 0; i < extras.length; ++i) {
            var uid = String(extras[i]);
            if (members.indexOf(uid) < 0 && root.usersMap[uid])
                members.push(uid);
        }

        var palette = Theme.rolePalette;
        var newGroup = {
            groupId: gid,
            name: gName,
            notice: String(noticeStr || "").trim().length > 0
                    ? String(noticeStr).trim()
                    : "新建群聊 · 支持群成员讨论与 @AI 角色协作",
            ownerId: root.currentUserId,
            avatarColor: palette[root.nextGroupSeq % palette.length],
            memberIds: members,
            joined: true
        };

        var nextGroups = Object.assign({}, root.groupsMap);
        nextGroups[gid] = newGroup;
        root.groupsMap = nextGroups;

        var sid = "group_" + gid;
        var tNow = nowTimeText();
        var mNow = nowEpochMinutes();
        var nextM = Object.assign({}, root.messagesMap);
        nextM[sid] = [
            makeMsg("", "", "", "", "", "time", "", "今天 " + tNow, mNow, "今天 " + tNow, ""),
            makeMsg("", "", "", "", "", "system", "", tNow, mNow,
                    "群聊「" + gName + "」创建成功，群号 " + gid + "（共 " + members.length + " 名成员）", "")
        ];
        root.messagesMap = nextM;

        var nextS = root.sessions.slice();
        nextS.unshift({
            sessionId: sid,
            chatType: "group",
            targetId: gid,
            lastTime: tNow,
            unread: 0
        });
        root.sessions = nextS;
        root.activeSessionId = sid;
        syncActiveState();
        return { ok: true, groupId: gid };
    }

    // 退出群聊
    function leaveGroup(groupIdStr) {
        var gid = String(groupIdStr || "").trim();
        var sid = "group_" + gid;
        var g = getGroupById(gid);
        if (!g)
            return;

        var nextGroups = Object.assign({}, root.groupsMap);
        var updatedG = Object.assign({}, g);
        updatedG.joined = false;
        var filteredMembers = [];
        for (var i = 0; i < updatedG.memberIds.length; ++i) {
            if (updatedG.memberIds[i] !== root.currentUserId)
                filteredMembers.push(updatedG.memberIds[i]);
        }
        if (filteredMembers.length > 0)
            updatedG.memberIds = filteredMembers;
        nextGroups[gid] = updatedG;
        root.groupsMap = nextGroups;

        var nextS = [];
        for (var j = 0; j < root.sessions.length; ++j) {
            if (root.sessions[j].sessionId !== sid)
                nextS.push(root.sessions[j]);
        }
        root.sessions = nextS;
        if (root.activeSessionId === sid)
            root.activeSessionId = nextS.length > 0 ? nextS[0].sessionId : "";
        syncActiveState();
    }

    function clearActiveMessages() {
        if (!root.activeSession)
            return;
        var nextM = Object.assign({}, root.messagesMap);
        nextM[root.activeSession.sessionId] = [];
        root.messagesMap = nextM;
        syncActiveState();
    }

    function findRoleById(roleId) {
        var list = (root.backend && root.backend.roles) ? root.backend.roles : [];
        for (var i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(roleId))
                return list[i];
        }
        return null;
    }

    // 发送消息到当前私聊或群聊，并保持 @角色 非阻塞异步模拟回复
    function sendMessage(textStr, roleIdStr) {
        if (root.backend && root.backend.connectionState !== "connected")
            return false;
        if (!root.activeSession)
            return false;

        var trimmed = String(textStr || "").trim();
        if (trimmed.length === 0 || trimmed.length > 2000)
            return false;

        var sid = root.activeSession.sessionId;
        var roleObj = String(roleIdStr || "").length > 0 ? findRoleById(roleIdStr) : null;
        var roleName = roleObj ? "#" + (root.backend.roles.findIndex(r=>r.id===roleObj.id)+1) + " " + roleObj.name : "";

        var tNow = nowTimeText();
        var mNow = nowEpochMinutes();

        var curArr = (root.messagesMap[sid] || []).slice();
        var lastEpoch = -999;
        for (var i = curArr.length - 1; i >= 0; --i) {
            if (curArr[i].msgKind !== "system") {
                lastEpoch = curArr[i].epochMinutes;
                break;
            }
        }
        if (curArr.length === 0 || Math.abs(mNow - lastEpoch) >= 5) {
            curArr.push(makeMsg("", "", "", "", "", "time", "", "今天 " + tNow, mNow, "今天 " + tNow, ""));
        }

        curArr.push(makeMsg(
            root.currentUserId,
            root.currentUserName,
            root.currentUserAvatar,
            root.currentUserName.slice(0, 1),
            "#2F8CEB",
            roleName.length > 0 ? "question" : "human",
            roleName,
            tNow,
            mNow,
            trimmed,
            ""
        ));

        var nextM = Object.assign({}, root.messagesMap);
        nextM[sid] = curArr;
        root.messagesMap = nextM;

        // 将最近活跃会话置于顶部
        var reordered = [];
        for (var j = 0; j < root.sessions.length; ++j) {
            var s = Object.assign({}, root.sessions[j]);
            if (s.sessionId === sid) {
                s.lastTime = tNow;
                s.unread = 0;
                reordered.unshift(s);
            } else {
                reordered.push(s);
            }
        }
        root.sessions = reordered;
        syncActiveState();

        if (roleObj) {
            root.localAiBusy = true;
            root.pendingAiRoleName = roleName;
            root.pendingAiRoleId = String(roleObj.id);
            root.pendingAiRoleAvatar = String(roleObj.avatar || "AI");
            root.pendingAiRoleColor = String(roleObj.color || "#2F8CEB");
            root.pendingAiSessionId = sid;
            root.pendingAiPromptText = trimmed;
            aiReplyTimer.restart();
        }
        return true;
    }

    Timer {
        id: aiReplyTimer
        interval: 900
        repeat: false
        onTriggered: {
            root.localAiBusy = false;
            var sid = root.pendingAiSessionId;
            var rName = root.pendingAiRoleName;
            var rId = root.pendingAiRoleId;
            var qText = root.pendingAiPromptText;

            var reply = "";
            reply = "这是离线示例，登录后就能与群里的 AI 对话。"

            var tNow = root.nowTimeText();
            var mNow = root.nowEpochMinutes();
            var nextM = Object.assign({}, root.messagesMap);
            var arr = (nextM[sid] || []).slice();
            arr.push(root.makeMsg(
                rId,
                rName,
                Theme.aiAvatarForRole(rId),
                root.pendingAiRoleAvatar,
                root.pendingAiRoleColor,
                "ai",
                "",
                tNow,
                mNow,
                reply,
                "AI 角色"
            ));
            nextM[sid] = arr;
            root.messagesMap = nextM;

            if (sid !== root.activeSessionId) {
                var nextS = [];
                for (var i = 0; i < root.sessions.length; ++i) {
                    var s = Object.assign({}, root.sessions[i]);
                    if (s.sessionId === sid)
                        s.unread = (s.unread || 0) + 1;
                    nextS.push(s);
                }
                root.sessions = nextS;
            }
            root.syncActiveState();
        }
    }
}


