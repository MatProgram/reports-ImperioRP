/* ============================================================================
   DIRECTRICES NUI (ver ../DESIGN_GUIDELINES.md):
   - Sanitizar SIEMPRE textos de usuario/BD con escapeHtml() antes de innerHTML.
   - Usar DocumentFragment en listas, debounce() en buscadores y withButtonLoading() en acciones.
   - Registrar filas interactivas con makeKeyboardClickable() para soporte de teclado.
   ============================================================================ */
const resourceName = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'reports-system';

const DAYS_LIST = [
    { value: 'lunes', label: 'Lunes' },
    { value: 'martes', label: 'Martes' },
    { value: 'miercoles', label: 'Miércoles' },
    { value: 'jueves', label: 'Jueves' },
    { value: 'viernes', label: 'Viernes' },
    { value: 'sabado', label: 'Sábado' },
    { value: 'domingo', label: 'Domingo' }
];

const state = {
    isOpen: false,
    player: null,
    config: null,
    onlineStaff: [],
    activeTab: 'soporte',
    reports: [],
    selectedReportId: null,
    selectedDetail: null,
    selectedCreateType: 'ayuda',
    selectedTargetId: null,
    fourthMode: null, // null | 'actions' | 'invite'
    actionTarget: null,
    onlinePlayersCache: [],
    historial: [],
    historialOffset: 0,
    historialHasMore: false,
    historialMode: 'lista',
    scheduleDay: 'domingo',
    schedEnabled: false,
    schedResetAfter: false,
    resetIncludeStats: false
};

// ============================================================================
// UTILIDADES DE SEGURIDAD Y FORMATO
// ============================================================================

