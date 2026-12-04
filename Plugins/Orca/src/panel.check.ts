// `orca plugin check` renders the panel once per scenario. `requests` stands in for the worker,
// so each state shows whatever the Mac app has written on this machine.
import { defineCheck } from 'orca/testing'
import { sample } from './fixtures.ts'

export default defineCheck({
  ready: { requests: { 'usage.read': () => ({ state: 'ready', usage: sample }) } },
  nearlySpent: { requests: { 'usage.read': () => ({ state: 'ready', usage: { ...sample, percentUsed: 93, isRealQuota: false } }) } },
  old: { requests: { 'usage.read': () => ({ state: 'ready', usage: { ...sample, updatedAt: '2026-12-01T08:00:00Z' } }) } },
  absent: { requests: { 'usage.read': () => ({ state: 'absent' }) } },
  unreadable: { requests: { 'usage.read': () => ({ state: 'unreadable' }) } }
})
