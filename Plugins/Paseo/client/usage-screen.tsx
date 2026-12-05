import type { PluginTheme } from "@getpaseo/plugin";
import type { PluginScreenProps } from "@getpaseo/plugin/client";
import { ExternalLink, Loading, ScrollView } from "@getpaseo/plugin/client/ui";
import { useMemo } from "react";
import { StyleSheet, Text, View } from "react-native";
import { formatDuration, formatPercent, formatTokens, isStale, shares, weekday } from "../shared/format";
import type { Usage } from "../shared/usage";
import { useNow, useUsage } from "./use-usage";

type Styles = ReturnType<typeof makeStyles>;

function makeStyles(theme: PluginTheme, compact: boolean) {
  const { colors } = theme;
  return StyleSheet.create({
    screen: { flex: 1, backgroundColor: colors.surface0 },
    content: { padding: compact ? 16 : 28, gap: compact ? 20 : 28, maxWidth: 640, width: "100%", alignSelf: "center" },
    heading: { flexDirection: "row", alignItems: "baseline", justifyContent: "space-between", gap: 12 },
    title: { color: colors.foreground, fontSize: 20, fontWeight: "600" },
    muted: { color: colors.foregroundMuted, fontSize: 13 },
    label: { color: colors.foregroundMuted, fontSize: 12, letterSpacing: 0.4, textTransform: "uppercase" },
    section: { gap: 10 },
    windowRow: { flexDirection: "row", alignItems: "baseline", justifyContent: "space-between" },
    big: { color: colors.foreground, fontSize: 44, fontWeight: "600", fontVariant: ["tabular-nums"] },
    track: { height: 8, borderRadius: 4, backgroundColor: colors.surface2, overflow: "hidden" },
    figures: { flexDirection: "row", gap: 12 },
    figure: { flex: 1, gap: 4, padding: 14, borderRadius: 8, borderWidth: 1, borderColor: colors.border, backgroundColor: colors.surface1 },
    figureValue: { color: colors.foreground, fontSize: 22, fontWeight: "600", fontVariant: ["tabular-nums"] },
    week: { flexDirection: "row", alignItems: "flex-end", gap: 8, height: 120 },
    day: { flex: 1, alignItems: "center", justifyContent: "flex-end", gap: 6, height: "100%" },
    dayValue: { color: colors.foregroundMuted, fontSize: 11, fontVariant: ["tabular-nums"] },
    toolRow: { flexDirection: "row", alignItems: "center", justifyContent: "space-between", paddingVertical: 8, borderBottomWidth: 1, borderBottomColor: colors.border },
    text: { color: colors.foreground, fontSize: 14 },
    number: { color: colors.foreground, fontSize: 14, fontVariant: ["tabular-nums"] },
    empty: { flex: 1, alignItems: "center", justifyContent: "center", padding: 32, gap: 10, backgroundColor: colors.surface0 },
    emptyTitle: { color: colors.foreground, fontSize: 17, fontWeight: "600", textAlign: "center" },
    emptyText: { color: colors.foregroundMuted, fontSize: 14, textAlign: "center", maxWidth: 380, lineHeight: 20 },
  });
}

/** Calm until the window is nearly spent. */
function windowColor(theme: PluginTheme, percent: number): string {
  if (percent >= 90) return theme.colors.statusDanger;
  if (percent >= 75) return theme.colors.statusWarning;
  return theme.colors.accent;
}

function freshness(usage: Usage, now: number): string {
  if (usage.isOffline) return "LobsterOne is offline";
  const written = Date.parse(usage.updatedAt);
  if (Number.isNaN(written)) return "";
  const ago = formatDuration(now - written);
  return isStale(usage.updatedAt, now) ? "Last updated " + ago + " ago. Is LobsterOne running?" : "Updated " + ago + " ago";
}

function Message({ styles, title, text, link }: { styles: Styles; title: string; text: string; link?: boolean }) {
  return (
    <View style={styles.empty}>
      <Text style={styles.emptyTitle}>{title}</Text>
      <Text style={styles.emptyText}>{text}</Text>
      {link ? (
        <ExternalLink href="https://lobsterone.ai" accessibilityLabel="Open the LobsterOne website">
          lobsterone.ai
        </ExternalLink>
      ) : null}
    </View>
  );
}