function escapeHtml(str) {
    if (str === null || str === undefined) return '';
    return String(str)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function formatDuration(seconds) {
    const s = Math.max(0, Number(seconds) || 0);
    if (s < 60) return `${s}s`;
    const mins = Math.floor(s / 60);
    const remSec = s % 60;
    if (mins < 60) return `${mins}m ${remSec}s`;
    const hrs = Math.floor(mins / 60);
    const remMin = mins % 60;
    return `${hrs}h ${remMin}m`;
}

function formatShortTime(datetimeStr) {
    if (!datetimeStr) return '--:--';
    const match = String(datetimeStr).match(/(\d{2}:\d{2})/);
    return match ? match[1] : datetimeStr;
}

function formatHistDate(datetimeStr) {
    if (!datetimeStr) return '-';
    const m = String(datetimeStr).match(/^(\d{4})-(\d{2})-(\d{2})\s+(\d{2}:\d{2})/);
    if (!m) return datetimeStr;
    return `${m[3]}.${m[2]}.${m[1]} ${m[4]}`;
}

function getLogHeaderTitle(tipoEvento, descripcion) {
    if (tipoEvento === 'mensaje' && descripcion) {
        const d = String(descripcion);
        if (!d.includes('envió un mensaje')) {
            return 'Acción Staff';
        }
    }
    const map = {
        crear: 'Crear Reporte',
        mensaje: 'Agregar Mensaje',
        asignar: 'Asignar Reporte',
        etiqueta: 'Agregar Etiqueta',
        resolver: 'Establecer en resolver',
        cerrar: 'Cerrar Reporte'
    };
    return map[tipoEvento] || tipoEvento;
}

async function nuiFetch(endpoint, body = {}) {
    if (typeof window.invokeNative === 'undefined') {
        return mockPreviewResponse(endpoint, body);
    }
    try {
        const res = await fetch(`https://${resourceName}/${endpoint}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(body)
        });
        return await res.json();
    } catch (err) {
        return { ok: false, data: 'Error de comunicación NUI.' };
    }
}

function showToast(message, type = 'inform') {
    const container = document.getElementById('toastContainer');
    const el = document.createElement('div');
    el.className = `toast ${type}`;
    el.textContent = message;
    container.appendChild(el);
    setTimeout(() => el.remove(), 3200);
}

function setSwitchState(id, checked) {
    const el = document.getElementById(id);
    if (el) el.setAttribute('aria-checked', checked ? 'true' : 'false');
}

function getSwitchState(id) {
    const el = document.getElementById(id);
    return el ? el.getAttribute('aria-checked') === 'true' : false;
}

function makeKeyboardClickable(el, onActivate, roleName = 'button') {
    el.setAttribute('tabindex', '0');
    el.setAttribute('role', roleName);
    el.addEventListener('click', onActivate);
    el.addEventListener('keydown', (e) => {
        if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault();
            onActivate(e);
        }
    });
}

async function withButtonLoading(btn, fn) {
    if (!btn || btn.disabled) return;
    btn.disabled = true;
    try {
        await fn();
    } finally {
        btn.disabled = false;
    }
}

function debounce(fn, delay = 220) {
    let timer = null;
    return (...args) => {
        clearTimeout(timer);
        timer = setTimeout(() => fn(...args), delay);
    };
}

// ============================================================================
// APERTURA, CIERRE Y NAVEGACIÓN
// ============================================================================

let closeTimer = null;
function openOverlayAnimated() {
    clearTimeout(closeTimer);
    const app = document.getElementById('app');
    app.classList.remove('hidden', 'is-closing');
    requestAnimationFrame(() => app.classList.add('is-open'));
}

function hideOverlayAnimated() {
    const app = document.getElementById('app');
    app.classList.remove('is-open');
    app.classList.add('is-closing');
    clearTimeout(closeTimer);
    closeTimer = setTimeout(() => {
        if (!state.isOpen) {
            app.classList.add('hidden');
            app.classList.remove('is-closing');
        }
    }, 190);
}

function closeUI() {
    if (!state.isOpen) return;
    state.isOpen = false;
    document.querySelectorAll('.custom-select-menu').forEach((m) => m.classList.add('hidden'));
    hideOverlayAnimated();
    nuiFetch('closeUI');
}

function renderStatusHtml(report) {
    if (report.estado === 'atendiendo') {
        return `<span class="status-attending">Un Staff Lo esta Atendiendo..</span>`;
    }
    if (report.estado === 'abierto') {
        return `<span class="status-open">Abierto</span>`;
    }
    return `<span class="status-closed">${escapeHtml(String(report.estado || '').toUpperCase())}</span>`;
}

function renderTagPopoverMenu() {
    const tagMenu = document.getElementById('tagPopoverMenu');
    const etiquetas = state.config?.etiquetas || [];
    tagMenu.innerHTML = '';

    if (!etiquetas.length) {
        const emptyEl = document.createElement('div');
        emptyEl.className = 'custom-select-item';
        emptyEl.textContent = 'Sin etiquetas';
        tagMenu.appendChild(emptyEl);
    } else {
        etiquetas.forEach((tag) => {
            const item = document.createElement('div');
            item.className = 'custom-select-item tag-item-row';

            const lbl = document.createElement('span');
            lbl.className = 'tag-item-label';
            lbl.textContent = tag;

            const delBtn = document.createElement('button');
            delBtn.type = 'button';
            delBtn.className = 'tag-del-btn';
            delBtn.title = 'Eliminar etiqueta';
            delBtn.textContent = '×';
            delBtn.addEventListener('click', async (e) => {
                e.stopPropagation();
                const res = await nuiFetch('deleteTag', { etiqueta: tag });
                if (res.ok && Array.isArray(res.data)) {
                    state.config.etiquetas = res.data;
                    renderTagPopoverMenu();
                    showToast(`Etiqueta "${tag}" eliminada.`, 'success');
                } else {
                    showToast(res.data || 'No se pudo eliminar la etiqueta.', 'error');
                }
            });

            item.appendChild(lbl);
            item.appendChild(delBtn);

            makeKeyboardClickable(item, async () => {
                tagMenu.classList.add('hidden');
                document.getElementById('btnToggleTagPopover').setAttribute('aria-expanded', 'false');
                if (!state.selectedReportId) return;
                const res = await nuiFetch('addTag', { reportId: state.selectedReportId, etiqueta: tag });
                showToast(res.data || 'Etiqueta actualizada', res.ok ? 'success' : 'error');
            }, 'option');
            tagMenu.appendChild(item);
        });
    }

    const createRow = document.createElement('div');
    createRow.className = 'tag-create-row';
    createRow.addEventListener('click', (e) => e.stopPropagation());

    const input = document.createElement('input');
    input.type = 'text';
    input.className = 'ui-input';
    input.placeholder = 'Nueva etiqueta...';
    input.maxLength = 40;
    input.autocomplete = 'off';

    const addBtn = document.createElement('button');
    addBtn.type = 'button';
    addBtn.className = 'ui-btn ui-btn-solid';
    addBtn.textContent = '+';
    addBtn.title = 'Crear etiqueta';

    const submitNewTag = async () => {
        const nombre = input.value.trim();
        if (nombre.length < 2) {
            showToast('Escribí al menos 2 caracteres.', 'warning');
            return;
        }
        const res = await nuiFetch('createTag', { etiqueta: nombre });
        if (res.ok && Array.isArray(res.data)) {
            state.config.etiquetas = res.data;
            renderTagPopoverMenu();
            showToast(`Etiqueta "${nombre}" creada.`, 'success');
        } else {
            showToast(res.data || 'No se pudo crear la etiqueta.', 'error');
        }
    };

    addBtn.addEventListener('click', submitNewTag);
    input.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') {
            e.preventDefault();
            submitNewTag();
        }
    });

    createRow.appendChild(input);
    createRow.appendChild(addBtn);
    tagMenu.appendChild(createRow);
}

function setupUIForPlayer() {
    const isStaff = Boolean(state.player && state.player.isStaff);
    const isHighStaff = Boolean(state.player && state.player.isHighStaff);
    const staffMode = Boolean(state.player && state.player.staffMode);
    const showStaffTabs = isStaff && staffMode;

    document.getElementById('tabHistorialBtn').classList.toggle('hidden', !showStaffTabs);
    document.getElementById('tabEstadisticasBtn').classList.toggle('hidden', !showStaffTabs);
    document.getElementById('tabAdminBtn').classList.toggle('hidden', !(isHighStaff && staffMode));
    document.getElementById('tabSettingsBtn').classList.toggle('hidden', !isStaff);
    document.getElementById('settingsScheduleCard').classList.toggle('hidden', !isHighStaff);
    document.getElementById('settingsResetCard').classList.toggle('hidden', !Boolean(state.player && state.player.canReset));
    document.getElementById('supportMainView').classList.toggle('player-centered', !showStaffTabs);

    // Poblar custom dropdown de etiquetas
    renderTagPopoverMenu();

    // Poblar custom dropdown de días en Settings
    const dayMenu = document.getElementById('schedDayMenu');
    dayMenu.innerHTML = '';
    DAYS_LIST.forEach((d) => {
        const item = document.createElement('div');
        item.className = 'custom-select-item';
        item.textContent = d.label;
        makeKeyboardClickable(item, () => {
            state.scheduleDay = d.value;
            document.getElementById('schedDayLabel').textContent = d.label;
            dayMenu.classList.add('hidden');
            document.getElementById('schedDayTrigger').setAttribute('aria-expanded', 'false');
        }, 'option');
        dayMenu.appendChild(item);
    });

    updateModToggleUI();
    renderOnlineStaff();
    showSupportListView();
    switchTab('soporte');
}

function switchTab(tabName) {
    state.activeTab = tabName;
    document.querySelectorAll('.tab-btn').forEach((btn) => {
        const isActive = btn.dataset.tab === tabName;
        btn.classList.toggle('active', isActive);
        btn.setAttribute('aria-selected', isActive ? 'true' : 'false');
    });
    document.querySelectorAll('section[id^="tab-"]').forEach((sec) => {
        sec.classList.toggle('hidden', sec.id !== `tab-${tabName}`);
    });

    if (tabName === 'soporte') {
        loadReports();
    } else if (tabName === 'historial') {
        loadHistorial(true);
    } else if (tabName === 'estadisticas') {
        loadStats();
    } else if (tabName === 'administracion') {
        renderOnlineStaff();
        updateModToggleUI();
    }
}

// ============================================================================
// CREAR REPORTE UNIFICADO (SIN MODAL DESPLEGABLE)
// ============================================================================

const QUICK_DEFAULT_TITLES = new Set([
    'Duda o ayuda',
    'Bug o bloqueado',
    'Antirol de un jugador',
    'Cheater / hacks',
    'Pérdida de objetos',
    'Vehículo',
    'Otro'
]);

function selectCreateType(typeBtn) {
    document.querySelectorAll('.type-btn').forEach((b) => b.classList.remove('active'));
    typeBtn.classList.add('active');

    const type = typeBtn.dataset.type || 'ayuda';
    const needsId = typeBtn.dataset.needsId || '0';
    state.selectedCreateType = type;
    state.selectedNeedsId = needsId;

    const titleInput = document.getElementById('quickReportTitle');
    const currentTitle = titleInput.value.trim();
    if (!currentTitle || QUICK_DEFAULT_TITLES.has(currentTitle)) {
        titleInput.value = typeBtn.dataset.defaultTitle || '';
    }

    const picker = document.getElementById('inlineTargetPicker');
    const idInput = document.getElementById('quickTargetIdInput');
    if (needsId === '0') {
        picker.classList.add('hidden');
        idInput.value = '';
    } else {
        picker.classList.remove('hidden');
        idInput.placeholder = needsId === '1'
            ? 'ID del jugador reportado (obligatorio)'
            : 'ID del jugador (opcional)';
    }
}

// ============================================================================
// SOPORTE: TABLA Y DETALLE
// ============================================================================

function showSupportListView() {
    state.selectedReportId = null;
    state.selectedDetail = null;
    state.fourthMode = null;
    document.getElementById('supportMainView').classList.remove('hidden');
    document.getElementById('supportDetailView').classList.add('hidden');
}

function showSupportDetailView() {
    document.getElementById('supportMainView').classList.add('hidden');
    document.getElementById('supportDetailView').classList.remove('hidden');
}

async function loadReports() {
    const search = document.getElementById('supportSearchInput').value || '';
    const res = await nuiFetch('getReports', { search });
    if (!res.ok) {
        showToast(res.data || 'Error al cargar reportes', 'error');
        return;
    }
    state.reports = res.data || [];
    updateSupportTabBadge();
    renderSupportTable();
    renderMiniTickets();

    // Si es jugador (o staff con Staff Mode OFF) y tiene un ticket activo, abrirlo directo
    const isStaffActive = Boolean(state.player?.isStaff && state.player?.staffMode);
    if (!isStaffActive && state.reports.length > 0 && !state.selectedReportId) {
        openReportDetail(state.reports[0].id);
    }
}

function updateSupportTabBadge() {
    const btn = document.getElementById('tabSoporteBtn');
    if (!btn) return;
    const isStaffActive = Boolean(state.player?.isStaff && state.player?.staffMode);
    const pendingCount = state.reports.filter((r) => r.estado === 'abierto').length;
    btn.textContent = (isStaffActive && pendingCount > 0) ? `SOPORTE (${pendingCount})` : 'SOPORTE';
}

function renderSupportTable() {
    const body = document.getElementById('supportTableBody');
    body.innerHTML = '';

    if (!state.reports.length) {
        body.innerHTML = '<div class="table-row support-cols"><span class="cell-ellipsis" style="grid-column:1/-1;color:#9ca3af;">No hay reportes activos.</span></div>';
        return;
    }

    const frag = document.createDocumentFragment();
    state.reports.forEach((r) => {
        const idTag = r.autor_online_id ? `[ID ${Number(r.autor_online_id)}]` : '[Off]';
        const row = document.createElement('div');
        row.className = 'table-row support-cols';
        row.innerHTML = `
            <span class="cell-ellipsis">#${Number(r.id)} - ${escapeHtml(r.titulo)}</span>
            <span class="cell-ellipsis">${escapeHtml(idTag)} ${escapeHtml(r.autor_name)}</span>
            <span class="cell-ellipsis">${r.etiqueta ? escapeHtml(r.etiqueta) : '-'}</span>
            <span class="cell-ellipsis">${renderStatusHtml(r)}</span>
        `;
        makeKeyboardClickable(row, () => openReportDetail(r.id));
        frag.appendChild(row);
    });
    body.appendChild(frag);
}

function renderMiniTickets() {
    const list = document.getElementById('miniTicketsList');
    list.innerHTML = '';
    const frag = document.createDocumentFragment();
    state.reports.forEach((r) => {
        const idTag = r.autor_online_id ? `[${Number(r.autor_online_id)}] ` : '';
        const row = document.createElement('div');
        row.className = `mini-ticket-row ${Number(state.selectedReportId) === Number(r.id) ? 'selected' : ''}`;
        row.innerHTML = `
            <span>#${Number(r.id)}</span>
            <span class="cell-ellipsis">${escapeHtml(idTag + r.autor_name)}</span>
            <span class="cell-ellipsis">${renderStatusHtml(r)}</span>
        `;
        makeKeyboardClickable(row, () => openReportDetail(r.id));
        frag.appendChild(row);
    });
    list.appendChild(frag);
}

async function openReportDetail(reportId) {
    state.selectedReportId = reportId;
    showSupportDetailView();
    renderMiniTickets();

    const res = await nuiFetch('getReportDetail', { reportId });
    if (!res.ok) {
        showToast(res.data || 'No se pudo cargar el detalle', 'error');
        return;
    }

    state.selectedDetail = res.data;

    // Si es staff en Staff Mode y el ticket está abierto, lo toma automáticamente para mostrar la raya en el chat
    const isStaffActive = Boolean(state.player?.isStaff && state.player?.staffMode);
    if (isStaffActive && state.selectedDetail?.report?.estado === 'abierto') {
        await nuiFetch('assignReport', { reportId });
        const refreshed = await nuiFetch('getReportDetail', { reportId });
        if (refreshed.ok) state.selectedDetail = refreshed.data;
    }

    renderDetailView();
}

function renderDetailView() {
    const detail = state.selectedDetail;
    if (!detail) return;
    const r = detail.report;
    const isStaff = Boolean(state.player?.isStaff && state.player?.staffMode);
    const isAuthor = Boolean(state.player && state.player.identifier === r.autor_identifier);
    const isClosed = r.estado === 'cerrado' || r.estado === 'resuelto';

    document.getElementById('tagPopoverWrap').classList.toggle('hidden', !isStaff);
    document.getElementById('btnToggleInvitePanel').classList.toggle('hidden', !isStaff);
    document.getElementById('btnAssignTicket').classList.toggle('hidden', !isStaff || r.estado !== 'abierto');
    // Cualquier staff O el propio autor puede cerrar el ticket
    document.getElementById('btnCloseTicket').classList.toggle('hidden', isClosed || (!isStaff && !isAuthor));
    // Ocultar lista lateral de otros tickets y botón "Atrás" si no está en modo staff
    const miniCol = document.querySelector('.mini-tickets-col');
    if (miniCol) miniCol.classList.toggle('hidden', !isStaff);
    document.getElementById('btnBackToList').classList.toggle('hidden', !isStaff);

    renderDetailChat(detail.messages || []);
    state.currentDetailLogs = detail.logs || [];
    renderAlternatingTimelineInEl(document.getElementById('detailTimelineContainer'), state.currentDetailLogs);

    // Título (editable por staff)
    const titleEl = document.getElementById('detailInfoTitle');
    titleEl.textContent = r.titulo || 'Ticket';
    titleEl.classList.toggle('editable', isStaff);
    document.getElementById('renameControls').classList.add('hidden');
    document.getElementById('renameTitleInput').value = r.titulo || '';

    document.getElementById('sideCreatedTime').textContent = formatShortTime(r.fecha_creacion);

    const authorBtn = document.getElementById('sideAuthorBtn');
    const authorIdLabel = r.autor_online_id ? `[ID ${r.autor_online_id}] ` : '[Off] ';
    authorBtn.textContent = `${authorIdLabel}${r.autor_name}`;
    authorBtn.onclick = () => {
        if (!isStaff) return;
        openActionsFourthCol(r.autor_name, r.autor_online_id);
    };

    const reportedSec = document.getElementById('sideReportedSection');
    const reportedBtn = document.getElementById('sideReportedBtn');
    if (r.tipo === 'incumplimiento' && r.reportado_name) {
        reportedSec.classList.remove('hidden');
        const repIdLabel = r.reportado_online_id ? `[ID ${r.reportado_online_id}] ` : '[Off] ';
        reportedBtn.textContent = `${repIdLabel}${r.reportado_name}`;
        reportedBtn.onclick = () => {
            if (!isStaff) return;
            openActionsFourthCol(r.reportado_name, r.reportado_online_id);
        };
    } else {
        reportedSec.classList.add('hidden');
    }

    const adminsEl = document.getElementById('sideAdminsList');
    adminsEl.innerHTML = '';
    if (r.admin_asignado_name) {
        const admBtn = document.createElement('button');
        admBtn.className = 'info-player-btn';
        admBtn.textContent = r.admin_online_id ? `[ID ${r.admin_online_id}] ${r.admin_asignado_name}` : r.admin_asignado_name;
        admBtn.addEventListener('click', () => {
            if (isStaff) openActionsFourthCol(r.admin_asignado_name, r.admin_online_id);
        });
        adminsEl.appendChild(admBtn);
    } else {
        adminsEl.innerHTML = '<div style="color:#9ca3af;font-weight:400;">Sin asignar</div>';
    }

    const invitedEl = document.getElementById('sideInvitedList');
    invitedEl.innerHTML = '';
    (detail.invitados || []).forEach((inv) => {
        const btn = document.createElement('button');
        btn.className = 'info-player-btn';
        btn.textContent = inv.source ? `[ID ${inv.source}] ${inv.name}` : inv.name;
        btn.addEventListener('click', () => {
            if (isStaff) openActionsFourthCol(inv.name, inv.source);
        });
        invitedEl.appendChild(btn);
    });

    if (!isStaff) setFourthColumnMode(null);
}

function renderDetailChat(messages) {
    const box = document.getElementById('detailChatMessages');
    box.innerHTML = '';
    box.dataset.lastSenderKey = '';
    if (!messages.length) {
        box.innerHTML = '<div class="empty-chat-text">Ningún mensaje</div>';
        return;
    }
    messages.forEach((m) => appendChatBubble(box, m, false));
    box.scrollTop = box.scrollHeight;
}

const ALLOWED_IMAGE_HOSTS = new Set([
    'cdn.discordapp.com',
    'media.discordapp.net',
    'i.imgur.com',
    'imgur.com',
    'i.ibb.co',
    'gyazo.com',
    'i.gyazo.com',
    'kappa.lol',
    'files.catbox.moe',
    'r2.fivemanage.com',
    'fivemanage.com'
]);

function isValidChatImage(val) {
    if (typeof val !== 'string') return false;
    const trimmed = val.trim();
    if (/^data:image\/[a-z0-9.+-]+;base64,[A-Za-z0-9+/=]+$/i.test(trimmed)) return true;
    if (/^https?:\/\/\S+$/i.test(trimmed)) {
        try {
            const url = new URL(trimmed);
            return ALLOWED_IMAGE_HOSTS.has(url.hostname.toLowerCase());
        } catch {
            return false;
        }
    }
    return false;
}

function appendChatBubble(box, m, scroll = true) {
    const empty = box.querySelector('.empty-chat-text');
    if (empty) empty.remove();

    const rawText = String(m.mensaje || '');
    if (rawText.startsWith('__SYSTEM_ATTEND__:')) {
        box.dataset.lastSenderKey = '';
        const divEl = document.createElement('div');
        divEl.className = 'chat-system-divider';
        divEl.textContent = rawText.replace('__SYSTEM_ATTEND__:', '');
        box.appendChild(divEl);
        if (scroll) box.scrollTop = box.scrollHeight;
        return;
    }

    const myId = state.player?.identifier;
    const isMine = myId && m.autor_identifier
        ? m.autor_identifier === myId
        : Number(m.es_staff) === (state.player?.isStaff ? 1 : 0);

    const senderKey = String(m.autor_identifier || m.autor_name || (isMine ? 'me' : 'other'));
    const isGroupStart = box.dataset.lastSenderKey !== senderKey;
    box.dataset.lastSenderKey = senderKey;

    const rawImg = isValidChatImage(m.imagen_url) ? m.imagen_url.trim() : null;
    const block = document.createElement('div');
    block.className = `msg-block ${isMine ? 'msg-mine' : 'msg-other'} ${isGroupStart ? 'msg-group-start' : ''}`;

    const senderHeaderHtml = (!isMine && isGroupStart)
        ? `<div class="msg-sender-name">${escapeHtml(m.autor_name)}</div>`
        : '';

    const textHtml = rawText ? `<span class="msg-bubble-body">${escapeHtml(rawText)}</span>` : '';
    const imgHtml = rawImg ? `<img src="${escapeHtml(rawImg)}" alt="Imagen adjunta" class="chat-img-thumb" loading="lazy" />` : '';

    block.innerHTML = `
        ${senderHeaderHtml}
        <div class="msg-hover-actions">
            <span class="msg-top-action" data-reply="${escapeHtml(m.autor_name)}">RESPONDER</span>
            <span class="msg-top-action" data-hide="1">ESCONDER</span>
        </div>
        <div class="msg-bubble-dark">
            ${textHtml}${imgHtml}<span class="msg-time">${escapeHtml(formatShortTime(m.fecha))}</span>
        </div>
    `;

    const thumb = block.querySelector('.chat-img-thumb');
    if (thumb) {
        thumb.addEventListener('click', () => openImageLightbox(rawImg));
    }

    block.querySelector('[data-reply]').addEventListener('click', () => {
        const input = document.getElementById('detailChatInput');
        input.value = `@${m.autor_name} `;
        input.focus();
    });

    block.querySelector('[data-hide]').addEventListener('click', () => {
        const bubble = block.querySelector('.msg-bubble-dark');
        bubble.classList.toggle('hidden');
        let placeholder = block.querySelector('.msg-hidden-placeholder');
        if (bubble.classList.contains('hidden')) {
            if (!placeholder) {
                placeholder = document.createElement('div');
                placeholder.className = 'msg-hidden-placeholder';
                placeholder.textContent = 'Mensaje oculto (clic para mostrar)';
                placeholder.style.cursor = 'pointer';
                placeholder.addEventListener('click', () => {
                    bubble.classList.remove('hidden');
                    placeholder.remove();
                });
                block.appendChild(placeholder);
            }
        } else if (placeholder) {
            placeholder.remove();
        }
    });

    box.appendChild(block);
    if (scroll) box.scrollTop = box.scrollHeight;
}

function renderAlternatingTimelineInEl(el, logs) {
    el.innerHTML = '';
    if (!logs || !logs.length) {
        el.innerHTML = '<div class="empty-chat-text" style="text-align:center;">Sin eventos registrados.</div>';
        return;
    }

    const track = document.createElement('div');
    track.className = 'timeline-track';
    logs.forEach((l, idx) => {
        const row = document.createElement('div');
        row.className = 'tl-row';
        const cardOnLeft = idx % 2 === 0;
        const cardHtml = `
            <div class="tl-card">
                <div class="tl-card-head">${escapeHtml(getLogHeaderTitle(l.tipo_evento, l.descripcion))}</div>
                <div class="tl-card-body">${escapeHtml(l.descripcion)}</div>
            </div>
        `;
        const dateHtml = `<div class="tl-date-pill ${cardOnLeft ? 'tl-right-align' : 'tl-left-align'}">${escapeHtml(l.fecha || '')}</div>`;
        row.innerHTML = cardOnLeft
            ? `${cardHtml}<div class="tl-dot"></div>${dateHtml}`
            : `${dateHtml}<div class="tl-dot"></div>${cardHtml}`;
        track.appendChild(row);
    });
    el.appendChild(track);
}

// ============================================================================
// 4TA COLUMNA: ACCIONES DEL JUGADOR / INVITAR
// ============================================================================

function setFourthColumnMode(mode) {
    state.fourthMode = mode;
    const col = document.getElementById('fourthColumn');
    const actionsPanel = document.getElementById('fourthActionsMode');
    const invitePanel = document.getElementById('fourthInviteMode');

    if (!mode) {
        col.classList.add('hidden');
        actionsPanel.classList.add('hidden');
        invitePanel.classList.add('hidden');
        return;
    }

    col.classList.remove('hidden');
    actionsPanel.classList.toggle('hidden', mode !== 'actions');
    invitePanel.classList.toggle('hidden', mode !== 'invite');
}

function openActionsFourthCol(playerName, onlineId) {
    state.actionTarget = { name: playerName, id: onlineId };
    document.getElementById('actionTargetName').textContent = playerName || 'Jugador';
    document.getElementById('actionTargetId').textContent = onlineId ? `ID ${onlineId}` : 'Offline';
    setFourthColumnMode('actions');
}

async function openInviteFourthCol() {
    if (state.fourthMode === 'invite') {
        setFourthColumnMode(null);
        return;
    }
    setFourthColumnMode('invite');
    const res = await nuiFetch('getOnlinePlayers', { onlyNearby: false });
    state.onlinePlayersCache = (res.ok && Array.isArray(res.data)) ? res.data : [];
    renderInvitePlayersList();
}

function renderInvitePlayersList() {
    const q = (document.getElementById('inviteSearchInput').value || '').toLowerCase();
    const list = document.getElementById('invitePlayersList');
    list.innerHTML = '';

    const filtered = state.onlinePlayersCache.filter((p) => {
        return p.name.toLowerCase().includes(q) || String(p.id).includes(q);
    });

    if (!filtered.length) {
        list.innerHTML = '<div class="empty-chat-text" style="font-size:11px;">Sin jugadores</div>';
        return;
    }

    filtered.forEach((p) => {
        const row = document.createElement('div');
        row.className = 'invite-player-row';
        row.textContent = `[ID ${p.id}] ${p.name}`;
        row.addEventListener('click', async () => {
            if (!state.selectedReportId) return;
            const res = await nuiFetch('inviteJugador', { reportId: state.selectedReportId, targetId: p.id });
            showToast(res.data || 'Jugador invitado', res.ok ? 'success' : 'error');
            if (res.ok) openReportDetail(state.selectedReportId);
        });
        list.appendChild(row);
    });
}

// ============================================================================
// HISTORIAL, ESTADISTICAS, ADMINISTRACION & SETTINGS
// ============================================================================

async function loadHistorial(reset = false) {
    if (reset) {
        state.historial = [];
        state.historialOffset = 0;
    }
    const search = document.getElementById('historialSearchInput').value || '';
    const res = await nuiFetch('getHistorial', { offset: state.historialOffset, search });
    if (!res.ok) {
        showToast(res.data || 'Error al cargar historial', 'error');
        return;
    }
    const items = res.data.items || [];
    state.historial = state.historial.concat(items);
    state.historialOffset += items.length;
    state.historialHasMore = Boolean(res.data.hasMore);
    renderHistorial();
}

function renderHistorial() {
    const body = document.getElementById('historialTableBody');
    body.innerHTML = '';

    if (!state.historial.length) {
        body.innerHTML = '<div class="table-row historial-cols"><span style="grid-column:1/-1;color:#9ca3af;">No hay registros en el historial.</span></div>';
    } else {
        state.historial.forEach((item) => {
            const row = document.createElement('div');
            row.className = 'table-row historial-cols';
            row.innerHTML = `
                <span class="cell-ellipsis">${escapeHtml(item.autor_name)}</span>
                <span class="cell-ellipsis">#${Number(item.id)} - ${escapeHtml(item.titulo)}</span>
                <span class="cell-ellipsis">${item.etiqueta ? escapeHtml(item.etiqueta) : '-'}</span>
                <span class="cell-ellipsis">${escapeHtml(item.admin_asignado_name || '-')}</span>
                <span class="cell-ellipsis">${escapeHtml(formatHistDate(item.fecha_cierre || item.fecha_creacion))}</span>
            `;

            const expand = document.createElement('div');
            expand.className = 'hist-inline-expand hidden';
            const loadExpandContent = async () => {
                expand.innerHTML = '<div class="empty-chat-text" style="text-align:center;">Cargando...</div>';
                const detailRes = await nuiFetch('getReportDetail', { reportId: item.id });
                if (!detailRes.ok) {
                    expand.innerHTML = '<div class="empty-chat-text" style="text-align:center;">Error al cargar detalle.</div>';
                    return;
                }
                if (state.historialMode === 'chat') {
                    const msgs = detailRes.data.messages || [];
                    if (!msgs.length) {
                        expand.innerHTML = '<div class="empty-chat-text" style="text-align:center;">Sin mensajes.</div>';
                    } else {
                        const chatWrap = document.createElement('div');
                        chatWrap.className = 'hist-chat-wrap';
                        msgs.forEach((m) => appendChatBubble(chatWrap, m, false));
                        expand.innerHTML = '';
                        expand.appendChild(chatWrap);
                    }
                } else {
                    const tlBox = document.createElement('div');
                    expand.innerHTML = '';
                    expand.appendChild(tlBox);
                    renderAlternatingTimelineInEl(tlBox, detailRes.data.logs || []);
                }
            };
            expand._reload = loadExpandContent;

            row.addEventListener('click', async () => {
                if (!expand.classList.contains('hidden')) {
                    expand.classList.add('hidden');
                    return;
                }
                expand.classList.remove('hidden');
                await loadExpandContent();
            });

            body.appendChild(row);
            body.appendChild(expand);
        });
    }

    document.getElementById('btnLoadMoreHistorial').classList.toggle('hidden', !state.historialHasMore);
}

async function loadStats() {
    const res = await nuiFetch('getStats');
    if (!res.ok) {
        showToast(res.data || 'Error al cargar estadísticas', 'error');
        return;
    }
    state.lastStatsData = res.data;
    const { global, admins } = res.data;
    const allCards = [renderStatCardHtml(global, true)].concat((admins || []).map((a) => renderStatCardHtml(a, false)));
    document.getElementById('statsCardsGrid').innerHTML = allCards.join('');
    renderStatsRanking();
    renderStatsEstrellas();
}

function switchStatsMode(mode) {
    state.statsMode = mode;
    document.getElementById('statsModeResumen').classList.toggle('active', mode === 'resumen');
    document.getElementById('statsModeRanking').classList.toggle('active', mode === 'ranking');
    document.getElementById('statsModeEstrellas').classList.toggle('active', mode === 'estrellas');

    document.getElementById('statsCardsGrid').classList.toggle('hidden', mode !== 'resumen');
    document.getElementById('statsRankingView').classList.toggle('hidden', mode !== 'ranking');
    document.getElementById('statsEstrellasView').classList.toggle('hidden', mode !== 'estrellas');
}

function renderStatsRanking() {
    const data = state.lastStatsData;
    if (!data) return;
    const g = data.global || {};
    const metricsEl = document.getElementById('statsRankingMetrics');
    metricsEl.innerHTML = `
        <div class="stats-metric-box"><div class="stat-item-label">Resueltos</div><div class="stat-item-val" style="color:#4ade80;">${Number(g.reportes_resueltos || 0)}</div></div>
        <div class="stats-metric-box"><div class="stat-item-label">Cerrados</div><div class="stat-item-val" style="color:#f87171;">${Number(g.reportes_cerrados || 0)}</div></div>
        <div class="stats-metric-box"><div class="stat-item-label">Sin resolver / Inacabados</div><div class="stat-item-val">${Number(g.reportes_inacabados || 0)}</div></div>
        <div class="stats-metric-box"><div class="stat-item-label">Más corto</div><div class="stat-item-val">${formatDuration(g.tiempo_mas_corto_segundos || 0)}</div></div>
        <div class="stats-metric-box"><div class="stat-item-label">Promedio</div><div class="stat-item-val">${formatDuration(g.tiempo_promedio_segundos || 0)}</div></div>
        <div class="stats-metric-box"><div class="stat-item-label">Más largo</div><div class="stat-item-val">${formatDuration(g.tiempo_mas_largo_segundos || 0)}</div></div>
    `;

    const sortBy = document.getElementById('statsRankingSort').value || 'cerrados';
    const admins = (data.admins || []).map((a) => ({
        name: a.name || 'Staff',
        resueltos: Number(a.reportes_resueltos || 0),
        cerrados: Number(a.reportes_cerrados || 0),
        inacabados: Number(a.reportes_inacabados || 0),
        atendidos: Number(a.reportes_resueltos || 0) + Number(a.reportes_cerrados || 0) + Number(a.reportes_inacabados || 0)
    }));

    admins.sort((a, b) => {
        if (sortBy === 'resueltos') return (b.resueltos - a.resueltos) || (b.atendidos - a.atendidos);
        if (sortBy === 'atendidos') return (b.atendidos - a.atendidos) || (b.cerrados - a.cerrados);
        return ((b.cerrados + b.resueltos) - (a.cerrados + a.resueltos)) || (b.atendidos - a.atendidos);
    });

    const body = document.getElementById('statsRankingBody');
    if (!admins.length) {
        body.innerHTML = '<div class="empty-chat-text" style="text-align:center;padding:24px;">Sin estadísticas registradas todavía.</div>';
        return;
    }

    body.innerHTML = admins.map((a, idx) => `
        <div class="table-row stats-ranking-cols">
            <span style="color:#9ca3af;font-weight:700;">${String(idx + 1).padStart(2, '0')}</span>
            <span class="cell-ellipsis" style="font-weight:600;">${escapeHtml(a.name)}</span>
            <span>${a.atendidos}</span>
            <span style="color:#4ade80;font-weight:600;">${a.resueltos}</span>
            <span style="color:#f87171;font-weight:600;">${a.cerrados}</span>
            <span>${a.inacabados}</span>
        </div>
    `).join('');
}

function renderStatsEstrellas() {
    const stars = state.lastStatsData?.stars || { totalStars: 0, staffAwarded: 0, list: [] };
    document.getElementById('starsTotalCount').textContent = String(Number(stars.totalStars || 0));
    document.getElementById('starsStaffCount').textContent = String(Number(stars.staffAwarded || 0));

    const listEl = document.getElementById('statsStarsList');
    if (!stars.list || !stars.list.length) {
        listEl.innerHTML = '<div class="empty-chat-text" style="text-align:center;padding:24px;">Aún no hay ganadores semanales.</div>';
        return;
    }

    listEl.innerHTML = stars.list.map((s) => `
        <div class="star-staff-row">
            <div class="star-staff-top">
                <span class="star-staff-name">${escapeHtml(s.name)}</span>
                <span class="star-staff-badge">★ ${Number(s.stars || 0)}</span>
            </div>
            <div class="star-staff-dates">
                ${(s.dates || []).map((d) => `<span class="star-date-chip">Semana ${escapeHtml(d)}</span>`).join('')}
            </div>
        </div>
    `).join('');
}

document.getElementById('statsModeResumen').addEventListener('click', () => switchStatsMode('resumen'));
document.getElementById('statsModeRanking').addEventListener('click', () => switchStatsMode('ranking'));
document.getElementById('statsModeEstrellas').addEventListener('click', () => switchStatsMode('estrellas'));
document.getElementById('statsRankingSort').addEventListener('change', renderStatsRanking);

function renderStatCardHtml(s, isGlobal) {
    return `
        <div class="stat-card ${isGlobal ? 'global' : ''}">
            <div class="stat-card-subtitle">Nombre</div>
            <div class="stat-card-name">${escapeHtml(s.name)}</div>
            <div class="stat-card-columns">
                <div class="stat-col">
                    <div><div class="stat-item-label">Reporte resueltos</div><div class="stat-item-val">${Number(s.reportes_resueltos)}</div></div>
                    <div><div class="stat-item-label">Reportes inacabados</div><div class="stat-item-val">${Number(s.reportes_inacabados)}</div></div>
                    <div><div class="stat-item-label">Reportes Cerrados</div><div class="stat-item-val">${Number(s.reportes_cerrados)}</div></div>
                </div>
                <div class="stat-col">
                    <div><div class="stat-item-label">Tiempo de reporte más corto</div><div class="stat-item-val">${formatDuration(s.tiempo_mas_corto_segundos)}</div></div>
                    <div><div class="stat-item-label">Tiempo promedio de reporte</div><div class="stat-item-val">${formatDuration(s.tiempo_promedio_segundos)}</div></div>
                    <div><div class="stat-item-label">Tiempo de reporte más largo</div><div class="stat-item-val">${formatDuration(s.tiempo_mas_largo_segundos)}</div></div>
                </div>
            </div>
        </div>
    `;
}

function updateModToggleUI() {
    const active = Boolean(state.player && state.player.staffMode);
    document.getElementById('btnModOn').classList.toggle('active-on', active);
    document.getElementById('btnModOff').classList.toggle('active-off', !active);
    setSwitchState('swStaffMode', active);
}

function applyScheduleConfigToUI(cfg) {
    if (!cfg) return;
    const dayObj = DAYS_LIST.find((d) => d.value === cfg.dia) || DAYS_LIST[6];
    state.scheduleDay = dayObj.value;
    document.getElementById('schedDayLabel').textContent = dayObj.label;

    const [hh = '23', mm = '59'] = String(cfg.hora || '23:59').split(':');
    document.getElementById('rngSchedHour').value = Number(hh);
    document.getElementById('rngSchedMin').value = Number(mm);
    document.getElementById('schedHourVal').textContent = String(hh).padStart(2, '0');
    document.getElementById('schedMinVal').textContent = String(mm).padStart(2, '0');

    state.schedEnabled = Boolean(cfg.habilitado);
    state.schedResetAfter = Boolean(cfg.reiniciarDespues);
    setSwitchState('swSchedEnabled', state.schedEnabled);
    setSwitchState('swSchedResetAfter', state.schedResetAfter);

    const canReset = Boolean(state.player && state.player.canReset);
    const webhookRow = document.getElementById('settingsWebhookRow');
    if (webhookRow) {
        webhookRow.classList.toggle('hidden', !canReset);
        if (canReset) {
            document.getElementById('inpScheduleWebhook').value = cfg.webhook || '';
        }
    }
}

function renderOnlineStaff() {
    const list = document.getElementById('onlineStaffList');
    if (!list) return;
    list.innerHTML = '';
    if (!state.onlineStaff.length) {
        list.innerHTML = '<div class="empty-chat-text">Sin staff online</div>';
        return;
    }
    state.onlineStaff.forEach((s) => {
        const el = document.createElement('div');
        el.innerHTML = `<span style="color:${escapeHtml(s.color || '#ffffff')}">[${escapeHtml(s.label)}]</span> ${escapeHtml(s.name)} <span style="color:#9aa1b2;font-size:11px;">(ID ${Number(s.source)})</span>`;
        list.appendChild(el);
    });
}

function renderInternalStaffChatHistory(messages) {
    const box = document.getElementById('internalStaffChatMessages');
    if (!box) return;
    box.innerHTML = '';
    if (!messages || !messages.length) {
        box.innerHTML = '<div class="empty-chat-text">Ningún mensaje</div>';
        return;
    }
    messages.forEach((m) => appendInternalStaffMessage(m));
}

function appendInternalStaffMessage(m) {
    const box = document.getElementById('internalStaffChatMessages');
    const empty = box.querySelector('.empty-chat-text');
    if (empty) empty.remove();

    const item = document.createElement('div');
    item.className = 'msg-bubble-dark';
    item.innerHTML = `
        <div style="font-size:11px;font-weight:700;color:${escapeHtml(m.rankColor || '#38bdf8')};margin-bottom:2px;">
            [${escapeHtml(m.rankLabel || 'STAFF')}] ${escapeHtml(m.autor_name)}
        </div>
        <div>${escapeHtml(m.mensaje)}</div>
        <div class="msg-time">${escapeHtml(m.fecha || '')}</div>
    `;
    box.appendChild(item);
    box.scrollTop = box.scrollHeight;
}

// ============================================================================
// LISTENERS DOM Y NUI
// ============================================================================

document.getElementById('closeBtn').addEventListener('click', closeUI);
document.getElementById('peekBtn').addEventListener('click', (e) => {
    const isPeek = document.getElementById('mainWindow').classList.toggle('peek-mode');
    e.currentTarget.setAttribute('aria-pressed', isPeek ? 'true' : 'false');
});

document.querySelectorAll('.tab-btn').forEach((btn) => {
    btn.addEventListener('click', () => switchTab(btn.dataset.tab));
});

document.getElementById('btnBackToList').addEventListener('click', showSupportListView);

document.querySelectorAll('.subtab-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
        const sub = btn.dataset.subtab;
        document.querySelectorAll('.subtab-btn').forEach((b) => {
            const isActive = b === btn;
            b.classList.toggle('active', isActive);
            b.setAttribute('aria-selected', isActive ? 'true' : 'false');
        });
        document.getElementById('subtab-chat').classList.toggle('hidden', sub !== 'chat');
        document.getElementById('subtab-linea').classList.toggle('hidden', sub !== 'linea');
    });
});

// Dropdowns custom
document.getElementById('btnToggleTagPopover').addEventListener('click', (e) => {
    e.stopPropagation();
    const isHidden = document.getElementById('tagPopoverMenu').classList.toggle('hidden');
    e.currentTarget.setAttribute('aria-expanded', isHidden ? 'false' : 'true');
});

document.getElementById('schedDayTrigger').addEventListener('click', (e) => {
    e.stopPropagation();
    const isHidden = document.getElementById('schedDayMenu').classList.toggle('hidden');
    e.currentTarget.setAttribute('aria-expanded', isHidden ? 'false' : 'true');
});

document.addEventListener('click', (e) => {
    if (!e.target.closest('.custom-select') && !e.target.closest('.tag-popover-wrap')) {
        document.querySelectorAll('.custom-select-menu').forEach((m) => m.classList.add('hidden'));
        document.querySelectorAll('[aria-expanded="true"]').forEach((t) => t.setAttribute('aria-expanded', 'false'));
    }
});

// Botones de tipo unificados (sin modal desplegable)
document.querySelectorAll('.type-btn').forEach((btn) => {
    btn.addEventListener('click', () => selectCreateType(btn));
});

document.getElementById('btnQuickCreate').addEventListener('click', (e) => withButtonLoading(e.currentTarget, async () => {
    const input = document.getElementById('quickReportTitle');
    const idInput = document.getElementById('quickTargetIdInput');
    const titulo = input.value.trim();
    if (titulo.length < 3) {
        showToast('Escribe un título de al menos 3 caracteres.', 'error');
        return;
    }

    const needsId = state.selectedNeedsId || '0';
    const rawTargetId = Number(idInput.value);
    if (needsId === '1' && (!rawTargetId || rawTargetId < 1)) {
        showToast('Ingresá el ID del jugador a reportar.', 'error');
        return;
    }

    const hasTargetId = rawTargetId >= 1;
    const res = await nuiFetch('createReport', {
        tipo: (state.selectedCreateType === 'incumplimiento' || hasTargetId) ? 'incumplimiento' : 'ayuda',
        titulo,
        targetId: hasTargetId ? rawTargetId : null
    });

    if (!res.ok) {
        showToast(res.data || 'No se pudo crear el reporte.', 'error');
        return;
    }

    input.value = '';
    idInput.value = '';
    showToast(`Reporte #${res.data.id} creado.`, 'success');
    await loadReports();
    openReportDetail(res.data.id);
}));

// Renombrar título del ticket (solo staff)
document.getElementById('detailInfoTitle').addEventListener('click', () => {
    if (!(state.player?.isStaff && state.player?.staffMode)) return;
    document.getElementById('renameControls').classList.toggle('hidden');
    document.getElementById('renameTitleInput').focus();
});

async function submitRename() {
    if (!state.selectedReportId) return;
    const titulo = document.getElementById('renameTitleInput').value.trim();
    if (titulo.length < 3) {
        showToast('Mínimo 3 caracteres para el título.', 'error');
        return;
    }
    const res = await nuiFetch('renameReport', { reportId: state.selectedReportId, titulo });
    showToast(res.data || 'Título actualizado', res.ok ? 'success' : 'error');
    if (res.ok) document.getElementById('renameControls').classList.add('hidden');
}

document.getElementById('btnSaveRename').addEventListener('click', submitRename);
document.getElementById('renameTitleInput').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
        e.preventDefault();
        submitRename();
    }
});

