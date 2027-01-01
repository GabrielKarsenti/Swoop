// What the iPhone app shows: the whole scan, added up by chat and day. UsageHistory in Swoop reads it.
// The rules are the ones of summarize(), toolGroups(), modelGroups() and claudeTotals() on the page.

const zone = 'America/New_York';
const plans = ['codex', 'claude'];
// Swift counts seconds from 2001.
const since2001 = seconds => (Number(seconds) || 0) - 978307200;

function clock() {
    const format = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23' });
    const known = new Map();
    return at => {
        const key = Math.floor(Number(at) / 3600000);
        if (at == null || !Number.isFinite(key)) return null;
        if (!known.has(key)) {
            const part = Object.fromEntries(format.formatToParts(key * 3600000).map(({ type, value }) => [type, value]));
            known.set(key, { day: `${part.year}-${part.month}-${part.day}`, hour: Number(part.hour) });
        }
        return known.get(key);
    };
}
function places() {
    const all = [], known = new Map();
    return { all, of(key, value = key) { if (!known.has(key)) { known.set(key, all.length); all.push(value); } return known.get(key); } };
}
/** Adds numbers to the row with these first ones. */
function table() {
    const rows = new Map();
    return {
        add(first, numbers) {
            const key = first.join();
            const row = rows.get(key);
            if (row) numbers.forEach((number, place) => { row[first.length + place] += number; });
            else rows.set(key, [...first, ...numbers]);
        },
        /** With the place of each day in order instead of its name, which is the second number. */
        rows: days => [...rows.values()].map(([one, day, ...rest]) => [one, days.get(day), ...rest.map(Math.round)]),
    };
}
const number = value => Number.isFinite(value) ? value : 0;
const before = day => new Date(Date.parse(`${day}T12:00:00Z`) - 86400000).toISOString().slice(0, 10);

function claudeAccount(claude, when, now) {
    const { sessions = [], history } = claude ?? {};
    const through = history?.through ?? '';
    const days = new Map((history?.dailyTokens ?? []).map(({ date, tokens }) => [date, number(tokens)]));
    const active = new Set((history?.daily ?? []).filter(({ messages }) => messages).map(({ date }) => date));
    let lifetime = (history?.models ?? []).reduce((sum, model) => sum + number(model.total), 0);
    for (const session of sessions) for (const event of session.events) {
        const day = when(event.at)?.day;
        if (!day) continue;
        active.add(day);
        if (through && day <= through) continue;
        lifetime += number(event.total);
        days.set(day, (days.get(day) ?? 0) + Math.max(0, number(event.input) - number(event.cached) - number(event.cacheWrite)) + number(event.output));
    }
    let streak = 0, day = when(now).day;
    if (!active.has(day)) day = before(day);
    while (active.has(day)) { streak++; day = before(day); }
    return {
        plan: 'claude', lifetime, streak, messages: history?.messages ?? undefined,
        peak: days.size ? Math.max(...days.values()) : undefined,
        days: [...days].sort(([a], [b]) => a < b ? -1 : 1).map(([day, tokens]) => ({ day, tokens })),
    };
}
function codexAccount(account) {
    const summary = account?.usage?.summary ?? {};
    return {
        plan: 'codex', lifetime: summary.lifetimeTokens ?? undefined, peak: summary.peakDailyTokens ?? undefined, streak: summary.currentStreakDays ?? undefined,
        days: (account?.usage?.dailyUsageBuckets ?? []).filter(row => /^\d{4}-\d{2}-\d{2}$/.test(row.startDate) && Number.isFinite(row.tokens))
            .map(row => ({ day: row.startDate, tokens: row.tokens })),
    };
}

export function buildReport(scan, now = Date.now()) {
    const when = clock(), days = new Set();
    const models = places(), tools = places(), chats = [];
    const used = table(), called = table(), worked = table(), hours = table();
    const found = at => { const time = when(at); if (time) days.add(time.day); return time; };
    plans.forEach((plan, which) => {
        for (const chat of (plan === 'codex' ? scan.chats : scan.claude?.sessions) ?? []) {
            const place = chats.length;
            chats.push({
                id: String(chat.id), plan, title: String(chat.title ?? 'Untitled chat'), project: String(chat.project ?? ''), updated: since2001(chat.updated_at),
                model: chat.model ?? undefined, isArchived: chat.archived ? true : undefined, isMissing: chat.missing ? true : undefined,
            });
            for (const event of chat.events ?? []) {
                const time = found(event.at);
                if (!time) continue;
                used.add([place, time.day, models.of(String(event.model ?? 'Unknown'))],
                    [event.total, event.input, event.cached, event.output, event.reasoning].map(number).concat(1));
                hours.add([which, time.day, time.hour], [number(event.total)]);
            }
            for (const tool of chat.tools ?? []) {
                const time = tool.wrapper ? null : found(tool.at);
                if (!time) continue;
                called.add([place, time.day, tools.of(tool.name, { name: String(tool.name), family: String(tool.family ?? '') })],
                    [1, tool.status === 'failed' ? 1 : 0, number(tool.durationMs), tool.durationMs == null ? 0 : 1]);
            }
            for (const turn of chat.turns ?? []) {
                const time = found(turn.startedAt ?? turn.endedAt);
                if (time && turn.durationMs) worked.add([place, time.day], [number(turn.durationMs)]);
            }
        }
    });
    const order = [...days].sort(), at = new Map(order.map((day, place) => [day, place]));
    return {
        at: now / 1000 - 978307200, zone, days: order, chats, models: models.all, tools: tools.all,
        used: used.rows(at), called: called.rows(at), worked: worked.rows(at), hours: hours.rows(at),
        accounts: [codexAccount(scan.account), claudeAccount(scan.claude, when, now)], notes: notes(scan),
    };
}
function notes(scan) {
    const missing = scan.coverage?.errors?.length ?? 0, unread = [...(scan.chats ?? []), ...(scan.claude?.sessions ?? [])].reduce((sum, chat) => sum + number(chat.parseErrors), 0);
    return [
        scan.accountError && `Codex: ${scan.accountError}`, scan.claude?.error, scan.claude?.limitsError && `Claude: ${scan.claude.limitsError}`,
        missing && `${missing} ${missing === 1 ? 'chat' : 'chats'} could not be read.`, unread && `${unread} ${unread === 1 ? 'line' : 'lines'} in the chats could not be read.`,
    ].filter(Boolean);
}
