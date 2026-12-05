// Figures for tests and for `orca plugin check`. Orca never loads this file.
import type { Usage } from './protocol.ts'

export const sample: Usage = {
  updatedAt: new Date().toISOString(),
  tokens: 2_226_795,
  percentUsed: 28,
  isRealQuota: true,
  plan: 'Max 5X',
  isOffline: false,
  tokensPerMinute: 1840,
  resetsAt: new Date(Date.now() + 2.5 * 3_600_000).toISOString(),
  sevenDay: [
    { date: '2026-11-28', tokens: 242_207 },
    { date: '2026-11-29', tokens: 787_793 },
    { date: '2026-11-30', tokens: 531_031 },
    { date: '2026-12-01', tokens: 414_077 },
    { date: '2026-12-02', tokens: 417_845 },
    { date: '2026-12-03', tokens: 357_539 },
    { date: '2026-12-04', tokens: 2_227_255 }
  ],
  sources: [
    { name: 'Claude Code', tokens: 300 },
    { name: 'Codex', tokens: 100 }
  ]
}