function Window({ usage, now, theme, styles }: { usage: Usage; now: number; theme: PluginTheme; styles: Styles }) {
  const resets = usage.resetsAt ? Date.parse(usage.resetsAt) : Number.NaN;
  const reset = Number.isNaN(resets) ? null : resets > now ? "Resets in " + formatDuration(resets - now) : "Window has reset";
  const percent = formatPercent(usage.percentUsed, usage.isRealQuota);
  return (
    <View style={styles.section} accessible accessibilityLabel={"5-hour window, " + percent + " used" + (reset ? ". " + reset : "")}>
      <Text style={styles.label}>5-hour window</Text>
      <View style={styles.windowRow}>
        <Text style={styles.big}>{percent}</Text>
        {reset ? <Text style={styles.muted}>{reset}</Text> : null}
      </View>
      <View style={styles.track}>
        <View style={{ width: `${usage.percentUsed}%`, height: "100%", backgroundColor: windowColor(theme, usage.percentUsed) }} />
      </View>
    </View>
  );
}

function Week({ usage, theme, styles }: { usage: Usage; theme: PluginTheme; styles: Styles }) {
  const most = Math.max(1, ...usage.sevenDay.map((day) => day.tokens));
  return (
    <View style={styles.section}>
      <Text style={styles.label}>Last 7 days</Text>
      <View style={styles.week}>
        {usage.sevenDay.map((day, index) => (
          <View key={day.date} style={styles.day} accessible accessibilityLabel={weekday(day.date) + ", " + formatTokens(day.tokens) + " tokens"}>
            <Text style={styles.dayValue}>{formatTokens(day.tokens)}</Text>
            <View
              style={{
                width: "100%",
                // A day with nothing still leaves a mark, so the row reads as seven days.
                height: `${Math.max(2, (day.tokens / most) * 70)}%`,
                borderRadius: 3,
                backgroundColor: index === usage.sevenDay.length - 1 ? theme.colors.accent : theme.colors.surface2,
              }}
            />
            <Text style={styles.dayValue}>{weekday(day.date)}</Text>
          </View>
        ))}
      </View>
    </View>
  );
}

export function UsageScreen({ theme, layout, host }: PluginScreenProps) {
  const styles = useMemo(() => makeStyles(theme, layout.compact), [theme, layout.compact]);
  const result = useUsage(host.id);
  const now = useNow();

  if (result.isPending) {
    return (
      <View style={styles.empty}>
        <Loading />
      </View>
    );
  }
  if (result.isError) {
    return <Message styles={styles} title={"Could not reach " + host.label} text="The figures come from the daemon on that host. They will show again once it answers." />;
  }
  if (result.data.state === "absent") {
    return (
      <Message
        styles={styles}
        title={"LobsterOne is not set up on " + host.label}
        text="These figures come from the LobsterOne Mac app on the same machine as this daemon. Install it there and sign in, and they appear here within a minute."
        link
      />
    );
  }
  if (result.data.state === "unreadable") {
    return (
      <Message
        styles={styles}
        title="This plugin cannot read LobsterOne's figures"
        text={"The LobsterOne app on " + host.label + " is likely newer than this plugin. Update the plugin in Settings, under Plugins."}
      />
    );
  }

  const usage = result.data.usage;
  const toolShares = shares(usage.sources.map((source) => source.tokens));
  return (
    <ScrollView style={styles.screen} contentContainerStyle={styles.content}>
      <View style={styles.heading}>
        <Text style={styles.title}>LobsterOne</Text>
        <Text style={styles.muted}>{[usage.plan, freshness(usage, now)].filter(Boolean).join("  \u00B7  ")}</Text>
      </View>

      <Window usage={usage} now={now} theme={theme} styles={styles} />

      <View style={styles.figures}>
        <View style={styles.figure}>
          <Text style={styles.label}>Today</Text>
          <Text style={styles.figureValue}>{formatTokens(usage.tokens)}</Text>
          <Text style={styles.muted}>tokens</Text>
        </View>
        <View style={styles.figure}>
          <Text style={styles.label}>Pace</Text>
          <Text style={styles.figureValue}>{formatTokens(usage.tokensPerMinute)}</Text>
          <Text style={styles.muted}>tokens a minute</Text>
        </View>
      </View>

      {usage.sevenDay.length > 0 ? <Week usage={usage} theme={theme} styles={styles} /> : null}

      {/* The app counts a tool's tokens differently from the day's total, so show shares, not counts. */}
      {usage.sources.length > 1 ? (
        <View style={styles.section}>
          <Text style={styles.label}>By tool today</Text>
          <View>
            {usage.sources.map((source, index) => (
              <View key={source.name} style={styles.toolRow}>
                <Text style={styles.text}>{source.name}</Text>
                <Text style={styles.number}>{toolShares[index]}%</Text>
              </View>
            ))}
          </View>
        </View>
      ) : null}
    </ScrollView>
  );
}