function openImageLightbox(url) {
    if (!url) return;
    document.getElementById('lightboxImg').src = url;
    document.getElementById('imageLightbox').classList.remove('hidden');
}

function closeImageLightbox() {
    document.getElementById('imageLightbox').classList.add('hidden');
    document.getElementById('lightboxImg').src = '';
}

document.getElementById('closeLightboxBtn').addEventListener('click', closeImageLightbox);
document.getElementById('imageLightbox').addEventListener('click', (e) => {
    if (e.target.id === 'imageLightbox') closeImageLightbox();
});

let pendingAttachedImageDataUrl = null;

function setAttachedChatImage(urlOrData, labelText) {
    const clean = String(urlOrData || '').trim();
    const wrap = document.getElementById('chatImagePreviewWrap');
    const img = document.getElementById('chatImagePreviewImg');
    const lbl = document.getElementById('chatImagePreviewLabel');
    const urlInput = document.getElementById('detailChatImageUrl');

    if (!clean) {
        pendingAttachedImageDataUrl = null;
        img.src = '';
        wrap.classList.add('hidden');
        return;
    }

    if (clean.startsWith('data:image/')) {
        pendingAttachedImageDataUrl = clean;
        urlInput.value = '';
    } else {
        pendingAttachedImageDataUrl = null;
        urlInput.value = clean;
    }

    img.src = clean;
    lbl.textContent = labelText || 'Imagen adjunta lista para enviar';
    wrap.classList.remove('hidden');
    document.getElementById('chatImageInputRow').classList.remove('hidden');
}

