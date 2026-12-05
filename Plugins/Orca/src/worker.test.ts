import { assert, mockHost, mountWorker, test } from 'orca/testing'
import { sample } from './fixtures.ts'
import type { UsageResult } from './protocol.ts'
import { deactivate, start, statusItem } from './worker.ts'

const now = Date.parse('2026-12-04T22:31:00Z')
const usage = { ...sample, updatedAt: '2026-12-04T22:30:40Z', resetsAt: '2026-12-05T01:09:00Z' }

test('the status bar shows the share, when it resets and today', () => {
  assert.deepEqual(statusItem({ state: 'ready', usage }, now), {
    text: '28%',
    tone: 'neutral',
    tooltip: 'LobsterOne: 28% of the 5-hour window, resets in 2h 38m. 2.2M tokens today'
  })
})

test('the tone warns from 75% and alarms from 90%', () => {
  const tone = (percentUsed: number) => statusItem({ state: 'ready', usage: { ...usage, percentUsed } }, now).tone
  assert.deepEqual([74, 75, 89, 90].map(tone), ['neutral', 'warning', 'warning', 'danger'])
})

test('old or offline figures are not coloured and say why', () => {
  const old = statusItem({ state: 'ready', usage: { ...usage, percentUsed: 95 } }, now + 3_600_000)
  assert.deepEqual([old.tone, old.tooltip], ['neutral', 'LobsterOne: 95% when last updated. Is LobsterOne running?'])
  const offline = statusItem({ state: 'ready', usage: { ...usage, isOffline: true } }, now)
  assert.equal(offline.tooltip, 'LobsterOne: 28% when last updated. LobsterOne is offline')
})

test('without figures the item keeps its name', () => {
  assert.equal(statusItem({ state: 'absent' }, now).text, 'LobsterOne')
  assert.equal(statusItem({ state: 'unreadable' }, now).text, 'LobsterOne')
})

test('the worker answers the panel, updates the status bar and posts the figures once', async () => {
  const answer: UsageResult = { state: 'ready', usage }
  const host = mockHost()
  const worker = await mountWorker({ default: (orca) => start(orca, async () => answer), deactivate }, { host })
  try {
    assert.deepEqual(await worker.request('usage.read'), answer)
    const updates = host.callsOf('statusBar.update')
    assert.equal(updates.length, 1)
    assert.equal((updates[0] as { text: string } | undefined)?.text, '28%')
    assert.deepEqual(worker.posts, [{ event: 'usage.changed', payload: answer }])
    assert.deepEqual(worker.refusals, [])
  } finally {
    await worker.deactivate()
  }
})
