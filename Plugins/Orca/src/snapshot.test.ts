import { assert, test } from 'orca/testing'
import { parseSnapshot, readUsage, snapshotPath } from './snapshot.ts'

// A file as the app writes it, leaderboard included.
const written = {
  version: 1,
  updated_at: '2026-12-04T22:30:40Z',
  tokens: 2226795,
  percent_used: 9,
  is_real_quota: true,
  plan: 'Max 5X',
  is_offline: false,
  tokens_per_minute: 0,
  resets_at: '2026-12-05T01:09:59Z',
  seven_day: [{ date: '2026-12-04', tokens: 2227255 }],
  sources: [{ name: 'Claude Code', tokens: 364834028 }],
  style: 'matrix',
  leaderboard: { entries: [{ name: 'Someone Else', tokens: 5 }] }
}

test('the app file reads into the figures the panel shows, without the leaderboard', () => {
  assert.deepEqual(parseSnapshot(JSON.stringify(written)), {
    state: 'ready',
    usage: {
      updatedAt: '2026-12-04T22:30:40Z',
      tokens: 2226795,
      percentUsed: 9,
      isRealQuota: true,
      plan: 'Max 5X',
      isOffline: false,
      tokensPerMinute: 0,
      resetsAt: '2026-12-05T01:09:59Z',
      sevenDay: [{ date: '2026-12-04', tokens: 2227255 }],
      sources: [{ name: 'Claude Code', tokens: 364834028 }]
    }
  })
})

test('an older file without tools or a reset time still reads', () => {
  const { sources, resets_at, ...older } = written
  const result = parseSnapshot(JSON.stringify(older))
  assert.deepEqual(result.state === 'ready' && [result.usage.sources, result.usage.resetsAt], [[], null])
})

test('a share outside 0 to 100 is held to that range', () => {
  const result = parseSnapshot(JSON.stringify({ ...written, percent_used: 140 }))
  assert.equal(result.state === 'ready' && result.usage.percentUsed, 100)
})

test('a damaged file, a newer version and a wrong field are unreadable', () => {
  assert.deepEqual(parseSnapshot('{not json'), { state: 'unreadable' })
  assert.deepEqual(parseSnapshot(JSON.stringify({ ...written, version: 2 })), { state: 'unreadable' })
  assert.deepEqual(parseSnapshot(JSON.stringify({ ...written, tokens: '12' })), { state: 'unreadable' })
})

test('no file at all means the app is absent', async () => {
  assert.deepEqual(await readUsage('/nonexistent/lobsterone/screensaver.json'), { state: 'absent' })
  assert.equal(snapshotPath('/Users/someone'), '/Users/someone/Library/Application Support/LobsterOne/screensaver.json')
})