function clearAttachedChatImage() {
    pendingAttachedImageDataUrl = null;
    document.getElementById('detailChatImageUrl').value = '';
    document.getElementById('chatImageFileInput').value = '';
    document.getElementById('chatImagePreviewImg').src = '';
    document.getElementById('chatImagePreviewWrap').classList.add('hidden');
    document.getElementById('chatImageInputRow').classList.add('hidden');
}

function compressImageBlobToDataUrl(blob, maxDim = 1280) {
    return new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onerror = () => reject(new Error('No se pudo leer la imagen.'));
        reader.onload = () => {
            const img = new Image();
            img.onerror = () => reject(new Error('Archivo de imagen inválido.'));
            img.onload = () => {
                let w = img.naturalWidth || img.width;
                let h = img.naturalHeight || img.height;
                if (w > maxDim || h > maxDim) {
                    const ratio = Math.min(maxDim / w, maxDim / h);
                    w = Math.round(w * ratio);
                    h = Math.round(h * ratio);
                }
                const canvas = document.createElement('canvas');
                canvas.width = w;
                canvas.height = h;
                const ctx = canvas.getContext('2d');
                ctx.drawImage(img, 0, 0, w, h);
                let out = canvas.toDataURL('image/webp', 0.78);
                if (!out.startsWith('data:image/webp') || out.length > 420000) {
                    out = canvas.toDataURL('image/jpeg', 0.75);
                }
                resolve(out);
            };
            img.src = reader.result;
        };
        reader.readAsDataURL(blob);
    });
}

