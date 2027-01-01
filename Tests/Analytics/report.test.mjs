import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildReport } from '../../Resources/Noctal/report.mjs';

const at = Date.parse;
const now = at('2026-11-12T15:00:00Z');
const scan = () => ({
    accountError: null,
    account: { usage: { summary: { lifetimeTokens: 900, peakDailyTokens: 400, currentStreakDays: 3 }, dailyUsageBuckets: [{ startDate: '2026-11-10', tokens: 80 }, { startDate: 'soon', tokens: 1 }] } },
    chats: [{
        id: 'a', title: 'Timer', project: 'Clock', model: 'gpt-5.5', updated_at: 978307200 + 60, archived: 1, parseErrors: 1,
        events: [
            // The same day in New York, and the next one in London.
            { at: at('2026-11-12T01:00:00Z'), model: 'gpt-5.5', total: 10, input: 8, cached: 4, output: 2, reasoning: 1 },
            { at: at('2026-11-12T04:59:00Z'), model: 'gpt-5.5', total: 20, input: 15, cached: 5, output: 5 },
            { at: at('2026-11-12T05:00:00Z'), model: 'gpt-5.5-mini', total: 7 },
            { at: null, model: 'gpt-5.5', total: 999 },
        ],
        tools: [
            { at: at('2026-11-12T01:00:00Z'), name: 'exec', family: 'Terminal', status: 'failed', durationMs: 12.6 },
            { at: at('2026-11-12T01:10:00Z'), name: 'exec', family: 'Terminal', status: 'completed', durationMs: null },
            { at: at('2026-11-12T01:10:00Z'), name: 'outer', family: 'Other', wrapper: true },
        ],
        turns: [{ startedAt: null, endedAt: at('2026-11-12T01:00:00Z'), durationMs: 500 }, { startedAt: at('2026-11-12T02:00:00Z'), durationMs: null }],
    }, { id: 'gone', title: 'Gone', project: 'Clock', updated_at: 0, missing: true, events: [], tools: [], turns: [] }],
    claude: {
        sessions: [{
            id: 'c', title: 'Garden', project: 'Beds', model: 'claude-opus-5-6', updated_at: 0,
            events: [{ at: now, model: 'claude-opus-5-6', total: 100, input: 90, cached: 60, cacheWrite: 10, output: 10 }, { at: at('2026-11-09T15:00:00Z'), model: 'claude-opus-5-6', total: 5000 }],
            tools: [], turns: [],
        }],
        history: { through: '2026-11-10', messages: 12, models: [{ total: 1000 }], dailyTokens: [{ date: '2026-11-10', tokens: 300 }], daily: [{ date: '2026-11-11', messages: 4 }] },
    },
    coverage: { errors: [{ id: 'gone' }] },
});

test('adds everything up by chat, day and name in Eastern time', () => {
    const report = buildReport(scan(), now);
    assert.deepEqual(report.days, ['2026-11-09', '2026-11-11', '2026-11-12']);
    assert.deepEqual(report.models, ['gpt-5.5', 'gpt-5.5-mini', 'claude-opus-5-6']);
    assert.deepEqual(report.used, [[0, 1, 0, 30, 23, 9, 7, 1, 2], [0, 2, 1, 7, 0, 0, 0, 0, 1], [2, 2, 2, 100, 90, 60, 10, 0, 1], [2, 0, 2, 5000, 0, 0, 0, 0, 1]]);
    // A tool that only holds others isn't counted, as on the page.
    assert.deepEqual(report.tools, [{ name: 'exec', family: 'Terminal' }]);
    assert.deepEqual(report.called, [[0, 1, 0, 2, 1, 13, 1]]);
    assert.deepEqual(report.worked, [[0, 1, 500]]);
    assert.deepEqual(report.hours, [[0, 1, 20, 10], [0, 1, 23, 20], [0, 2, 0, 7], [1, 2, 10, 100], [1, 0, 10, 5000]]);
    assert.deepEqual(report.chats.map(chat => [chat.id, chat.plan, chat.updated, chat.isArchived, chat.isMissing]),
        [['a', 'codex', 60, true, undefined], ['gone', 'codex', -978307200, undefined, true], ['c', 'claude', -978307200, undefined, undefined]]);
    assert.deepEqual(report.notes, ['1 chat could not be read.', '1 line in the chats could not be read.']);
});

test('the plans’ own records keep what was before, without counting a day twice', () => {
    const [codex, claude] = buildReport(scan(), now).accounts;
    assert.deepEqual(codex, { plan: 'codex', lifetime: 900, peak: 400, streak: 3, days: [{ day: '2026-11-10', tokens: 80 }] });
    // Claude's own history has the 9th already.
    assert.deepEqual(claude, { plan: 'claude', lifetime: 1100, peak: 300, streak: 2, messages: 12, days: [{ day: '2026-11-10', tokens: 300 }, { day: '2026-11-12', tokens: 30 }] });
});

test('a Mac with nothing on it has an empty report', () => {
    const report = buildReport({ chats: [] }, now);
    assert.deepEqual([report.days, report.chats, report.used, report.notes], [[], [], [], []]);
    assert.equal(report.accounts[1].peak, undefined);
});
