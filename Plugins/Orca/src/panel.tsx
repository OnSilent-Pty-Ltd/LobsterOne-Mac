// No build step: Orca strips the types and compiles the JSX when the panel loads.
import {
  atom,
  Box,
  Callout,
  EmptyState,
  Heading,
  KeyValue,
  Link,
  plugin,
  Progress,
  read,
  RelativeTime,
  Row,
  set,
  Skeleton,
  Stack,
  Text,
  type PanelContext
} from 'orca'
import { formatPercent, formatTokens, isStale, shares, weekday } from './format.ts'
import type { Usage, UsageResult } from './protocol.ts'

/** What the worker last reported: null until it answers, 'failed' when it could not. */
const result = atom<UsageResult | 'failed' | null>(null)

/** Runs once before the first render; what it pushes to `subscriptions` ends with the panel. */
export function setup(ctx: PanelContext): void {
  ctx.subscriptions.push(plugin.on('usage.changed', (payload) => set(result, payload)))
  plugin.request('usage.read').then(
    (answer) => set(result, answer),
    () => set(result, 'failed')
  )
}

/** The tallest bar, in pixels. */
const BAR = 72

function Week({ usage }: { usage: Usage }) {
  const most = Math.max(1, ...usage.sevenDay.map((day) => day.tokens))
  const last = usage.sevenDay.length - 1
  return (
    <Stack gap="sm">
      <Text muted size="xs">Last 7 days</Text>
      <Box direction="row" gap="xs" align="end">
        {usage.sevenDay.map((day, index) => (
          <Box key={day.date} grow gap="xs" align="center">
            <Text muted size="xs">{formatTokens(day.tokens)}</Text>
            <Box
              width="100%"
              height={Math.max(2, Math.round((day.tokens / most) * BAR))}
              radius="sm"
              background={index === last ? 'accent' : 'muted'}
            />
            <Text muted size="xs">{weekday(day.date)}</Text>
          </Box>
        ))}
      </Box>
    </Stack>
  )
}

function Figure({ label, value, unit }: { label: string; value: string; unit: string }) {
  return (
    <Box grow padding="sm" border radius="md" background="card">
      <Text muted size="xs">{label}</Text>
      <Heading level={2}>{value}</Heading>
      <Text muted size="xs">{unit}</Text>
    </Box>
  )
}

function Ready({ usage }: { usage: Usage }) {
  const written = Date.parse(usage.updatedAt)
  const resets = usage.resetsAt === null ? NaN : Date.parse(usage.resetsAt)
  const stale = isStale(usage.updatedAt, Date.now())
  const toolShares = shares(usage.sources.map((source) => source.tokens))
  return (
    <Stack gap="lg">
      <Row justify="between" align="center">
        <Heading level={3}>LobsterOne</Heading>
        <Text muted size="xs">
          {usage.plan}
          {Number.isNaN(written) ? null : ' · Updated '}
          {Number.isNaN(written) ? null : <RelativeTime at={written} format="short" />}
        </Text>
      </Row>

      {usage.isOffline ? <Callout tone="warning" title="LobsterOne is offline">These are the last figures it had.</Callout> : null}
      {!usage.isOffline && stale ? (
        <Callout tone="warning" title="These figures are old">Is LobsterOne running?</Callout>
      ) : null}

      <Stack gap="xs">
        <Text muted size="xs">5-hour window</Text>
        <Row justify="between" align="end">
          <Heading level={1}>{formatPercent(usage.percentUsed, usage.isRealQuota)}</Heading>
          {Number.isNaN(resets) ? null : (
            <Text muted size="xs">
              Resets <RelativeTime at={resets} format="long" />
            </Text>
          )}
        </Row>
        <Progress label="Share of the 5-hour window used" labelHidden value={usage.percentUsed} />
      </Stack>

      <Box direction="row" gap="sm">
        <Figure label="Today" value={formatTokens(usage.tokens)} unit="tokens" />
        <Figure label="Pace" value={formatTokens(usage.tokensPerMinute)} unit="tokens a minute" />
      </Box>

      {usage.sevenDay.length > 0 ? <Week usage={usage} /> : null}

      {/* The app counts a tool's tokens differently from the day's total, so show shares, not counts. */}
      {usage.sources.length > 1 ? (
        <KeyValue
          label="By tool today"
          items={usage.sources.map((source, index) => ({ label: source.name, value: toolShares[index] + '%' }))}
        />
      ) : null}
    </Stack>
  )
}

export default function Panel() {
  const value = read(result)
  if (value === null) return <Skeleton lines={4} label="Loading LobsterOne usage" />
  if (value === 'failed') {
    return (
      <Callout tone="danger" title="Could not read the figures">
        The plugin's worker did not answer. Reload the plugin, or look at its logs.
      </Callout>
    )
  }
  if (value.state === 'absent') {
    return (
      <EmptyState
        title="LobsterOne is not set up on this Mac"
        description="These figures come from the LobsterOne Mac app. Install it and sign in, and they appear here within a minute."
      >
        <Link href="https://lobsterone.ai">lobsterone.ai</Link>
      </EmptyState>
    )
  }
  if (value.state === 'unreadable') {
    return (
      <Callout tone="warning" title="This plugin cannot read LobsterOne's figures">
        The LobsterOne app is likely newer than this plugin. Update the plugin in Settings, under Plugins.
      </Callout>
    )
  }
  return <Ready usage={value.usage} />
}