document.getElementById('btnToggleChatImage').addEventListener('click', () => {
    const row = document.getElementById('chatImageInputRow');
    const isHidden = row.classList.toggle('hidden');
    if (!isHidden) document.getElementById('detailChatImageUrl').focus();
});

document.getElementById('btnTakeScreenshot').addEventListener('click', async () => {
    const res = await nuiFetch('takeScreenshot', {});
    if (res.ok && res.data) {
        setAttachedChatImage(res.data, 'Captura de pantalla lista para enviar');
        showToast('Captura lista. Presioná Enviar.', 'success');
    } else {
        showToast(res.data || 'No se pudo capturar pantalla.', 'warning');
    }
});

document.getElementById('btnPickImageFile').addEventListener('click', () => {
    document.getElementById('chatImageFileInput').click();
});

document.getElementById('chatImageFileInput').addEventListener('change', async (e) => {
    const file = e.target.files && e.target.files[0];
    if (!file) return;
    try {
        const dataUrl = await compressImageBlobToDataUrl(file);
        if (dataUrl.length > 450000) {
            showToast('La imagen es demasiado pesada incluso comprimida.', 'error');
            return;
        }
        setAttachedChatImage(dataUrl, `Archivo: ${file.name}`);
    } catch (err) {
        showToast(err.message || 'No se pudo cargar la imagen.', 'error');
    }
});

