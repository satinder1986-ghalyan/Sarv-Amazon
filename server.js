const fs = require('fs');
const path = require('path');
const express = require('express');
const multer = require('multer');
const QRCode = require('qrcode');
const { Client, LocalAuth, MessageMedia } = require('whatsapp-web.js');

const PORT = Number(process.env.WA_BRIDGE_PORT || 3080);

function findSystemBrowser() {
    const candidates = [
        'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
        'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
        path.join(process.env.LOCALAPPDATA || '', 'Google\\Chrome\\Application\\chrome.exe'),
        'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
        'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe'
    ].filter(Boolean);
    for (const p of candidates) {
        try { if (fs.existsSync(p)) return p; } catch (e) {}
    }
    return undefined;
}

const state = {
    status: 'STARTING', // STARTING | QR | AUTHENTICATED | READY | DISCONNECTED | ERROR
    ready: false,
    qrDataUrl: '',
    me: null,
    error: ''
};

const browserPath = findSystemBrowser();
const puppeteerOpts = {
    headless: true,
    args: ['--no-sandbox', '--disable-setuid-sandbox', '--disable-dev-shm-usage']
};
if (browserPath) puppeteerOpts.executablePath = browserPath;

const client = new Client({
    authStrategy: new LocalAuth({ dataPath: path.join(__dirname, '.wwebjs_auth') }),
    puppeteer: puppeteerOpts
});

client.on('qr', async (qr) => {
    state.status = 'QR';
    state.ready = false;
    state.error = '';
    try {
        state.qrDataUrl = await QRCode.toDataURL(qr, { width: 280, margin: 2 });
    } catch (e) {
        state.qrDataUrl = '';
    }
    console.log('[WA Bridge] QR code ready — scan in Barcode Software -> WhatsApp -> Local Bridge tab.');
});

client.on('authenticated', () => {
    state.status = 'AUTHENTICATED';
    state.qrDataUrl = '';
    state.error = '';
    console.log('[WA Bridge] Authenticated, loading chats...');
});

client.on('ready', () => {
    state.status = 'READY';
    state.ready = true;
    state.qrDataUrl = '';
    state.error = '';
    const info = client.info || {};
    state.me = {
        name: info.pushname || 'WhatsApp',
        number: (info.wid && info.wid.user) || ''
    };
    console.log('[WA Bridge] READY as ' + state.me.name + (state.me.number ? ' (+' + state.me.number + ')' : ''));
});

client.on('auth_failure', (msg) => {
    state.status = 'ERROR';
    state.ready = false;
    state.error = 'Auth failed: ' + (msg || 'Session error');
    console.error('[WA Bridge]', state.error);
});

client.on('disconnected', (reason) => {
    state.status = 'DISCONNECTED';
    state.ready = false;
    state.me = null;
    state.error = String(reason || 'Disconnected');
    console.warn('[WA Bridge] Disconnected:', state.error);
});

const app = express();
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 25 * 1024 * 1024 } });

// CORS + Chrome Private Network Access header so live https:// site can talk to http://127.0.0.1:3080
app.use((req, res, next) => {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
    res.setHeader('Access-Control-Allow-Private-Network', 'true');
    if (req.method === 'OPTIONS') return res.sendStatus(204);
    next();
});
app.use(express.json({ limit: '25mb' }));

app.get('/', (req, res) => {
    res.json({ ok: true, service: 'SARV Local WhatsApp Bridge', port: PORT, status: state.status, ready: state.ready });
});

app.get('/status', (req, res) => {
    res.json({
        ok: true,
        status: state.status,
        ready: state.ready,
        qrDataUrl: state.qrDataUrl,
        me: state.me,
        error: state.error,
        browser: browserPath || 'puppeteer-bundled'
    });
});

app.get('/groups', async (req, res) => {
    if (!state.ready) return res.status(503).json({ success: false, error: 'WhatsApp not connected yet.' });
    try {
        const chats = await client.getChats();
        const groups = chats.filter(c => c.isGroup).map(c => ({ id: c.id._serialized, name: c.name || '' }));
        res.json({ success: true, groups });
    } catch (e) {
        res.status(500).json({ success: false, error: e.message || String(e) });
    }
});

function normalizeDigits(raw) {
    const d = String(raw || '').replace(/\D/g, '');
    if (!d) return '';
    if (d.length === 10) return '91' + d;
    if (d.length === 11 && d.startsWith('0')) return '91' + d.slice(1);
    return d;
}

