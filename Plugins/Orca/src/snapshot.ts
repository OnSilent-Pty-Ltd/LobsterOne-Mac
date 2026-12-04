import { readFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import type { UsageResult } from './protocol.ts'

/**
 * The file the LobsterOne Mac app rewrites after each poll, first made for its screensaver:
 * a reader with no credentials and no network. The format is the app's
 * `ScreensaverSnapshot`; a file with another `version` is one this plugin does not know.
 * The leaderboard in it is left out: it carries other people's names.
 */
export function snapshotPath(home: string = homedir()): string {
  return join(home, 'Library', 'Application Support', 'LobsterOne', 'screensaver.json')
}

type Day = { date: string; tokens: number }
type Source = { name: string; tokens: number }

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value)
const isDay = (value: unknown): value is Day =>
  isRecord(value) && typeof value.date === 'string' && typeof value.tokens === 'number'
const isSource = (value: unknown): value is Source =>
  isRecord(value) && typeof value.name === 'string' && typeof value.tokens === 'number'

export function parseSnapshot(text: string): UsageResult {
  let json: unknown
  try {
    json = JSON.parse(text)
  } catch {
    return { state: 'unreadable' }
  }
  if (!isRecord(json) || json.version !== 1) return { state: 'unreadable' }
  const { updated_at, tokens, percent_used, is_real_quota, plan, is_offline, tokens_per_minute } = json
  const resetsAt = json.resets_at ?? null
  const sevenDay = json.seven_day
  const sources = json.sources ?? []
  if (
    typeof updated_at !== 'string' ||
    typeof tokens !== 'number' ||
    typeof percent_used !== 'number' ||
    typeof is_real_quota !== 'boolean' ||
    typeof plan !== 'string' ||
    typeof is_offline !== 'boolean' ||
    typeof tokens_per_minute !== 'number' ||
    (resetsAt !== null && typeof resetsAt !== 'string') ||
    !Array.isArray(sevenDay) ||
    !sevenDay.every(isDay) ||
    !Array.isArray(sources) ||
    !sources.every(isSource)
  ) {
    return { state: 'unreadable' }
  }
  return {
    state: 'ready',
    usage: {
      updatedAt: updated_at,
      tokens,
      percentUsed: Math.min(100, Math.max(0, percent_used)),
      isRealQuota: is_real_quota,
      plan,
      isOffline: is_offline,
      tokensPerMinute: tokens_per_minute,
      resetsAt,
      sevenDay: sevenDay.map(({ date, tokens }) => ({ date, tokens })),
      sources: sources.map(({ name, tokens }) => ({ name, tokens }))
    }
  }
}

export async function readUsage(
  path: string = snapshotPath(),
  log: (message: string) => void = () => {}
): Promise<UsageResult> {
  let text: string
  try {
    text = await readFile(path, 'utf8')
  } catch (error) {
    // No file is the ordinary case on a machine without the app. Anything else is worth a log line.
    if ((error as { code?: string }).code === 'ENOENT') return { state: 'absent' }
    log('could not read ' + path + ': ' + (error as Error).message)
    return { state: 'unreadable' }
  }
  return parseSnapshot(text)
}