document.getElementById('detailChatImageUrl').addEventListener('input', (e) => {
    const val = e.target.value.trim();
    if (/^https?:\/\/\S+$/i.test(val)) {
        pendingAttachedImageDataUrl = null;
        document.getElementById('chatImagePreviewImg').src = val;
        document.getElementById('chatImagePreviewLabel').textContent = 'URL de imagen';
        document.getElementById('chatImagePreviewWrap').classList.remove('hidden');
    } else if (!pendingAttachedImageDataUrl) {
        document.getElementById('chatImagePreviewWrap').classList.add('hidden');
    }
});

document.getElementById('detailChatInput').addEventListener('paste', async (e) => {
    const items = e.clipboardData && e.clipboardData.items;
    if (!items) return;
    for (const item of items) {
        if (item.type && item.type.startsWith('image/')) {
            e.preventDefault();
            const blob = item.getAsFile();
            if (!blob) return;
            try {
                const dataUrl = await compressImageBlobToDataUrl(blob);
                setAttachedChatImage(dataUrl, 'Captura pegada desde portapapeles');
                showToast('Imagen pegada. Presioná Enviar.', 'success');
            } catch (err) {
                showToast('No se pudo procesar la imagen pegada.', 'error');
            }
            return;
        }
    }
});

document.getElementById('btnClearChatImage').addEventListener('click', clearAttachedChatImage);

document.getElementById('detailChatForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!state.selectedReportId) return;
    const input = document.getElementById('detailChatInput');
    const imgInput = document.getElementById('detailChatImageUrl');
    const mensaje = input.value.trim();
    const imagenUrl = pendingAttachedImageDataUrl || imgInput.value.trim();
    if (!mensaje && !imagenUrl) return;

    if (imagenUrl && !isValidChatImage(imagenUrl)) {
        showToast('La imagen debe ser una URL http(s):// válida o un archivo/captura adjunta.', 'error');
        return;
    }

    const res = await nuiFetch('sendMessage', {
        reportId: state.selectedReportId,
        mensaje,
        imagenUrl: imagenUrl || null
    });
    if (!res.ok) {
        showToast(res.data || 'No se pudo enviar el mensaje.', 'error');
        return;
    }
    input.value = '';
    clearAttachedChatImage();
});

document.getElementById('btnAssignTicket').addEventListener('click', (e) => withButtonLoading(e.currentTarget, async () => {
    if (!state.selectedReportId) return;
    const res = await nuiFetch('assignReport', { reportId: state.selectedReportId });
    showToast(res.data || 'Ticket asignado', res.ok ? 'success' : 'error');
}));

document.getElementById('btnCloseTicket').addEventListener('click', (e) => withButtonLoading(e.currentTarget, async () => {
    if (!state.selectedReportId) return;
    const res = await nuiFetch('closeReport', { reportId: state.selectedReportId });
    showToast(res.data || 'Ticket cerrado', res.ok ? 'success' : 'error');
    if (res.ok) showSupportListView();
}));

document.getElementById('btnToggleInvitePanel').addEventListener('click', openInviteFourthCol);
document.getElementById('inviteSearchInput').addEventListener('input', debounce(renderInvitePlayersList, 150));

function openBarridasModal(defaultId) {
    document.getElementById('barridasTargetId').value = defaultId ? String(defaultId) : '';
    document.getElementById('barridasCantidad').value = '10';
    document.getElementById('barridasMotivo').value = '';
    document.getElementById('barridasModal').classList.remove('hidden');
    document.getElementById('barridasMotivo').focus();
}

function closeBarridasModal() {
    document.getElementById('barridasModal').classList.add('hidden');
}

document.getElementById('closeBarridasModalBtn').addEventListener('click', closeBarridasModal);
document.getElementById('cancelBarridasBtn').addEventListener('click', closeBarridasModal);
document.getElementById('barridasModal').addEventListener('click', (e) => {
    if (e.target.id === 'barridasModal') closeBarridasModal();
});

document.getElementById('barridasForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    const targetId = Number(document.getElementById('barridasTargetId').value);
    const cantidad = Number(document.getElementById('barridasCantidad').value);
    const motivo = document.getElementById('barridasMotivo').value.trim();

    if (!targetId || targetId < 1) {
        showToast('Ingresá una ID de jugador válida.', 'error');
        return;
    }
    if (!cantidad || cantidad < 1) {
        showToast('Ingresá una cantidad de barridas válida.', 'error');
        return;
    }
    if (motivo.length < 2) {
        showToast('Ingresá un motivo válido.', 'error');
        return;
    }

    const res = await nuiFetch('playerAction', {
        action: 'mandarBarridas',
        targetId,
        cantidad,
        motivo,
        reportId: state.selectedReportId
    });
    if (res && res.ok) {
        closeBarridasModal();
    } else if (res && res.data) {
        showToast(res.data, 'error');
    }
});

document.querySelectorAll('.btn-action-dark').forEach((btn) => {
    btn.addEventListener('click', async () => {
        if (btn.dataset.action === 'mandarBarridas') {
            openBarridasModal(state.actionTarget?.id || '');
            return;
        }
        if (!state.actionTarget || !state.actionTarget.id) {
            showToast('El jugador objetivo está desconectado.', 'error');
            return;
        }
        const res = await nuiFetch('playerAction', {
            action: btn.dataset.action,
            targetId: Number(state.actionTarget.id),
            reportId: state.selectedReportId
        });
        if (res && res.ok && res.extra) {
            if (btn.dataset.action === 'congelar' && typeof res.extra.frozen === 'boolean') {
                btn.classList.toggle('active-toggle', res.extra.frozen);
            } else if (btn.dataset.action === 'spectear' && typeof res.extra.spectating === 'boolean') {
                btn.classList.toggle('active-toggle', res.extra.spectating);
            } else if (btn.dataset.action === 'chatVoz' && typeof res.extra.voiceActive === 'boolean') {
                btn.classList.toggle('active-toggle', res.extra.voiceActive);
            }
        }
    });
});

document.querySelectorAll('.btn-admin-dark').forEach((btn) => {
    btn.addEventListener('click', async () => {
        await nuiFetch('playerAction', {
            action: btn.dataset.action,
            reportId: state.selectedReportId
        });
    });
});

document.getElementById('supportSearchInput').addEventListener('input', debounce(loadReports, 220));
document.getElementById('historialSearchInput').addEventListener('input', debounce(() => loadHistorial(true), 240));
document.getElementById('btnLoadMoreHistorial').addEventListener('click', () => loadHistorial(false));

function reloadExpandedHistorialRows() {
    document.querySelectorAll('.hist-inline-expand:not(.hidden)').forEach((el) => {
        if (typeof el._reload === 'function') el._reload();
    });
}

document.getElementById('histModeLista').addEventListener('click', () => {
    state.historialMode = 'lista';
    document.getElementById('histModeLista').classList.add('active');
    document.getElementById('histModeChat').classList.remove('active');
    reloadExpandedHistorialRows();
});

document.getElementById('histModeChat').addEventListener('click', () => {
    state.historialMode = 'chat';
    document.getElementById('histModeChat').classList.add('active');
    document.getElementById('histModeLista').classList.remove('active');
    reloadExpandedHistorialRows();
});

async function handleToggleModeration(desiredState) {
    if (!state.player || state.player.staffMode === desiredState) return;
    const res = await nuiFetch('toggleModeracion');
    if (res.ok) {
        state.player.staffMode = res.data.staffMode;
        const isStaff = Boolean(state.player.isStaff);
        const isHighStaff = Boolean(state.player.isHighStaff);
        const showStaffTabs = isStaff && state.player.staffMode;
        updateModToggleUI();
        document.getElementById('tabHistorialBtn').classList.toggle('hidden', !showStaffTabs);
        document.getElementById('tabEstadisticasBtn').classList.toggle('hidden', !showStaffTabs);
        document.getElementById('tabAdminBtn').classList.toggle('hidden', !(isHighStaff && state.player.staffMode));
        document.getElementById('supportMainView').classList.toggle('player-centered', !showStaffTabs);
        updateSupportTabBadge();
        loadReports();
        showToast(state.player.staffMode ? 'Staff Mode activado (ON).' : 'Staff Mode desactivado (OFF).', 'inform');
    } else {
        showToast(res.data || 'Sin permisos', 'error');
    }
}

