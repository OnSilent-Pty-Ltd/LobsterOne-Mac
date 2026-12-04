import type { PluginClientContext, PluginSidebarItemProps } from "@getpaseo/plugin/client";
import { SidebarRow } from "@getpaseo/plugin/client/ui";
import { Text } from "react-native";
import { mark } from "./client/mark";
import { UsageScreen } from "./client/usage-screen";
import { useUsage } from "./client/use-usage";
import { formatPercent } from "./shared/format";

const SCREEN = "usage";

/** The claw in the sidebar, with how much of the 5-hour window is spent beside it. */
function UsageItem({ currentScreen, openScreen, theme, host }: PluginSidebarItemProps) {
  const result = useUsage(host.id);
  const usage = result.data?.state === "ready" ? result.data.usage : null;
  return (
    <SidebarRow
      icon={mark}
      label="LobsterOne"
      active={currentScreen?.screenId === SCREEN}
      onPress={() => openScreen({ screenId: SCREEN })}
      trailing={
        usage ? (
          <Text style={{ color: theme.colors.foregroundMuted, fontSize: 12, fontVariant: ["tabular-nums"] }}>
            {formatPercent(usage.percentUsed, usage.isRealQuota)}
          </Text>
        ) : undefined
      }
    />
  );
}

export default function contribute(client: PluginClientContext) {
  client.addScreen({ id: SCREEN, title: "LobsterOne", Component: UsageScreen });
  client.addSidebarFooterItem({ id: SCREEN, title: "LobsterOne", Component: UsageItem });
  return () => {};
}
