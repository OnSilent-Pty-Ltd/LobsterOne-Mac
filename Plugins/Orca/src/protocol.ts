// The panel <-> worker contract, declared once: src/panel.tsx and src/worker.ts both read it.

/** What the LobsterOne Mac app last wrote, as the panel shows it. Dates are ISO 8601. */
export type Usage = {
  updatedAt: string
  /** Tokens today, the same figure as the app's menu bar. */
  tokens: number
  /** Share of the current 5-hour window, 0 to 100. */
  percentUsed: number
  /** False when the share is the backend's estimate; shown with a "~". */
  isRealQuota: boolean
  plan: string
  isOffline: boolean
  tokensPerMinute: number
  resetsAt: string | null
  /** Oldest to newest. */
  sevenDay: { date: string; tokens: number }[]
  /** Today's tokens per connected tool. */
  sources: { name: string; tokens: number }[]
}

export type UsageResult =
  | { state: 'ready'; usage: Usage }
  /** The app has written nothing on this machine: not installed, not signed in, or not a Mac. */
  | { state: 'absent' }
  /** A file is there and this plugin cannot read it: damaged, or from a newer app. */
  | { state: 'unreadable' }

declare module 'orca' {
  interface PluginRequests {
    'usage.read': { output: UsageResult }
  }
  interface PluginPanelEvents {
    /** Posted to every open panel when the figures change. */
    'usage.changed': UsageResult
  }
}
