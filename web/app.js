(() => {
  'use strict';

  const ROLE_STORAGE_KEY = 'relaychat.roles.v1';
  const SESSION_NAME_KEY = 'relaychat.session.name';
  const SESSION_ROOM_KEY = 'relaychat.session.room';

  const MAX_NAME = 24;
  const MAX_ROOM = 24;
  const MAX_MESSAGE = 2000;
  const MAX_ROLE_NAME = 24;
  const MAX_ROLE_PROMPT = 1500;
  const DEFAULT_ROOM = '大厅';
  const JOIN_TIMEOUT_MS = 8000;

  const AVATAR_COLORS = [
    '#0d9488', '#0284c7', '#7c3aed', '#059669',
    '#2563eb', '#c026d3', '#0f766e', '#4f46e5'
  ];

  const DEFAULT_ROLES = [
    {
      id: 'preset-tutor',
      name: '知识导师',
      prompt: '你是一位耐心、严谨的知识导师。请用清晰、有条理的中文回答问题，先给出核心结论，再分点解释，必要时举例说明。'
    },
    {
      id: 'preset-writer',
      name: '创意写手',
      prompt: '你是一位富有想象力的创意写手。请用生动、有画面感的中文回应，帮助用户构思故事、文案或创意点子，并给出具体可用的表达。'
    },
    {
      id: 'preset-coach',
      name: '英语陪练',
      prompt: '你是一位友好的英语陪练。请根据用户的提问，用简洁的中文解释要点，并提供自然的英文表达示例，帮助用户提升英语。'
    }
  ];

  const SVG_NS = 'http://www.w3.org/2000/svg';

  const $ = (id) => document.getElementById(id);

  const els = {
    joinView: $('joinView'),
    joinForm: $('joinForm'),
    joinName: $('joinName'),
    joinRoom: $('joinRoom'),
    joinError: $('joinError'),
    joinBtn: $('joinBtn'),
    joinBtnLabel: $('joinBtnLabel'),

    chatView: $('chatView'),
    drawerBtn: $('drawerBtn'),
    headerRoom: $('headerRoom'),
    aiStatus: $('aiStatus'),
    aiStatusText: $('aiStatusText'),
    meAvatar: $('meAvatar'),
    meName: $('meName'),
    leaveBtn: $('leaveBtn'),

    drawerOverlay: $('drawerOverlay'),
    sidebar: $('sidebar'),
    userCount: $('userCount'),
    userList: $('userList'),
    rolesPanel: $('rolesPanel'),
    addRoleBtn: $('addRoleBtn'),
    roleList: $('roleList'),

    connBanner: $('connBanner'),
    rejoinBtn: $('rejoinBtn'),
    messageList: $('messageList'),
    emptyState: $('emptyState'),
    scrollDownBtn: $('scrollDownBtn'),

    aiPending: $('aiPending'),
    modeChat: $('modeChat'),
    modeAsk: $('modeAsk'),
    askControls: $('askControls'),
    roleSelect: $('roleSelect'),
    manageRolesBtn: $('manageRolesBtn'),
    askDisclosure: $('askDisclosure'),
    askWarning: $('askWarning'),
    composerForm: $('composerForm'),
    messageInput: $('messageInput'),
    charCount: $('charCount'),
    sendBtn: $('sendBtn'),
    sendBtnLabel: $('sendBtnLabel'),

    roleDialog: $('roleDialog'),
    roleForm: $('roleForm'),
    roleDialogTitle: $('roleDialogTitle'),
    roleCloseBtn: $('roleCloseBtn'),
    roleName: $('roleName'),
    roleNameCount: $('roleNameCount'),
    rolePrompt: $('rolePrompt'),
    rolePromptCount: $('rolePromptCount'),
    roleFormError: $('roleFormError'),
    roleCancelBtn: $('roleCancelBtn'),
    roleSaveBtn: $('roleSaveBtn'),

    confirmDialog: $('confirmDialog'),
    confirmRoleName: $('confirmRoleName'),
    confirmCancelBtn: $('confirmCancelBtn'),
    confirmDeleteBtn: $('confirmDeleteBtn'),

    toast: $('toast')
  };

  const state = {
    ws: null,
    joined: false,
    connecting: false,
    joinRejected: false,
    connectErrorShown: false,
    joinTimer: null,
    pendingName: '',
    pendingRoom: '',
    authenticatedOnce: false,

    name: '',
    room: '',
    aiReady: false,
    users: [],

    roles: [],
    selectedRoleId: null,
    editingRoleId: null,
    deleteRoleId: null,

    mode: 'chat',
    pending: new Map()
  };

  let isComposing = false;
  let compositionEndedAt = 0;
  let toastTimer = null;
  let rolesHighlightTimer = null;

  /* ---------- 工具函数 ---------- */

  function charLen(value) {
    return Array.from(String(value)).length;
  }

  function trim(value) {
    return typeof value === 'string' ? value.trim() : '';
  }

  function makeId() {
    try {
      if (window.crypto && typeof window.crypto.randomUUID === 'function') {
        return 'role-' + window.crypto.randomUUID();
      }
    } catch (err) { /* ignore */ }
    return 'role-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 10);
  }

  function avatarColor(name) {
    let hash = 0;
    for (const ch of String(name)) {
      hash = (hash * 31 + ch.codePointAt(0)) | 0;
    }
    return AVATAR_COLORS[Math.abs(hash) % AVATAR_COLORS.length];
  }

  function firstChar(name) {
    const chars = Array.from(trim(name));
    return chars.length ? chars[0].toUpperCase() : '?';
  }

  function setAvatar(node, name) {
    node.textContent = firstChar(name);
    node.style.setProperty('--av', avatarColor(name));
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function createSvgIcon(paths, className) {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '1.8');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    svg.setAttribute('aria-hidden', 'true');
    svg.setAttribute('class', className || 'icon');
    for (const d of paths) {
      const path = document.createElementNS(SVG_NS, 'path');
      path.setAttribute('d', d);
      svg.appendChild(path);
    }
    return svg;
  }

  function toDate(ts) {
    const d = new Date(ts);
    return Number.isNaN(d.getTime()) ? new Date() : d;
  }

  function formatTime(ts) {
    const d = toDate(ts);
    return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0');
  }

  function formatFullTime(ts) {
    const d = toDate(ts);
    try {
      return d.toLocaleString('zh-CN', {
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit'
      });
    } catch (err) {
      return d.toString();
    }
  }

  function showToast(message) {
    if (!message) return;
    els.toast.textContent = message;
    els.toast.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      els.toast.hidden = true;
    }, 4000);
  }

  /* ---------- 本地存储 ---------- */

  function cloneDefaultRoles() {
    return DEFAULT_ROLES.map((role) => ({ id: role.id, name: role.name, prompt: role.prompt }));
  }

  function loadRoles() {
    try {
      const raw = localStorage.getItem(ROLE_STORAGE_KEY);
      if (raw === null) return cloneDefaultRoles();
      const parsed = JSON.parse(raw);
      if (!Array.isArray(parsed)) return cloneDefaultRoles();

      const seenIds = new Set();
      const seenNames = new Set();
      const roles = [];
      for (const item of parsed) {
        if (!item || typeof item !== 'object') continue;
        const name = trim(item.name);
        const prompt = trim(item.prompt);
        if (charLen(name) < 1 || charLen(name) > MAX_ROLE_NAME) continue;
        if (charLen(prompt) < 1 || charLen(prompt) > MAX_ROLE_PROMPT) continue;
        if (seenNames.has(name)) continue;
        let id = typeof item.id === 'string' && item.id ? item.id : makeId();
        if (seenIds.has(id)) id = makeId();
        seenIds.add(id);
        seenNames.add(name);
        roles.push({ id, name, prompt });
      }
      return roles;
    } catch (err) {
      return cloneDefaultRoles();
    }
  }

  function saveRoles() {
    try {
      localStorage.setItem(ROLE_STORAGE_KEY, JSON.stringify(state.roles));
    } catch (err) {
      showToast('本地存储不可用，角色修改仅对当前页面生效');
    }
  }

  function saveSession(name, room) {
    try {
      sessionStorage.setItem(SESSION_NAME_KEY, name);
      sessionStorage.setItem(SESSION_ROOM_KEY, room);
    } catch (err) { /* ignore */ }
  }

  function prefillJoinForm() {
    let name = '';
    let room = DEFAULT_ROOM;
    try {
      const storedName = sessionStorage.getItem(SESSION_NAME_KEY);
      const storedRoom = sessionStorage.getItem(SESSION_ROOM_KEY);
      if (storedName) name = storedName;
      if (storedRoom) room = storedRoom;
    } catch (err) { /* ignore */ }
    els.joinName.value = name;
    els.joinRoom.value = room || DEFAULT_ROOM;
  }

  /* ---------- 视图切换 ---------- */

  function showJoinView() {
    els.chatView.hidden = true;
    els.joinView.hidden = false;
    document.title = 'RelayChat 轻聊';
    setTimeout(() => {
      try {
        els.joinName.focus();
        els.joinName.select();
      } catch (err) { /* ignore */ }
    }, 0);
  }

  function enterChatView() {
    els.joinView.hidden = true;
    els.chatView.hidden = false;
    els.connBanner.hidden = true;
    updateCharCount();
    autoGrowInput();
  }

  /* ---------- 加入房间 ---------- */

  function showJoinError(message) {
    els.joinError.textContent = message;
    els.joinError.hidden = false;
  }

  function hideJoinError() {
    els.joinError.textContent = '';
    els.joinError.hidden = true;
  }

  function setJoinLoading(loading) {
    els.joinBtn.disabled = loading;
    els.joinBtn.classList.toggle('is-loading', loading);
    els.joinBtnLabel.textContent = loading ? '连接中…' : '进入房间';
  }

  function closeSocketSilently() {
    if (state.joinTimer) {
      clearTimeout(state.joinTimer);
      state.joinTimer = null;
    }
    const sock = state.ws;
    state.ws = null;
    state.connecting = false;
    if (sock) {
      try { sock.close(); } catch (err) { /* ignore */ }
    }
  }

  function handleJoinSubmit(event) {
    event.preventDefault();
    if (state.connecting || state.joined) return;

    const name = trim(els.joinName.value);
    const room = trim(els.joinRoom.value);

    if (charLen(name) < 1 || charLen(name) > MAX_NAME) {
      showJoinError('昵称需为 1–24 个字符。');
      els.joinName.focus();
      return;
    }
    if (charLen(room) < 1 || charLen(room) > MAX_ROOM) {
      showJoinError('房间名需为 1–24 个字符。');
      els.joinRoom.focus();
      return;
    }

    hideJoinError();
    connectSocket(name, room);
  }

  function connectSocket(name, room) {
    closeSocketSilently();

    if (typeof window.WebSocket !== 'function') {
      showJoinError('当前浏览器不支持 WebSocket。');
      return;
    }
    if (!location.host) {
      showJoinError('请通过服务端提供的网页地址访问。');
      return;
    }

    const scheme = location.protocol === 'https:' ? 'wss://' : 'ws://';
    let sock;
    try {
      sock = new WebSocket(scheme + location.host + '/ws');
    } catch (err) {
      showJoinError('无法建立连接，请确认服务已启动。');
      return;
    }

    state.ws = sock;
    state.connecting = true;
    state.joined = false;
    state.joinRejected = false;
    state.connectErrorShown = false;
    state.pendingName = name;
    state.pendingRoom = room;

    setJoinLoading(true);

    const timer = setTimeout(() => {
      if (state.ws !== sock || state.joined) return;
      state.joinTimer = null;
      state.joinRejected = true;
      state.connecting = false;
      state.ws = null;
      setJoinLoading(false);
      showJoinError('连接超时，请确认服务已启动后重试。');
      try { sock.close(); } catch (err) { /* ignore */ }
    }, JOIN_TIMEOUT_MS);
    state.joinTimer = timer;

    sock.addEventListener('open', () => {
      if (state.ws !== sock) return;
      try {
        sock.send(JSON.stringify({ type: 'join', room, name }));
      } catch (err) {
        state.joinRejected = true;
        state.connecting = false;
        setJoinLoading(false);
        showJoinError('发送加入请求失败，请重试。');
        closeSocketSilently();
      }
    });

    sock.addEventListener('message', (event) => {
      if (state.ws !== sock) return;
      let data;
      try {
        const raw = typeof event.data === 'string' ? event.data : String(event.data);
        data = JSON.parse(raw);
      } catch (err) {
        return;
      }
      if (!data || typeof data !== 'object' || typeof data.type !== 'string') return;
      handleFrame(data);
    });

    sock.addEventListener('error', () => {
      if (state.ws !== sock) return;
      if (!state.joined && !state.connectErrorShown) {
        state.connectErrorShown = true;
        if (state.connecting) {
          state.joinRejected = true;
          state.connecting = false;
          setJoinLoading(false);
          showJoinError('无法连接到服务器，请确认服务已启动。');
        }
      }
    });

    sock.addEventListener('close', () => {
      if (state.ws !== sock) return;
      if (state.joinTimer) {
        clearTimeout(state.joinTimer);
        state.joinTimer = null;
      }
      state.ws = null;

      if (!state.joined) {
        const wasConnecting = state.connecting;
        state.connecting = false;
        setJoinLoading(false);
        if (wasConnecting && !state.joinRejected && !state.connectErrorShown) {
          showJoinError('连接已关闭，请重试。');
        }
      } else {
        state.joined = false;
        handleConnectionLost();
      }
    });
  }

  /* ---------- 协议帧处理 ---------- */

  function handleFrame(data) {
    switch (data.type) {
      case 'welcome':
        if (!state.joined) handleWelcome(data);
        break;
      case 'users':
        if (state.joined) handleUsers(data);
        break;
      case 'message':
        if (state.joined) appendServerMessage(data);
        break;
      case 'error':
        handleServerError(data);
        break;
      default:
        break;
    }
  }

  function handleWelcome(msg) {
    if (state.joinTimer) {
      clearTimeout(state.joinTimer);
      state.joinTimer = null;
    }

    state.joined = true;
    state.connecting = false;
    state.joinRejected = false;
    state.connectErrorShown = false;

    state.name = trim(typeof msg.name === 'string' ? msg.name : '') || state.pendingName || '';
    state.room = trim(typeof msg.room === 'string' ? msg.room : '') || state.pendingRoom || '';
    state.aiReady = msg.aiReady === true;
    state.users = Array.isArray(msg.users)
      ? msg.users.filter((user) => typeof user === 'string')
      : [];

    state.pending.clear();

    saveSession(state.name, state.room);
    setJoinLoading(false);
    hideJoinError();

    els.headerRoom.textContent = state.room;
    els.headerRoom.title = '当前房间：' + state.room;
    els.meName.textContent = state.name;
    setAvatar(els.meAvatar, state.name);

    renderAiStatus();
    renderUsers();
    renderPending();

    enterChatView();
    setMode('chat');

    resetMessages();
    const history = Array.isArray(msg.history) ? msg.history : [];
    for (const item of history) {
      if (item && typeof item === 'object') {
        hideEmptyState();
        els.messageList.appendChild(buildMessageEl(item));
      }
    }
    scrollToBottom();

    updateComposerAvailability();
    closeDrawer();
    try {
      els.messageInput.focus({ preventScroll: true });
    } catch (err) {
      els.messageInput.focus();
    }
  }

  function handleUsers(msg) {
    state.users = Array.isArray(msg.users)
      ? msg.users.filter((user) => typeof user === 'string')
      : [];
    renderUsers();
  }

  function handleServerError(msg) {
    const message = trim(typeof msg.message === 'string' ? msg.message : '') || '服务器返回了一个错误。';

    if (!state.joined) {
      if (state.joinTimer) {
        clearTimeout(state.joinTimer);
        state.joinTimer = null;
      }
      state.joinRejected = true;
      state.connecting = false;
      setJoinLoading(false);
      showJoinError(message);
      const sock = state.ws;
      state.ws = null;
      if (sock) {
        try { sock.close(); } catch (err) { /* ignore */ }
      }
      return;
    }

    clearPending();
    appendSystemNotice(message);
  }

  function handleConnectionLost() {
    state.joined = false;
    clearPending();
    updateComposerAvailability();
    els.connBanner.hidden = false;
    showToast('与服务器的连接已断开');
  }

  function leaveToJoin() {
    closeSocketSilently();
    state.joined = false;
    state.connecting = false;
    state.joinRejected = false;
    state.connectErrorShown = false;
    state.pending.clear();
    renderPending();
    setJoinLoading(false);
    hideJoinError();
    els.connBanner.hidden = true;
    resetMessages();
    updateComposerAvailability();
    showJoinView();
    prefillJoinForm();
    closeDrawer();
  }

  /* ---------- 在线成员 ---------- */

  function renderUsers() {
    const users = Array.isArray(state.users) ? state.users : [];
    els.userCount.textContent = String(users.length);
    els.userList.textContent = '';

    if (!users.length) {
      els.userList.appendChild(el('li', 'list-empty', '暂无在线成员'));
      return;
    }

    for (const raw of users) {
      const name = typeof raw === 'string' ? raw : String(raw);
      const li = el('li', 'user-item');

      const avatar = el('span', 'avatar avatar-sm');
      avatar.setAttribute('aria-hidden', 'true');
      setAvatar(avatar, name);

      li.appendChild(avatar);
      li.appendChild(el('span', 'user-name', name));

      if (name === state.name) {
        li.appendChild(el('span', 'tag-me', '我'));
      }
      els.userList.appendChild(li);
    }
  }

  /* ---------- 聊天消息 ---------- */

  function resetMessages() {
    els.messageList.querySelectorAll('.msg, .system-notice').forEach((node) => node.remove());
    els.emptyState.hidden = false;
    els.scrollDownBtn.hidden = true;
    els.messageList.scrollTop = 0;
  }

  function hideEmptyState() {
    els.emptyState.hidden = true;
  }

  function buildMessageEl(msg) {
    const kind = msg.kind === 'question' || msg.kind === 'ai' ? msg.kind : 'human';
    const name = trim(typeof msg.name === 'string' ? msg.name : '') || '未知成员';
    const text = typeof msg.text === 'string' ? msg.text : '';
    const role = trim(typeof msg.role === 'string' ? msg.role : '');
    const ts = typeof msg.ts === 'number' && Number.isFinite(msg.ts) ? msg.ts : Date.now();
    const isOwn = name === state.name;

    const article = el('article', 'msg msg-' + kind + (isOwn ? ' msg-own' : ''));

    const avatar = el('div', 'avatar');
    avatar.setAttribute('aria-hidden', 'true');
    if (kind === 'ai') {
      avatar.classList.add('avatar-ai');
      avatar.textContent = firstChar(role || name);
    } else {
      setAvatar(avatar, name);
    }

    const body = el('div', 'msg-body');
    const meta = el('div', 'msg-meta');

    meta.appendChild(el('span', 'msg-name', name));
    if (isOwn) meta.appendChild(el('span', 'msg-you', '我'));

    if (kind === 'question') {
      const badge = el('span', 'msg-badge badge-question', role ? '提问 · ' + role : '提问');
      meta.appendChild(badge);
    } else if (kind === 'ai') {
      meta.appendChild(el('span', 'msg-badge badge-ai', 'AI'));
    }

    const date = toDate(ts);
    const time = el('time', 'msg-time', formatTime(ts));
    time.dateTime = date.toISOString();
    time.title = formatFullTime(ts);
    meta.appendChild(time);

    const bubble = el('div', 'msg-bubble', text);

    body.appendChild(meta);
    body.appendChild(bubble);
    article.appendChild(avatar);
    article.appendChild(body);
    return article;
  }

  function appendServerMessage(msg) {
    if (!msg || typeof msg !== 'object') return;
    const kind = msg.kind === 'question' || msg.kind === 'ai' ? msg.kind : 'human';
    const msgName = trim(typeof msg.name === 'string' ? msg.name : '');
    const isOwn = msgName !== '' && msgName === state.name;

    if (kind === 'ai') {
      const roleKey = trim(typeof msg.role === 'string' ? msg.role : '') || msgName;
      if (roleKey) resolvePending(roleKey);
    }

    const wasNear = isNearBottom();
    hideEmptyState();
    els.messageList.appendChild(buildMessageEl(msg));

    if (isOwn || wasNear) {
      scrollToBottom();
    } else {
      updateScrollButton();
    }
  }

  function appendSystemNotice(text) {
    const message = typeof text === 'string' && text.trim() ? text.trim() : '发生未知错误。';
    const wasNear = isNearBottom();

    hideEmptyState();
    const notice = el('div', 'system-notice');
    notice.setAttribute('role', 'alert');
    const icon = el('span', 'notice-icon', '!');
    icon.setAttribute('aria-hidden', 'true');
    notice.appendChild(icon);
    notice.appendChild(el('span', 'notice-text', message));
    els.messageList.appendChild(notice);

    if (wasNear) {
      scrollToBottom();
    } else {
      updateScrollButton();
    }
  }

  function isNearBottom() {
    const list = els.messageList;
    return list.scrollHeight - list.scrollTop - list.clientHeight <= 90;
  }

  function scrollToBottom() {
    els.messageList.scrollTop = els.messageList.scrollHeight;
    els.scrollDownBtn.hidden = true;
  }

  function updateScrollButton() {
    const list = els.messageList;
    const scrollable = list.scrollHeight - list.clientHeight > 4;
    els.scrollDownBtn.hidden = !scrollable || isNearBottom();
  }

  /* ---------- AI 等待提示 ---------- */

  function addPending(roleName) {
    if (!roleName) return;
    state.pending.set(roleName, (state.pending.get(roleName) || 0) + 1);
    renderPending();
  }

  function resolvePending(roleName) {
    const count = state.pending.get(roleName);
    if (!count) return;
    if (count <= 1) state.pending.delete(roleName);
    else state.pending.set(roleName, count - 1);
    renderPending();
  }

  function clearPending() {
    state.pending.clear();
    renderPending();
  }

  function renderPending() {
    const box = els.aiPending;
    box.textContent = '';

    if (!state.pending.size) {
      box.hidden = true;
      return;
    }

    box.hidden = false;
    const spinner = el('span', 'spinner');
    spinner.setAttribute('aria-hidden', 'true');
    box.appendChild(spinner);

    const parts = [];
    state.pending.forEach((count, role) => {
      parts.push(count > 1 ? 'AI「' + role + '」×' + count : 'AI「' + role + '」');
    });
    box.appendChild(el('span', 'pending-text', parts.join('、') + ' 正在思考，请稍候…'));
  }

  /* ---------- AI 状态 ---------- */

  function renderAiStatus() {
    els.aiStatus.classList.toggle('is-ready', state.aiReady);
    els.aiStatus.classList.toggle('is-off', !state.aiReady);
    els.aiStatusText.textContent = state.aiReady ? 'AI 就绪' : 'AI 未配置';
    els.aiStatus.title = state.aiReady
      ? '服务端 AI 服务可用'
      : '服务端未配置 AI 密钥，无法提问；普通聊天不受影响';
    els.askWarning.hidden = state.aiReady;
    updateComposerForMode();
  }

  /* ---------- AI 角色管理 ---------- */

  function renderRoles() {
    els.roleList.textContent = '';

    if (!state.roles.length) {
      els.roleList.appendChild(el('li', 'list-empty', '还没有角色，点击“+ 新增”创建一个。'));
    } else {
      for (const role of state.roles) {
        const li = el('li', 'role-card');
        const head = el('div', 'role-card-head');
        head.appendChild(el('span', 'role-name', role.name));
        head.title = role.name;

        const actions = el('div', 'role-actions');

        const editBtn = el('button', 'icon-btn icon-btn-xs');
        editBtn.type = 'button';
        editBtn.title = '编辑角色';
        editBtn.setAttribute('aria-label', '编辑角色 ' + role.name);
        editBtn.appendChild(createSvgIcon([
          'M4 20h4L18.5 9.5a2.12 2.12 0 0 0-3-3L5 17v3Z',
          'M13.5 6.5l4 4'
        ], 'icon'));
        editBtn.addEventListener('click', () => openRoleDialog(role));

        const delBtn = el('button', 'icon-btn icon-btn-xs');
        delBtn.type = 'button';
        delBtn.title = '删除角色';
        delBtn.setAttribute('aria-label', '删除角色 ' + role.name);
        delBtn.appendChild(createSvgIcon([
          'M5 7h14',
          'M10 7V5a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v2',
          'M7 7l1 12a1 1 0 0 0 1 1h6a1 1 0 0 0 1-1l1-12',
          'M10 11v6M14 11v6'
        ], 'icon'));
        delBtn.addEventListener('click', () => askDeleteRole(role));

        actions.appendChild(editBtn);
        actions.appendChild(delBtn);
        head.appendChild(actions);

        li.appendChild(head);
        li.appendChild(el('p', 'role-prompt', role.prompt));
        els.roleList.appendChild(li);
      }
    }

    renderRoleSelect();
  }

  function renderRoleSelect() {
    const select = els.roleSelect;
    select.textContent = '';

    if (!state.roles.length) {
      const option = document.createElement('option');
      option.value = '';
      option.textContent = '暂无角色';
      select.appendChild(option);
      select.disabled = true;
      state.selectedRoleId = null;
    } else {
      select.disabled = false;
      if (!state.roles.some((role) => role.id === state.selectedRoleId)) {
        state.selectedRoleId = state.roles[0].id;
      }
      for (const role of state.roles) {
        const option = document.createElement('option');
        option.value = role.id;
        option.textContent = role.name;
        select.appendChild(option);
      }
      select.value = state.selectedRoleId;
    }

    updateComposerForMode();
  }

  function getSelectedRole() {
    return state.roles.find((role) => role.id === state.selectedRoleId) || null;
  }

  function updateRoleCounters() {
    setCounter(els.roleNameCount, charLen(els.roleName.value), MAX_ROLE_NAME);
    setCounter(els.rolePromptCount, charLen(els.rolePrompt.value), MAX_ROLE_PROMPT);
  }

  function setCounter(node, count, max) {
    node.textContent = count + ' / ' + max;
    node.classList.toggle('over', count > max);
  }

  function showRoleFormError(message) {
    els.roleFormError.textContent = message;
    els.roleFormError.hidden = false;
  }

  function openRoleDialog(role) {
    state.editingRoleId = role ? role.id : null;
    els.roleDialogTitle.textContent = role ? '编辑角色' : '新增角色';
    els.roleName.value = role ? role.name : '';
    els.rolePrompt.value = role ? role.prompt : '';
    els.roleFormError.textContent = '';
    els.roleFormError.hidden = true;
    updateRoleCounters();

    if (!els.roleDialog.open) {
      if (typeof els.roleDialog.showModal === 'function') {
        els.roleDialog.showModal();
      } else {
        els.roleDialog.setAttribute('open', '');
      }
    }
    setTimeout(() => {
      try { els.roleName.focus(); } catch (err) { /* ignore */ }
    }, 0);
  }

  function closeRoleDialog() {
    if (els.roleDialog.open) {
      if (typeof els.roleDialog.close === 'function') els.roleDialog.close();
      else els.roleDialog.removeAttribute('open');
    }
  }

  function handleRoleSave(event) {
    event.preventDefault();
    const name = trim(els.roleName.value);
    const prompt = trim(els.rolePrompt.value);

    if (charLen(name) < 1) {
      showRoleFormError('请输入角色名称（1–24 个字符）。');
      els.roleName.focus();
      return;
    }
    if (charLen(name) > MAX_ROLE_NAME) {
      showRoleFormError('角色名称不能超过 24 个字符。');
      els.roleName.focus();
      return;
    }
    if (charLen(prompt) < 1) {
      showRoleFormError('请输入角色指令（1–1500 个字符）。');
      els.rolePrompt.focus();
      return;
    }
    if (charLen(prompt) > MAX_ROLE_PROMPT) {
      showRoleFormError('角色指令不能超过 1500 个字符。');
      els.rolePrompt.focus();
      return;
    }

    const duplicate = state.roles.some((role) => role.name === name && role.id !== state.editingRoleId);
    if (duplicate) {
      showRoleFormError('已存在同名角色，请换一个名称。');
      els.roleName.focus();
      return;
    }

    const wasEditing = Boolean(state.editingRoleId);
    if (wasEditing) {
      const target = state.roles.find((role) => role.id === state.editingRoleId);
      if (!target) {
        showRoleFormError('该角色已不存在，请关闭后重试。');
        return;
      }
      target.name = name;
      target.prompt = prompt;
    } else {
      const newRole = { id: makeId(), name, prompt };
      state.roles.push(newRole);
      state.selectedRoleId = newRole.id;
    }

    saveRoles();
    renderRoles();
    closeRoleDialog();
    showToast(wasEditing ? '角色已更新' : '角色已新增');
  }

  function askDeleteRole(role) {
    state.deleteRoleId = role.id;
    els.confirmRoleName.textContent = role.name;
    if (!els.confirmDialog.open) {
      if (typeof els.confirmDialog.showModal === 'function') {
        els.confirmDialog.showModal();
      } else {
        els.confirmDialog.setAttribute('open', '');
      }
    }
  }

  function closeConfirmDialog() {
    if (els.confirmDialog.open) {
      if (typeof els.confirmDialog.close === 'function') els.confirmDialog.close();
      else els.confirmDialog.removeAttribute('open');
    }
  }

  function confirmDeleteRole() {
    const id = state.deleteRoleId;
    state.deleteRoleId = null;
    closeConfirmDialog();
    if (!id) return;

    const index = state.roles.findIndex((role) => role.id === id);
    if (index < 0) return;

    state.roles.splice(index, 1);
    if (state.selectedRoleId === id) {
      state.selectedRoleId = state.roles.length ? state.roles[0].id : null;
    }
    saveRoles();
    renderRoles();
    showToast('角色已删除');
  }

  /* ---------- 输入与模式 ---------- */

  function setMode(mode) {
    state.mode = mode === 'ask' ? 'ask' : 'chat';
    const isAsk = state.mode === 'ask';

    els.modeChat.classList.toggle('active', !isAsk);
    els.modeAsk.classList.toggle('active', isAsk);
    els.modeChat.setAttribute('aria-selected', String(!isAsk));
    els.modeAsk.setAttribute('aria-selected', String(isAsk));
    els.askControls.hidden = !isAsk;
    els.askDisclosure.hidden = !isAsk;
    els.askWarning.hidden = state.aiReady;

    updateComposerForMode();
  }

  function updateComposerForMode() {
    const isAsk = state.mode === 'ask';
    const role = getSelectedRole();
    let placeholder;

    if (isAsk) {
      if (!state.aiReady) {
        placeholder = '服务端未配置 AI 密钥，暂时无法提问';
      } else if (!role) {
        placeholder = '请先新增并选择一个 AI 角色';
      } else {
        placeholder = '向「' + role.name + '」提问，按 Enter 发送，Shift+Enter 换行';
      }
    } else {
      placeholder = '输入消息，按 Enter 发送，Shift+Enter 换行';
    }

    if (els.messageInput.placeholder !== placeholder) {
      els.messageInput.placeholder = placeholder;
    }
    els.sendBtnLabel.textContent = isAsk ? '提问' : '发送';
    els.sendBtn.setAttribute('aria-label', isAsk ? '发送提问' : '发送消息');
  }

  function updateCharCount() {
    const count = charLen(els.messageInput.value);
    els.charCount.textContent = count + ' / ' + MAX_MESSAGE;
    els.charCount.classList.toggle('over', count > MAX_MESSAGE);
  }

  function autoGrowInput() {
    const input = els.messageInput;
    input.style.height = 'auto';
    const maxHeight = 160;
    const nextHeight = Math.min(input.scrollHeight || 24, maxHeight);
    input.style.height = nextHeight + 'px';
    input.style.overflowY = input.scrollHeight > maxHeight ? 'auto' : 'hidden';
  }

  function updateComposerAvailability() {
    const canSend = state.joined && !!state.ws && state.ws.readyState === WebSocket.OPEN;
    els.messageInput.disabled = !canSend;
    els.sendBtn.disabled = !canSend;
  }

  function sendCurrentMessage() {
    if (!state.joined) return;
    const sock = state.ws;
    if (!sock || sock.readyState !== WebSocket.OPEN) {
      showToast('连接已断开，无法发送消息');
      return;
    }

    const text = trim(els.messageInput.value);
    if (charLen(text) < 1) {
      showToast('请输入消息内容');
      els.messageInput.focus();
      return;
    }
    if (charLen(text) > MAX_MESSAGE) {
      showToast('消息不能超过 2000 个字符');
      els.messageInput.focus();
      return;
    }

    if (state.mode === 'ask') {
      if (!state.aiReady) {
        showToast('服务端未配置 AI 密钥，暂时无法提问，普通聊天不受影响');
        return;
      }
      const role = getSelectedRole();
      if (!role) {
        showToast('请先新增并选择一个 AI 角色');
        openRoleDialog(null);
        return;
      }
      if (charLen(role.name) < 1 || charLen(role.name) > MAX_ROLE_NAME) {
        showToast('角色名称需为 1–24 个字符，请编辑角色');
        return;
      }
      if (charLen(role.prompt) < 1 || charLen(role.prompt) > MAX_ROLE_PROMPT) {
        showToast('角色指令需为 1–1500 个字符，请编辑角色');
        return;
      }
      try {
        sock.send(JSON.stringify({ type: 'ask', text, role: role.name, prompt: role.prompt }));
      } catch (err) {
        showToast('发送失败，请检查连接状态');
        return;
      }
      addPending(role.name);
    } else {
      try {
        sock.send(JSON.stringify({ type: 'say', text }));
      } catch (err) {
        showToast('发送失败，请检查连接状态');
        return;
      }
    }

    els.messageInput.value = '';
    updateCharCount();
    autoGrowInput();
    els.messageInput.focus();
  }

  /* ---------- 抽屉（移动端） ---------- */

  function openDrawer() {
    els.sidebar.classList.add('open');
    els.drawerOverlay.hidden = false;
    els.drawerBtn.setAttribute('aria-expanded', 'true');
  }

  function closeDrawer() {
    els.sidebar.classList.remove('open');
    els.drawerOverlay.hidden = true;
    els.drawerBtn.setAttribute('aria-expanded', 'false');
  }

  function highlightRolesPanel() {
    els.rolesPanel.classList.add('panel-highlight');
    clearTimeout(rolesHighlightTimer);
    rolesHighlightTimer = setTimeout(() => {
      els.rolesPanel.classList.remove('panel-highlight');
    }, 1600);
  }

  /* ---------- 事件绑定 ---------- */

  function bindEvents() {
    els.joinForm.addEventListener('submit', handleJoinSubmit);

    els.drawerBtn.addEventListener('click', () => {
      if (els.sidebar.classList.contains('open')) closeDrawer();
      else openDrawer();
    });
    els.drawerOverlay.addEventListener('click', closeDrawer);

    els.leaveBtn.addEventListener('click', leaveToJoin);
    els.rejoinBtn.addEventListener('click', leaveToJoin);

    els.messageList.addEventListener('scroll', updateScrollButton, { passive: true });
    els.scrollDownBtn.addEventListener('click', scrollToBottom);
    window.addEventListener('resize', updateScrollButton);

    els.modeChat.addEventListener('click', () => setMode('chat'));
    els.modeAsk.addEventListener('click', () => setMode('ask'));
    els.roleSelect.addEventListener('change', () => {
      state.selectedRoleId = els.roleSelect.value || null;
      updateComposerForMode();
    });

    els.manageRolesBtn.addEventListener('click', () => {
      if (window.innerWidth <= 880) openDrawer();
      highlightRolesPanel();
      try {
        const rect = els.rolesPanel.getBoundingClientRect();
        if (rect.top < 0 || rect.bottom > window.innerHeight) {
          els.rolesPanel.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
        }
      } catch (err) { /* ignore */ }
    });

    els.addRoleBtn.addEventListener('click', () => openRoleDialog(null));

    els.roleForm.addEventListener('submit', handleRoleSave);
    els.roleCloseBtn.addEventListener('click', closeRoleDialog);
    els.roleCancelBtn.addEventListener('click', closeRoleDialog);
    els.roleName.addEventListener('input', updateRoleCounters);
    els.rolePrompt.addEventListener('input', updateRoleCounters);
    els.roleDialog.addEventListener('close', () => {
      state.editingRoleId = null;
      els.roleFormError.hidden = true;
    });

    els.confirmCancelBtn.addEventListener('click', () => {
      state.deleteRoleId = null;
      closeConfirmDialog();
    });
    els.confirmDeleteBtn.addEventListener('click', confirmDeleteRole);
    els.confirmDialog.addEventListener('close', () => {
      state.deleteRoleId = null;
    });

    els.composerForm.addEventListener('submit', (event) => {
      event.preventDefault();
      sendCurrentMessage();
    });

    els.messageInput.addEventListener('input', () => {
      updateCharCount();
      autoGrowInput();
    });

    els.messageInput.addEventListener('compositionstart', () => {
      isComposing = true;
    });
    els.messageInput.addEventListener('compositionend', () => {
      isComposing = false;
      compositionEndedAt = Date.now();
    });
    els.messageInput.addEventListener('keydown', (event) => {
      if (event.key !== 'Enter' || event.shiftKey) return;
      if (isComposing || event.isComposing || event.keyCode === 229) return;
      if (Date.now() - compositionEndedAt < 80) return;
      event.preventDefault();
      sendCurrentMessage();
    });

    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && els.sidebar.classList.contains('open')) {
        closeDrawer();
      }
    });
  }

  /* ---------- 初始化 ---------- */

  function init() {
    state.roles = loadRoles();
    state.pending = new Map();

    bindEvents();
    renderRoles();
    prefillJoinForm();
    setMode('chat');
    updateCharCount();
    updateComposerAvailability();
    renderPending();
    updateRoleCounters();

    setTimeout(() => {
      try { els.joinName.focus(); } catch (err) { /* ignore */ }
    }, 0);
  }

  init();
})();