document.getElementById('btnModOn').addEventListener('click', () => handleToggleModeration(true));
document.getElementById('btnModOff').addEventListener('click', () => handleToggleModeration(false));
document.getElementById('swStaffMode').addEventListener('click', () => handleToggleModeration(!state.player?.staffMode));

// Opacidad fija en 98% (no modificable)
document.documentElement.style.setProperty('--win-opacity', '0.98');
document.getElementById('rngOpacity').value = 98;
document.getElementById('rngOpacityVal').textContent = '98%';

document.getElementById('swSchedEnabled').addEventListener('click', () => {
    state.schedEnabled = !getSwitchState('swSchedEnabled');
    setSwitchState('swSchedEnabled', state.schedEnabled);
});

document.getElementById('swSchedResetAfter').addEventListener('click', () => {
    state.schedResetAfter = !getSwitchState('swSchedResetAfter');
    setSwitchState('swSchedResetAfter', state.schedResetAfter);
});

document.getElementById('swResetIncludeStats').addEventListener('click', () => {
    state.resetIncludeStats = !getSwitchState('swResetIncludeStats');
    setSwitchState('swResetIncludeStats', state.resetIncludeStats);
});

document.getElementById('rngSchedHour').addEventListener('input', (e) => {
    document.getElementById('schedHourVal').textContent = String(e.target.value).padStart(2, '0');
});

document.getElementById('rngSchedMin').addEventListener('input', (e) => {
    document.getElementById('schedMinVal').textContent = String(e.target.value).padStart(2, '0');
});

document.getElementById('btnSaveSchedule').addEventListener('click', async () => {
    const hh = String(document.getElementById('rngSchedHour').value).padStart(2, '0');
    const mm = String(document.getElementById('rngSchedMin').value).padStart(2, '0');
    const payload = {
        dia: state.scheduleDay,
        hora: `${hh}:${mm}`,
        habilitado: state.schedEnabled,
        reiniciarDespues: state.schedResetAfter
    };
    if (state.player && state.player.canReset) {
        payload.webhook = document.getElementById('inpScheduleWebhook').value.trim();
    }
    const res = await nuiFetch('saveScheduleConfig', payload);
    if (res.ok) {
        applyScheduleConfigToUI(res.data);
        showToast('Horario del informe webhook guardado.', 'success');
    } else {
        showToast(res.data || 'Error al guardar horario.', 'error');
    }
});

document.getElementById('btnSendWebhookNow').addEventListener('click', async () => {
    const res = await nuiFetch('sendReportWebhookNow');
    showToast(res.data || 'Solicitud enviada', res.ok ? 'success' : 'error');
});

let resetConfirmTimer = null;
document.getElementById('btnResetReports').addEventListener('click', async () => {
    const btn = document.getElementById('btnResetReports');
    if (btn.dataset.confirming !== '1') {
        btn.dataset.confirming = '1';
        btn.textContent = '¿CONFIRMAR REINICIO?';
        clearTimeout(resetConfirmTimer);
        resetConfirmTimer = setTimeout(() => {
            btn.dataset.confirming = '0';
            btn.textContent = 'REINICIAR REPORTES';
        }, 4000);
        return;
    }
    clearTimeout(resetConfirmTimer);
    btn.dataset.confirming = '0';
    btn.textContent = 'REINICIAR REPORTES';

    const res = await nuiFetch('resetReports', { resetStats: state.resetIncludeStats });
    showToast(res.data || 'Reinicio ejecutado', res.ok ? 'success' : 'error');
    if (res.ok) {
        state.selectedReportId = null;
        state.selectedDetail = null;
        loadReports();
    }
});

let resetChatConfirmTimer = null;
document.getElementById('btnResetStaffChat').addEventListener('click', async () => {
    const btn = document.getElementById('btnResetStaffChat');
    if (btn.dataset.confirming !== '1') {
        btn.dataset.confirming = '1';
        btn.textContent = '¿CONFIRMAR REINICIO?';
        clearTimeout(resetChatConfirmTimer);
        resetChatConfirmTimer = setTimeout(() => {
            btn.dataset.confirming = '0';
            btn.textContent = 'REINICIAR CHAT STAFF';
        }, 4000);
        return;
    }
    clearTimeout(resetChatConfirmTimer);
    btn.dataset.confirming = '0';
    btn.textContent = 'REINICIAR CHAT STAFF';

    const res = await nuiFetch('resetStaffChat');
    showToast(res.data || 'Chat reiniciado', res.ok ? 'success' : 'error');
});

document.getElementById('internalStaffChatForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    const input = document.getElementById('internalStaffChatInput');
    const mensaje = input.value.trim();
    if (!mensaje) return;

    const res = await nuiFetch('sendStaffChat', { mensaje });
    if (res.ok) {
        input.value = '';
    } else {
        showToast(res.data || 'Error al enviar mensaje', 'error');
    }
});

window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && state.isOpen) closeUI();
});

window.addEventListener('message', (event) => {
    const { action, payload } = event.data || {};
    if (!action) return;

    if (action === 'openUI') {
        state.isOpen = true;
        state.player = payload.player;
        state.config = payload.config;
        state.onlineStaff = payload.onlineStaff || [];
        applyScheduleConfigToUI(payload.scheduleConfig);
        renderInternalStaffChatHistory(payload.staffChatHistory || []);
        document.getElementById('mainWindow').classList.remove('peek-mode');
        openOverlayAnimated();
        setupUIForPlayer();
    } else if (action === 'closeUI') {
        state.isOpen = false;
        hideOverlayAnimated();
    } else if (action === 'updateList') {
        if (state.isOpen && state.activeTab === 'soporte') loadReports();
    } else if (action === 'newMessage') {
        if (state.isOpen && Number(payload.report_id) === Number(state.selectedReportId)) {
            appendChatBubble(document.getElementById('detailChatMessages'), payload, true);
        }
    } else if (action === 'newLog') {
        if (state.isOpen && Number(payload.report_id) === Number(state.selectedReportId)) {
            state.currentDetailLogs = state.currentDetailLogs || [];
            state.currentDetailLogs.push(payload);
            renderAlternatingTimelineInEl(document.getElementById('detailTimelineContainer'), state.currentDetailLogs);
        }
    } else if (action === 'ticketUpdated') {
        if (state.isOpen && payload && Number(payload.reportId) === Number(state.selectedReportId)) {
            openReportDetail(state.selectedReportId);
        }
    } else if (action === 'staffChatMessage') {
        if (state.player?.isStaff) appendInternalStaffMessage(payload);
    } else if (action === 'staffChatCleared') {
        renderInternalStaffChatHistory([]);
    } else if (action === 'onlineStaffUpdated') {
        state.onlineStaff = payload || [];
        renderOnlineStaff();
    } else if (action === 'tagsUpdated') {
        if (state.config) {
            state.config.etiquetas = Array.isArray(payload) ? payload : [];
            renderTagPopoverMenu();
        }
    } else if (action === 'setScreenshotMode') {
        document.getElementById('appOverlay').style.visibility = payload ? 'hidden' : 'visible';
    } else if (action === 'showAlert') {
        showLiveAlert(payload);
    }
});

function showLiveAlert(payload) {
    if (!payload) return;
    const container = document.getElementById('alertContainer');
    const el = document.createElement('div');
    el.className = `live-alert ${payload.variant === 'warning' ? 'warning' : ''}`;
    el.innerHTML = `
        <div class="live-alert-title">${escapeHtml(payload.title || 'SOPORTE')}</div>
        <div class="live-alert-msg">${escapeHtml(payload.message || '')}</div>
    `;
    container.appendChild(el);
    setTimeout(() => el.remove(), 5000);
}

// ============================================================================
// MODO PREVIEW EN NAVEGADOR (solo cuando no está dentro de FiveM CEF)
// ============================================================================

const previewTags = ['Duda general', 'Bug / Error', 'Cheater', 'Antirol / FailRP', 'RDM / VDM'];
const previewReports = [
    { id: 2557, titulo: 'Antirol de un jugador', tipo: 'incumplimiento', autor_identifier: 'char1:player1', autor_name: 'BluntDuck8229', autor_online_id: 809, reportado_identifier: 'char1:player2', reportado_name: 'FuzzyToad4226', reportado_online_id: 827, estado: 'atendiendo', etiqueta: 'Antirol / FailRP', admin_asignado_identifier: 'char1:staff1', admin_asignado_name: '[ADM++] Mati', admin_online_id: 1, fecha_creacion: '2026-12-11 01:36:40' },
    { id: 2558, titulo: 'Duda o ayuda', tipo: 'ayuda', autor_identifier: 'char1:player3', autor_name: 'Santiago Pijacorta', autor_online_id: 2, estado: 'abierto', etiqueta: null, admin_asignado_identifier: null, admin_asignado_name: null, admin_online_id: null, fecha_creacion: '2026-12-11 03:09:10' }
];
const previewMessagesByReport = {
    2557: [
        { id: 1, autor_identifier: 'char1:player1', autor_name: 'BluntDuck8229', es_staff: 0, mensaje: 'Hola buenas noches', fecha: '2026-12-11 01:36:55' },
        { id: 2, autor_identifier: 'char1:player1', autor_name: 'BluntDuck8229', es_staff: 0, mensaje: '¿Podría un admin ayudarme con este reporte?', fecha: '2026-12-11 01:36:58' },
        { id: 3, autor_identifier: 'char1:staff1', autor_name: '[ADM++] Mati', es_staff: 1, mensaje: '__SYSTEM_ATTEND__:[ADM++] Mati está tomando tu reporte', fecha: '2026-12-11 01:37:02' },
        { id: 4, autor_identifier: 'char1:staff1', autor_name: '[ADM++] Mati', es_staff: 1, mensaje: 'Buenas, ya lo reviso.', fecha: '2026-12-11 01:37:10' },
        { id: 5, autor_identifier: 'char1:staff1', autor_name: '[ADM++] Mati', es_staff: 1, mensaje: 'Te traigo un segundo.', fecha: '2026-12-11 01:37:15' }
    ],
    2558: [
        { id: 6, autor_identifier: 'char1:player3', autor_name: 'Santiago Pijacorta', es_staff: 0, mensaje: 'Buenas, necesito ayuda con mi vehículo.', fecha: '2026-12-11 03:09:20' }
    ]
};
const previewLogsByReport = {
    2557: [
        { tipo_evento: 'crear', descripcion: 'Reporte creado (incumplimiento): Antirol de un jugador', autor_name: 'BluntDuck8229', fecha: '2026-12-11 01:36:40' },
        { tipo_evento: 'asignar', descripcion: 'Asignado a [ADM++] Mati.', autor_name: '[ADM++] Mati', fecha: '2026-12-11 01:37:02' },
        { tipo_evento: 'mensaje', descripcion: '[ADM++] Mati trajo a BluntDuck8229 (ID 809).', autor_name: '[ADM++] Mati', fecha: '2026-12-11 01:37:16' },
        { tipo_evento: 'mensaje', descripcion: '[ADM++] Mati curó a BluntDuck8229 (ID 809).', autor_name: '[ADM++] Mati', fecha: '2026-12-11 01:37:22' }
    ],
    2558: [
        { tipo_evento: 'crear', descripcion: 'Reporte creado (ayuda): Duda o ayuda', autor_name: 'Santiago Pijacorta', fecha: '2026-12-11 03:09:10' }
    ]
};
let previewNextId = 2559;

