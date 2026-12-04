// Reads the figures the LobsterOne Mac app writes and keeps the status bar item current.
// Orca keeps this worker running while the plugin is enabled, because it has a status bar item.
import type { OrcaWorkerApi } from 'orca/worker'
import { formatDuration, formatPercent, formatTokens, isStale } from './format.ts'
import type { UsageResult } from './protocol.ts'
import { readUsage } from './snapshot.ts'

/** The app writes about once a minute. */
const EVERY_MS = 60_000

type StatusItem = { text: string; tone: 'neutral' | 'warning' | 'danger'; tooltip: string }

export function statusItem(result: UsageResult, now: number): StatusItem {
  if (result.state === 'absent') {
    return { text: 'LobsterOne', tone: 'neutral', tooltip: 'LobsterOne is not set up on this Mac' }
  }
  if (result.state === 'unreadable') {
    return { text: 'LobsterOne', tone: 'neutral', tooltip: "This plugin cannot read LobsterOne's figures" }
  }
  const { usage } = result
  const text = formatPercent(usage.percentUsed, usage.isRealQuota)
  if (usage.isOffline || isStale(usage.updatedAt, now)) {
    const why = usage.isOffline ? 'LobsterOne is offline' : 'Is LobsterOne running?'
    return { text, tone: 'neutral', tooltip: 'LobsterOne: ' + text + ' when last updated. ' + why }
  }
  const resets = usage.resetsAt === null ? NaN : Date.parse(usage.resetsAt)
  const tone = usage.percentUsed >= 90 ? 'danger' : usage.percentUsed >= 75 ? 'warning' : 'neutral'
  return {
    text,
    tone,
    tooltip:
      'LobsterOne: ' + text + ' of the 5-hour window' +
      (Number.isNaN(resets) ? '' : ', resets in ' + formatDuration(resets - now)) +
      '. ' + formatTokens(usage.tokens) + ' tokens today'
  }
}

let timer: ReturnType<typeof setInterval> | undefined

export function start(orca: OrcaWorkerApi, read: () => Promise<UsageResult>): void {
  let shown = ''
  const refresh = async (): Promise<void> => {
    const result = await read()
    await orca.host.call('statusBar.update', { id: 'usage', ...statusItem(result, Date.now()) })
    const figures = JSON.stringify(result)
    if (figures !== shown) {
      shown = figures
      orca.panels.post('usage.changed', result)
    }
  }
  const safely = (): void => void refresh().catch((error: Error) => orca.log('refresh failed: ' + error.message))

  orca.panels.handle('usage.read', read)
  safely()
  timer = setInterval(safely, EVERY_MS)
}

export default function activate(orca: OrcaWorkerApi): void {
  start(orca, () => readUsage(undefined, (message) => orca.log(message)))
}

export function deactivate(): void {
  clearInterval(timer)
}
