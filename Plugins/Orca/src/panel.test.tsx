import { afterEach, assert, mockHost, mount, test, type TestPanel } from 'orca/testing'
import { sample } from './fixtures.ts'
import * as panelModule from './panel.tsx'
import type { UsageResult } from './protocol.ts'

let panel: TestPanel | undefined
afterEach(() => panel?.unmount())

const answering = (answer: UsageResult) => mockHost({ requests: { 'usage.read': () => answer } })

test('shows the window, today, the week and each tool as a share', async () => {
  panel = await mount(panelModule, { host: answering({ state: 'ready', usage: sample }) })
  assert.ok(panel.find({ text: '28%' }))
  assert.ok(panel.find({ text: '2.2M' }))
  assert.ok(panel.find({ text: 'Fri' }))
  assert.equal(panel.find({ type: 'KeyValue' })?.text, 'Claude Code 75% Codex 25%')
  assert.deepEqual(panel.errors, [])
  assert.deepEqual(panel.warnings, [])
  assert.deepEqual(panel.refusals, [])
})

test('one tool alone gets no share list', async () => {
  const usage = { ...sample, sources: [{ name: 'Claude Code', tokens: 364_834_028 }] }
  panel = await mount(panelModule, { host: answering({ state: 'ready', usage }) })
  assert.equal(panel.find({ type: 'KeyValue' }), null)
})

test('old figures say so', async () => {
  const usage = { ...sample, updatedAt: '2026-12-01T08:00:00Z' }
  panel = await mount(panelModule, { host: answering({ state: 'ready', usage }) })
  assert.ok(panel.summary().includes('Callout warning "These figures are old"'))
})

test('a Mac without the app is told where to get it', async () => {
  panel = await mount(panelModule, { host: answering({ state: 'absent' }) })
  assert.ok(panel.summary().includes('EmptyState "LobsterOne is not set up on this Mac"'))
})

test('new figures from the worker replace the old', async () => {
  panel = await mount(panelModule, { host: answering({ state: 'absent' }) })
  await panel.post('usage.changed', { state: 'ready', usage: { ...sample, percentUsed: 41 } })
  assert.ok(panel.find({ text: '41%' }))
})