function mockPreviewResponse(endpoint, body) {
    if (endpoint === 'getReports') {
        const isStaffActive = Boolean(state.player?.isStaff && state.player?.staffMode);
        const list = isStaffActive ? previewReports : previewReports.filter((r) => r.autor_identifier === state.player?.identifier);
        return { ok: true, data: list };
    }
    if (endpoint === 'getReportDetail') {
        const rid = Number(body?.reportId) || 2557;
        const rep = previewReports.find((r) => Number(r.id) === rid) || previewReports[0];
        return {
            ok: true,
            data: {
                report: rep,
                invitados: [{ identifier: 'char1:9', name: 'N4mE.', source: 622 }],
                messages: previewMessagesByReport[rep.id] || [],
                logs: previewLogsByReport[rep.id] || []
            }
        };
    }
    if (endpoint === 'createReport') {
        const rid = previewNextId++;
        const newRep = {
            id: rid,
            titulo: body?.titulo || 'Nuevo reporte',
            tipo: body?.tipo === 'incumplimiento' ? 'incumplimiento' : 'ayuda',
            autor_identifier: state.player?.identifier || 'char1:staff1',
            autor_name: state.player?.name || 'Mati',
            autor_online_id: 1,
            reportado_name: body?.targetId ? `Jugador ID ${body.targetId}` : null,
            reportado_online_id: body?.targetId || null,
            estado: 'abierto',
            etiqueta: null,
            admin_asignado_name: null,
            admin_online_id: null,
            fecha_creacion: '2026-12-11 20:35:00'
        };
        previewReports.unshift(newRep);
        previewMessagesByReport[rid] = [];
        previewLogsByReport[rid] = [{ tipo_evento: 'crear', descripcion: `Reporte creado (${newRep.tipo}): ${newRep.titulo}`, autor_name: newRep.autor_name, fecha: newRep.fecha_creacion }];
        return { ok: true, data: newRep };
    }
    if (endpoint === 'sendMessage') {
        const rid = Number(body?.reportId);
        const msgObj = {
            id: Date.now(),
            report_id: rid,
            autor_identifier: state.player?.identifier || 'char1:staff1',
            autor_name: state.player?.fivemName || state.player?.name || '[ADM++] Mati',
            es_staff: state.player?.isStaff ? 1 : 0,
            mensaje: body?.mensaje || '',
            imagen_url: body?.imagenUrl || null,
            fecha: '2026-12-11 20:36:00'
        };
        previewMessagesByReport[rid] = previewMessagesByReport[rid] || [];
        previewMessagesByReport[rid].push(msgObj);
        const logObj = { report_id: rid, tipo_evento: 'mensaje', descripcion: `${msgObj.autor_name} envió un mensaje.`, autor_name: msgObj.autor_name, fecha: msgObj.fecha };
        previewLogsByReport[rid] = previewLogsByReport[rid] || [];
        previewLogsByReport[rid].push(logObj);
        setTimeout(() => {
            window.postMessage({ action: 'newMessage', payload: msgObj }, '*');
            window.postMessage({ action: 'newLog', payload: logObj }, '*');
        }, 30);
        return { ok: true, data: msgObj };
    }
    if (endpoint === 'createTag') {
        const tag = String(body?.etiqueta || '').trim();
        if (tag.length >= 2 && !previewTags.some((t) => t.toLowerCase() === tag.toLowerCase())) {
            previewTags.push(tag);
        }
        return { ok: true, data: [...previewTags] };
    }
    if (endpoint === 'deleteTag') {
        const tag = String(body?.etiqueta || '').trim();
        const idx = previewTags.indexOf(tag);
        if (idx !== -1) previewTags.splice(idx, 1);
        return { ok: true, data: [...previewTags] };
    }
    if (endpoint === 'playerAction') {
        const act = body?.action;
        const rid = Number(body?.reportId);
        const targetId = Number(body?.targetId || 809);
        const actor = state.player?.fivemName || '[ADM++] Mati';
        const skipLog = new Set(['ir', 'guardarPos', 'volverPos', 'tpMarcador']);
        if (rid && !skipLog.has(act)) {
            const desc = act === 'mandarBarridas'
                ? `${actor} mandó a ID ${targetId} a ${body?.cantidad || 10} barridas. Motivo: ${body?.motivo || '-'}`
                : `${actor} ejecutó "${act}" sobre ID ${targetId}.`;
            const logObj = { report_id: rid, tipo_evento: 'mensaje', descripcion: desc, autor_name: actor, fecha: '2026-12-11 20:36:10' };
            previewLogsByReport[rid] = previewLogsByReport[rid] || [];
            previewLogsByReport[rid].push(logObj);
            setTimeout(() => window.postMessage({ action: 'newLog', payload: logObj }, '*'), 30);
        }
        return { ok: true, data: `Acción "${act}" ejecutada (Preview).` };
    }
    if (endpoint === 'getOnlinePlayers') return { ok: true, data: [{ id: 809, name: 'BluntDuck8229', distance: 12 }, { id: 827, name: 'FuzzyToad4226', distance: 25 }, { id: 622, name: 'N4mE.', distance: 40 }] };
    if (endpoint === 'getHistorial') return { ok: true, data: { items: [{ id: 2550, titulo: 'Solicitud de ayuda', autor_name: 'ceniza.', etiqueta: 'Duda general', admin_asignado_name: '[ADM++] Mati', fecha_cierre: '2026-12-11 01:11:00' }], hasMore: false } };
    if (endpoint === 'getStats') {
        return {
            ok: true,
            data: {
                global: { name: 'Todos los administradores', reportes_resueltos: 266, reportes_inacabados: 5, reportes_cerrados: 27, tiempo_mas_corto_segundos: 7, tiempo_promedio_segundos: 156, tiempo_mas_largo_segundos: 885 },
                admins: [
                    { name: '[ADM++] Mati', reportes_resueltos: 49, reportes_inacabados: 1, reportes_cerrados: 5, tiempo_mas_corto_segundos: 7, tiempo_promedio_segundos: 82, tiempo_mas_largo_segundos: 420 },
                    { name: '[ADM] N4mE.', reportes_resueltos: 29, reportes_inacabados: 0, reportes_cerrados: 3, tiempo_mas_corto_segundos: 15, tiempo_promedio_segundos: 120, tiempo_mas_largo_segundos: 610 },
                    { name: '[MOD] Chumi', reportes_resueltos: 18, reportes_inacabados: 1, reportes_cerrados: 2, tiempo_mas_corto_segundos: 25, tiempo_promedio_segundos: 195, tiempo_mas_largo_segundos: 885 }
                ],
                stars: {
                    totalStars: 3,
                    staffAwarded: 2,
                    list: [
                        { identifier: 'char1:staff1', name: '[ADM++] Mati', stars: 2, dates: ['07/12/2026 (54)', '30/11/2026 (48)'] },
                        { identifier: 'char1:staff2', name: '[ADM] N4mE.', stars: 1, dates: ['23/11/2026 (39)'] }
                    ]
                }
            }
        };
    }
    if (endpoint === 'toggleModeracion') return { ok: true, data: { staffMode: !state.player?.staffMode } };
    if (endpoint === 'saveScheduleConfig') return { ok: true, data: body };
    return { ok: true, data: 'Preview OK' };
}

if (typeof window.invokeNative === 'undefined') {
    window.addEventListener('DOMContentLoaded', () => {
        document.body.style.background = 'linear-gradient(135deg, #2d3748 0%, #1a202c 100%)';
        window.postMessage({
            action: 'openUI',
            payload: {
                player: { source: 1, identifier: 'char1:staff1', name: 'Mati', fivemName: '[ADM++] Mati', group: 'superadmin', isStaff: true, isHighStaff: true, canReset: true, staffMode: true, rankLabel: 'ADM++', rankColor: '#ef4444' },
                config: { etiquetas: [...previewTags] },
                onlineStaff: [
                    { source: 1, label: 'ADM++', color: '#ef4444', name: '[ADM++] Mati', staffMode: true },
                    { source: 12, label: 'ADM', color: '#f59e0b', name: '[ADM] N4mE.', staffMode: true },
                    { source: 25, label: 'MOD', color: '#3b82f6', name: '[MOD] Chumi', staffMode: true }
                ],
                scheduleConfig: { habilitado: true, dia: 'domingo', hora: '23:59', reiniciarDespues: false, webhook: 'https://discord.com/api/webhooks/preview-example' },
                staffChatHistory: [{ autor_name: '[ADM++] Mati', rankLabel: 'ADM++', rankColor: '#ef4444', mensaje: 'Chat interno de prueba.', fecha: '20:30:00' }]
            }
        }, '*');
    });
}