async function resolveChatId(target) {
    const type = target && target.type === 'group' ? 'group' : 'individual';
    if (type === 'individual') {
        const digits = normalizeDigits(target.value || target.phone);
        if (digits.length < 10) throw new Error('Invalid phone number: ' + (target.value || target.phone || ''));
        const nid = await client.getNumberId(digits);
        return nid ? nid._serialized : (digits + '@c.us');
    }
    const rawVal = String((target && (target.value || target.name)) || '').trim();
    const rawName = String((target && target.name) || rawVal).trim();
    if (/@g\.us$/i.test(rawVal)) return rawVal;
    const chats = await client.getChats();
    const groups = chats.filter(c => c.isGroup);
    const q1 = rawVal.toLowerCase();
    const q2 = rawName.toLowerCase();
    const match = groups.find(g => (g.name || '').toLowerCase() === q1 || (g.name || '').toLowerCase() === q2)
        || groups.find(g => (q1 && (g.name || '').toLowerCase().includes(q1)) || (q2 && (g.name || '').toLowerCase().includes(q2)));
    if (!match) throw new Error('WhatsApp group not found: "' + (rawVal || rawName) + '"');
    return match.id._serialized;
}

async function sendToOneTarget(target, message, media) {
    const chatId = await resolveChatId(target);
    if (media) {
        await client.sendMessage(chatId, media, { caption: message || '' });
    } else {
        await client.sendMessage(chatId, message || '');
    }
    return chatId;
}

app.post('/send', upload.single('file'), async (req, res) => {
    try {
        const body = req.body || {};
        const evt = String(body.event || '').trim();
        if (evt === 'test') {
            return res.json({ success: true, ready: state.ready, status: state.status, message: 'Bridge reachable!' });
        }
        if (!state.ready) {
            return res.status(503).json({ success: false, error: 'WhatsApp not linked yet. Scan QR code first.' });
        }
        let media = null;
        const fname = String(body.filename || (req.file && req.file.originalname) || 'PO_Planning.pdf');
        if (req.file && req.file.buffer && req.file.buffer.length) {
            media = new MessageMedia(req.file.mimetype || 'application/pdf', req.file.buffer.toString('base64'), fname);
        } else if (body.pdf_base64) {
            media = new MessageMedia('application/pdf', String(body.pdf_base64), fname);
        }
        const message = String(body.message || '');

        let targets = [];
        if ((evt === 'po_created' || evt === 'po_dispatched') && body.recipients_json) {
            try {
                const parsed = JSON.parse(body.recipients_json);
                if (Array.isArray(parsed) && parsed.length) targets = parsed;
            } catch (e) {}
        }
        if (!targets.length) {
            targets = [{
                type: body.recipient_type === 'group' ? 'group' : 'individual',
                name: body.recipient_name || '',
                value: body.recipient_type === 'group' ? (body.group_target || body.recipient_name || '') : (body.recipient_phone || '')
            }];
        }

        const results = [], errors = [];
        for (const t of targets) {
            try {
                const id = await sendToOneTarget(t, message, media);
                results.push({ name: t.name || t.value, chatId: id });
            } catch (err) {
                errors.push({ name: t.name || t.value, error: err.message || String(err) });
            }
        }
        if (!results.length && errors.length) {
            return res.status(400).json({ success: false, error: errors.map(e => e.error).join('; '), errors });
        }
        res.json({ success: true, sent: results, errors });
    } catch (e) {
        res.status(500).json({ success: false, error: e.message || String(e) });
    }
});

app.post('/logout', async (req, res) => {
    try {
        await client.logout();
        state.ready = false;
        state.me = null;
        state.status = 'DISCONNECTED';
        res.json({ success: true });
    } catch (e) {
        res.status(500).json({ success: false, error: e.message || String(e) });
    }
});

app.listen(PORT, '127.0.0.1', () => {
    console.log('[WA Bridge] Listening on http://127.0.0.1:' + PORT);
    console.log('[WA Bridge] Browser:', browserPath || 'Puppeteer bundled Chromium');
    client.initialize().catch(err => {
        state.status = 'ERROR';
        state.error = err.message || String(err);
        console.error('[WA Bridge] Init error:', err);
    });
});
